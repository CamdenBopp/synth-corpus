import Foundation
import SynthAlign
import SynthDSP
import SynthText

/// An LJSpeech-style corpus: `metadata.csv` (id|raw|normalized) and `wavs/`.
struct CorpusEntry: Sendable {
    var id: String
    var text: String
}

func loadCorpus(_ directory: URL) throws -> [CorpusEntry] {
    let metadata = try String(contentsOf: directory.appending(path: "metadata.csv"), encoding: .utf8)
    return metadata.split(separator: "\n").compactMap { line in
        let fields = line.split(separator: "|", omittingEmptySubsequences: false)
        guard fields.count >= 3 else { return nil }
        return CorpusEntry(id: String(fields[0]), text: String(fields[2]))
    }
}

/// Collects values from concurrent workers into fixed slots.
final class Slots<Value>: @unchecked Sendable {
    private(set) var values: [Value?]
    private let lock = NSLock()
    init(count: Int) { values = Array(repeating: nil, count: count) }
    func set(_ index: Int, _ value: Value?) { lock.lock(); values[index] = value; lock.unlock() }
}

struct PreparedUtterance: Sendable {
    var id: String
    var words: [PhonemizedWord]
}

func prepareTranscripts(_ entries: [CorpusEntry], phonemizer: Phonemizer) -> [PreparedUtterance] {
    entries.map { entry in
        PreparedUtterance(id: entry.id, words: phonemizer.phonemize(entry.text).flatMap(\.words))
    }
}

func extractFeatures(_ url: URL, extractor: MFCCExtractor) throws -> (features: [Float], frames: Int) {
    let audio = try MonoAudio(contentsOf: url)
    var features = extractor.features(audio)
    let frames = extractor.frameCount(sampleCount: audio.samples.count)
    normalizeMeanVariance(&features, frames: frames, dimension: extractor.configuration.featureCount)
    return (features, frames)
}

/// voicebuild align <corpus dir> <cmudict.dict> <lts.plist> <out dir> [--train-every N] [--model acoustic-model.plist]
/// With --model, aligns with an existing acoustic model instead of training one
/// (for audio from elsewhere, such as a reference voice's renderings).
func alignCommand(_ arguments: [String]) throws {
    guard arguments.count >= 4 else { throw UsageError() }
    let corpus = URL(filePath: arguments[0])
    let output = URL(filePath: arguments[3])
    var trainEvery = 4
    if let flag = arguments.firstIndex(of: "--train-every"), flag + 1 < arguments.count, let n = Int(arguments[flag + 1]) { trainEvery = n }
    var existingModel: AcousticModel?
    if let flag = arguments.firstIndex(of: "--model") {
        guard flag + 1 < arguments.count else { throw UsageError() }
        existingModel = try PropertyListDecoder().decode(AcousticModel.self, from: Data(contentsOf: URL(filePath: arguments[flag + 1])))
    }
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

    let lexicon = try Lexicon(contentsOf: URL(filePath: arguments[1]))
    let lts = try PropertyListDecoder().decode(LetterToSound.self, from: Data(contentsOf: URL(filePath: arguments[2])))
    let phonemizer = Phonemizer(lexicon: lexicon, letterToSound: lts)
    let entries = try loadCorpus(corpus)
    let prepared = prepareTranscripts(entries, phonemizer: phonemizer)
    let fallbackWords = prepared.flatMap(\.words).filter { $0.source == .letterToSound }
    print("corpus: \(entries.count) utterances, \(prepared.flatMap(\.words).count) words, \(fallbackWords.count) via letter-to-sound")

    guard let extractor = MFCCExtractor(configuration: .init(sampleRate: 22_050)) else { throw UsageError() }
    let dimension = extractor.configuration.featureCount
    let wavs = corpus.appending(path: "wavs")

    let clock = ContinuousClock()
    let start = clock.now
    let model: AcousticModel
    if let existingModel {
        guard existingModel.dimension == dimension else { throw UsageError() }
        model = existingModel
    } else {
    // Training subset.
    let trainIndices = Array(stride(from: 0, to: prepared.count, by: trainEvery))
    let trainSlots = Slots<TrainingUtterance>(count: trainIndices.count)
    DispatchQueue.concurrentPerform(iterations: trainIndices.count) { k in
        let u = prepared[trainIndices[k]]
        guard let (features, frames) = try? extractFeatures(wavs.appending(path: u.id + ".wav"), extractor: extractor) else { return }
        trainSlots.set(k, TrainingUtterance(id: u.id, features: features, frames: frames,
                                            transcript: TranscriptSegment.transcript(words: u.words.map(\.phones))))
    }
    let training = trainSlots.values.compactMap { $0 }
    print("training on \(training.count) utterances (\(training.reduce(0) { $0 + $1.frames }) frames), features in \(clock.now - start)")

    let trainer = AlignerTrainer { print($0) }
    model = trainer.train(training, dimension: dimension)
    try PropertyListEncoder.binary.encode(model).write(to: output.appending(path: "acoustic-model.plist"))
    print("trained in \(clock.now - start)")
    }

    // Align everything.
    let lines = Slots<String>(count: prepared.count)
    let failures = Slots<String>(count: prepared.count)
    DispatchQueue.concurrentPerform(iterations: prepared.count) { index in
        let u = prepared[index]
        guard let (features, frames) = try? extractFeatures(wavs.appending(path: u.id + ".wav"), extractor: extractor) else {
            failures.set(index, "\(u.id)\tunreadable audio"); return
        }
        let transcript = TranscriptSegment.transcript(words: u.words.map(\.phones))
        guard let result = features.withUnsafeBufferPointer({ ForcedAligner.align(features: $0, frames: frames, transcript: transcript, model: model) }) else {
            failures.set(index, "\(u.id)\tno alignment path"); return
        }
        var text = ""
        for p in result.phones {
            let word = p.word.map { u.words[$0].text } ?? "-"
            let wordIndex = p.word.map(String.init) ?? "-"
            text += "\(u.id)\t\(wordIndex)\t\(word)\t\(p.phone)\t\(p.start)\t\(p.stateStarts[0])\t\(p.stateStarts[1])\t\(p.end)\n"
        }
        lines.set(index, text)
    }
    var file = "# utterance\tword_index\tword\tphone\tstart\tstate1\tstate2\tend (frames; hop \(extractor.configuration.hop) samples at 22050 Hz, frame f centred on sample f*hop)\n"
    for line in lines.values { if let line { file += line } }
    try file.write(to: output.appending(path: "alignments.tsv"), atomically: true, encoding: .utf8)
    let failed = failures.values.compactMap { $0 }
    try failed.joined(separator: "\n").write(to: output.appending(path: "failures.tsv"), atomically: true, encoding: .utf8)
    print("aligned \(lines.values.compactMap { $0 }.count) of \(prepared.count) utterances, \(failed.count) failures, total \(clock.now - start)")
}
