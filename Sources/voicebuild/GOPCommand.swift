import Foundation
import SynthAlign
import SynthDSP
import SynthText

/// voicebuild gop <acoustic-model.plist> <out.tsv> <dir> [--ids eval.tsv]
/// voicebuild gop <acoustic-model.plist> <out.tsv> --real <corpus dir> <alignments.tsv> <ids.txt>
///
/// Goodness of pronunciation per sentence: the mean phone score
/// (`PronunciationScore`) over a sentence's non-pause phones, and the mean over
/// its consonants and its vowels. Synthesized sentences are NNN.wav with
/// NNN.phones.tsv from `evaluate --save`; --ids names them from the rows of
/// an evaluate table. --real scores corpus recordings with their alignments.
/// Writes `<out.tsv>` (id, gop, gop_consonant, gop_vowel) and a
/// `<out.tsv>.phones` table (id, position, phone, word, score).
func gopCommand(_ arguments: [String]) throws {
    guard arguments.count >= 3 else { throw UsageError() }
    let model = try PropertyListDecoder().decode(AcousticModel.self, from: Data(contentsOf: URL(filePath: arguments[0])))
    let output = URL(filePath: arguments[1])
    guard let extractor = MFCCExtractor(configuration: .init(sampleRate: 22_050)),
          extractor.configuration.featureCount == model.dimension else { throw UsageError() }

    // (id, audio, words of phones)
    var items: [(id: String, audio: URL, words: [[StressedPhone]])] = []
    if arguments[2] == "--real" {
        guard arguments.count == 6 else { throw UsageError() }
        let wavs = URL(filePath: arguments[3]).appending(path: "wavs")
        let wanted = Set(try String(contentsOf: URL(filePath: arguments[5]), encoding: .utf8).split(whereSeparator: \.isNewline).map(String.init))
        var byID: [String: [Int: [StressedPhone]]] = [:]
        var order: [String] = []
        for line in try String(contentsOf: URL(filePath: arguments[4]), encoding: .utf8).split(separator: "\n") where !line.hasPrefix("#") {
            let f = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard f.count == 8, wanted.contains(String(f[0])), let w = Int(f[1]) else { continue }
            guard let phone = StressedPhone(arpabet: f[3]) else { throw UsageError() }
            if byID[String(f[0])] == nil { order.append(String(f[0])) }
            byID[String(f[0]), default: [:]][w, default: []].append(phone)
        }
        for id in order {
            let words = byID[id, default: [:]].sorted { $0.key < $1.key }.map(\.value)
            items.append((id, wavs.appending(path: id + ".wav"), words))
        }
    } else {
        let directory = URL(filePath: arguments[2])
        var names: [String] = []
        if let flag = arguments.firstIndex(of: "--ids") {
            guard flag + 1 < arguments.count else { throw UsageError() }
            names = try String(contentsOf: URL(filePath: arguments[flag + 1]), encoding: .utf8)
                .split(separator: "\n").dropFirst().map { String($0.split(separator: "\t").first ?? "") }
        }
        var n = 1
        while true {
            let stem = String(format: "%03d", n)
            let audio = directory.appending(path: stem + ".wav"), phones = directory.appending(path: stem + ".phones.tsv")
            guard FileManager.default.fileExists(atPath: audio.path), FileManager.default.fileExists(atPath: phones.path) else { break }
            var words: [Int: [StressedPhone]] = [:]
            for line in try String(contentsOf: phones, encoding: .utf8).split(separator: "\n") {
                let f = line.split(separator: "\t")
                guard f.count >= 2, let w = Int(f[1]) else { continue }
                // Timing files carry no stress digits; the model ignores stress.
                guard let phone = Phone(rawValue: String(f[0])) else { throw UsageError() }
                words[w, default: []].append(StressedPhone(phone))
            }
            items.append((n <= names.count ? names[n - 1] : stem, audio, words.sorted { $0.key < $1.key }.map(\.value)))
            n += 1
        }
    }
    guard !items.isEmpty else { throw UsageError() }

    let rows = Slots<(sentence: String, phones: String)>(count: items.count)
    DispatchQueue.concurrentPerform(iterations: items.count) { k in
        let item = items[k]
        guard let (features, frames) = try? extractFeatures(item.audio, extractor: extractor) else { return }
        let transcript = TranscriptSegment.transcript(words: item.words)
        let result = features.withUnsafeBufferPointer { buffer -> (AlignmentResult, [Float])? in
            guard let a = ForcedAligner.align(features: buffer, frames: frames, transcript: transcript, model: model) else { return nil }
            return (a, PronunciationScore.phoneScores(features: buffer, alignment: a, model: model))
        }
        guard let (alignment, scores) = result else { return }
        var all: [Float] = [], consonants: [Float] = [], vowels: [Float] = []
        var detail = ""
        for (i, (p, s)) in zip(alignment.phones, scores).enumerated() where p.phone.phone != .sil {
            all.append(s)
            if p.phone.phone.isVowel { vowels.append(s) } else { consonants.append(s) }
            detail += "\(item.id)\t\(i)\t\(p.phone.phone)\t\(p.word.map(String.init) ?? "-")\t\(String(format: "%.3f", s))\n"
        }
        func mean(_ x: [Float]) -> String { x.isEmpty ? "" : String(format: "%.4f", x.reduce(0, +) / Float(x.count)) }
        rows.set(k, ("\(item.id)\t\(mean(all))\t\(mean(consonants))\t\(mean(vowels))\n", detail))
    }
    let done = rows.values.compactMap { $0 }
    try ("id\tgop\tgop_consonant\tgop_vowel\n" + done.map(\.sentence).joined())
        .write(to: output, atomically: true, encoding: .utf8)
    try ("id\tposition\tphone\tword\tscore\n" + done.map(\.phones).joined())
        .write(to: URL(filePath: output.path + ".phones"), atomically: true, encoding: .utf8)
    let means = done.compactMap { Float($0.sentence.split(separator: "\t")[1]) }
    print("\(done.count) of \(items.count) sentences scored, mean GOP \(String(format: "%.4f", means.reduce(0, +) / Float(max(means.count, 1))))")
}
