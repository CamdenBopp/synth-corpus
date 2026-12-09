import Foundation
import SynthDSP
import SynthText
import SynthVoice

/// One utterance's vowels: feature rows and measured pitch in semitones
/// relative to the utterance's median vowel pitch (nil where unmeasured).
struct VowelPitches: Sendable {
    var id: String
    var rows: [[Float]]
    var semitones: [Float?]
    var medianHz: Float
}

/// Measures every vowel's pitch in `audio`: REAPER F0 over the middle half
/// of each vowel, matched to the phonemizer's words through the alignment
/// (words whose aligned phones differ from the phonemizer's are skipped).
func vowelPitches(id: String, text: String, audio: MonoAudio, alignment: [(word: Int, phone: String, start: Int, end: Int)],
                  phonemizer: Phonemizer, tracker: EpochTracker) -> VowelPitches? {
    let phrases = phonemizer.phonemize(text)
    let rows = IntonationModel.features(phrases)
    let words = phrases.flatMap(\.words)
    let hop = 221
    var byWord: [Int: [(phone: String, start: Int, end: Int)]] = [:]
    for a in alignment { byWord[a.word, default: []].append((a.phone, a.start, a.end)) }
    let frames = tracker.track(audio).frames.compactMap { f in f.frequency.map { (time: f.time, hz: $0) } }
    var hz: [Float?] = []
    for (w, word) in words.enumerated() {
        let aligned = byWord[w] ?? []
        let matches = aligned.map(\.phone) == word.phones.map(\.description)
        for (k, ph) in word.phones.enumerated() where ph.phone.isVowel {
            guard matches else { hz.append(nil); continue }
            let span = aligned[k]
            let a = Double(span.start * hop), b = Double(span.end * hop), quarter = (b - a) / 4
            let inside = frames.filter { $0.time * audio.sampleRate >= a + quarter && $0.time * audio.sampleRate <= b - quarter }.map(\.hz).sorted()
            hz.append(inside.isEmpty ? nil : Float(inside[inside.count / 2]))
        }
    }
    guard hz.count == rows.count else { return nil }
    let measured = hz.compactMap { $0 }.sorted()
    guard measured.count >= 3 else { return nil }
    let median = measured[measured.count / 2]
    return VowelPitches(id: id, rows: rows, semitones: hz.map { $0.map { 12 * log2($0 / median) } }, medianHz: median)
}

/// Aligned phones per utterance from an alignments.tsv (pauses left out).
func alignedPhones(_ text: String) -> [String: [(word: Int, phone: String, start: Int, end: Int)]] {
    var result: [String: [(word: Int, phone: String, start: Int, end: Int)]] = [:]
    for line in text.split(separator: "\n") where !line.hasPrefix("#") {
        let f = line.split(separator: "\t", omittingEmptySubsequences: false)
        guard f.count == 8, let w = Int(f[1]), let start = Int(f[4]), let end = Int(f[7]) else { continue }
        result[String(f[0]), default: []].append((w, String(f[3]), start, end))
    }
    return result
}

/// voicebuild intonation-fit <cmudict.dict> <lts.plist> <out.plist> [--depth N] [--leaf N] [--lj-every N]
///     <corpus dir> <alignments.tsv> [<corpus dir> <alignments.tsv>]...
/// Fits an intonation model to the vowels of the given aligned corpora.
/// LJSpeech utterances held out by `voicebuild evaluate` (every 64th) are
/// never trained on; they are scored instead, against a flat-pitch baseline.
func intonationFitCommand(_ arguments: [String]) throws {
    var arguments = arguments
    func option(_ name: String, default value: Int, allowZero: Bool = false) throws -> Int {
        guard let i = arguments.firstIndex(of: name) else { return value }
        guard i + 1 < arguments.count, let v = Int(arguments[i + 1]), v > 0 || (allowZero && v == 0) else { throw UsageError() }
        arguments.removeSubrange(i...(i + 1))
        return v
    }
    let depth = try option("--depth", default: 10)
    let leaf = try option("--leaf", default: 40)
    let ljEvery = try option("--lj-every", default: 4)
    // --teacher-every N holds out every Nth utterance of each non-LJSpeech
    // corpus and scores the model on it too (0, the default: train on all).
    let teacherEvery = try option("--teacher-every", default: 0, allowZero: true)
    guard arguments.count >= 5, (arguments.count - 3) % 2 == 0 else { throw UsageError() }
    let lexicon = try Lexicon(contentsOf: URL(filePath: arguments[0]))
    let lts = try PropertyListDecoder().decode(LetterToSound.self, from: Data(contentsOf: URL(filePath: arguments[1])))
    let phonemizer = Phonemizer(lexicon: lexicon, letterToSound: lts)
    var tracker = EpochTracker()
    tracker.configuration.minimumFrequency = 75

    var training: [VowelPitches] = [], heldOut: [VowelPitches] = []
    var teacherHeldOut: [(name: String, pitches: [VowelPitches])] = []
    for c in stride(from: 3, to: arguments.count, by: 2) {
        let corpus = URL(filePath: arguments[c])
        let alignments = alignedPhones(try String(contentsOf: URL(filePath: arguments[c + 1]), encoding: .utf8))
        let entries = try loadCorpus(corpus)
        // Alignment order defines held-out indices, as in `evaluate`.
        let order = entries.map(\.id).filter { alignments[$0] != nil }
        let position = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
        let chosen = entries.filter { e in
            guard let i = position[e.id] else { return false }
            return !e.id.hasPrefix("LJ") || i % 64 == 32 || i % ljEvery == 0
        }
        let slots = Slots<VowelPitches>(count: chosen.count)
        DispatchQueue.concurrentPerform(iterations: chosen.count) { k in
            let e = chosen[k]
            guard let alignment = alignments[e.id],
                  let audio = try? MonoAudio(contentsOf: corpus.appending(path: "wavs/\(e.id).wav")) else { return }
            slots.set(k, vowelPitches(id: e.id, text: e.text, audio: audio, alignment: alignment, phonemizer: phonemizer, tracker: tracker))
        }
        var held: [VowelPitches] = []
        for (k, v) in slots.values.enumerated() {
            guard let v, let i = position[chosen[k].id] else { continue }
            if chosen[k].id.hasPrefix("LJ") {
                if i % 64 == 32 { heldOut.append(v) } else { training.append(v) }
            } else if teacherEvery > 0, i % teacherEvery == teacherEvery / 2 {
                held.append(v)
            } else {
                training.append(v)
            }
        }
        if !held.isEmpty { teacherHeldOut.append((corpus.path(), held)) }
        print("\(corpus.lastPathComponent): \(slots.values.compactMap { $0 }.count) of \(chosen.count) utterances measured")
    }

    var rows: [[Float]] = [], targets: [Float] = []
    for v in training { for (r, s) in zip(v.rows, v.semitones) { if let s { rows.append(r); targets.append(s) } } }
    let medians = training.map(\.medianHz).sorted()
    guard !medians.isEmpty, let tree = RegressionTree.fit(rows: rows, targets: targets, minimumLeaf: leaf, maximumDepth: depth) else { throw UsageError() }
    let model = IntonationModel(referenceHz: medians[medians.count / 2], tree: tree)
    try PropertyListEncoder.binary.encode(model).write(to: URL(filePath: arguments[2]))
    print("trained on \(rows.count) vowels from \(training.count) utterances: \(tree.nodes.count) nodes, reference \(Int(model.referenceHz)) Hz")

    report(tree, heldOut, name: "held-out LJSpeech")
    for t in teacherHeldOut { report(tree, t.pitches, name: "held-out \(t.name)") }
}

/// Prints RMS error in semitones and mean per-utterance correlation of
/// the tree's predictions over measured vowels.
func report(_ tree: RegressionTree, _ heldOut: [VowelPitches], name: String) {
    var squared = 0.0, flatSquared = 0.0, n = 0, correlations: [Double] = []
    var spreadRatios: [Double] = []   // predicted over real standard deviation, per sentence
    func sd(_ x: [Double]) -> Double {
        let m = x.reduce(0, +) / Double(x.count)
        return (x.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(x.count)).squareRoot()
    }
    for v in heldOut {
        var p: [Double] = [], a: [Double] = []
        for (r, s) in zip(v.rows, v.semitones) {
            guard let s, let y = tree.predict(r) else { continue }
            p.append(Double(y)); a.append(Double(s))
            squared += Double((y - s) * (y - s)); flatSquared += Double(s * s); n += 1
        }
        if let c = ReferenceComparison.pearson(p, a) { correlations.append(c) }
        if p.count >= 4, sd(a) > 0 { spreadRatios.append(sd(p) / sd(a)) }
    }
    guard n > 0 else { print("\(name): no vowels"); return }
    print(String(format: "%@: %d vowels, RMS error %.2f st (flat pitch %.2f st), mean per-sentence correlation %.3f over %d sentences",
                 name, n, (squared / Double(n)).squareRoot(), (flatSquared / Double(n)).squareRoot(),
                 correlations.reduce(0, +) / Double(max(1, correlations.count)), correlations.count))
    let ratios = spreadRatios.sorted()
    if !ratios.isEmpty {
        print(String(format: "pitch spread within a sentence, predicted over real: median %.2f (25th %.2f, 75th %.2f)",
                     ratios[ratios.count / 2], ratios[ratios.count / 4], ratios[3 * ratios.count / 4]))
    }
}

/// voicebuild duration-fit <cmudict.dict> <lts.plist> <out.plist> [--depth N] [--leaf N] [--every N] <corpus dir> <alignments.tsv>
/// Fits a duration predictor to the phones of an aligned corpus, skipping
/// words whose aligned phones differ from the phonemizer's. Utterances
/// held out by `voicebuild evaluate` (every 64th) are scored instead,
/// against per-phone medians by stress and phrase-final syllable (the
/// model selection uses without it).
func durationFitCommand(_ arguments: [String]) throws {
    var arguments = arguments
    func option(_ name: String, default value: Int) throws -> Int {
        guard let i = arguments.firstIndex(of: name) else { return value }
        guard i + 1 < arguments.count, let v = Int(arguments[i + 1]), v > 0 else { throw UsageError() }
        arguments.removeSubrange(i...(i + 1))
        return v
    }
    let depth = try option("--depth", default: 14)
    let leaf = try option("--leaf", default: 60)
    let every = try option("--every", default: 2)
    guard arguments.count == 5 else { throw UsageError() }
    let lexicon = try Lexicon(contentsOf: URL(filePath: arguments[0]))
    let lts = try PropertyListDecoder().decode(LetterToSound.self, from: Data(contentsOf: URL(filePath: arguments[1])))
    let phonemizer = Phonemizer(lexicon: lexicon, letterToSound: lts)
    let corpus = URL(filePath: arguments[3])
    let alignments = alignedPhones(try String(contentsOf: URL(filePath: arguments[4]), encoding: .utf8))
    let entries = try loadCorpus(corpus)
    let order = entries.map(\.id).filter { alignments[$0] != nil }
    let position = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
    let hop = 221, rate = 22_050.0   // alignment frames

    var training: [(row: [Float], y: Float)] = [], heldOut: [(row: [Float], y: Float)] = []
    var skippedWords = 0, words = 0
    for e in entries {
        guard let i = position[e.id], let alignment = alignments[e.id] else { continue }
        let held = i % 64 == 32
        guard held || i % every == 0 else { continue }
        let phrases = phonemizer.phonemize(e.text)
        let rows = DurationPredictor.features(phrases)
        var byWord: [Int: [(phone: String, start: Int, end: Int)]] = [:]
        for a in alignment { byWord[a.word, default: []].append((a.phone, a.start, a.end)) }
        var r = 0
        for (w, word) in phrases.flatMap(\.words).enumerated() {
            let aligned = byWord[w] ?? []
            words += 1
            let matches = aligned.map(\.phone) == word.phones.map(\.description)
            if !matches { skippedWords += 1 }
            for k in word.phones.indices {
                defer { r += 1 }
                guard matches, r < rows.count, aligned[k].end > aligned[k].start else { continue }
                let y = log2(Float((aligned[k].end - aligned[k].start) * hop))
                if held { heldOut.append((rows[r], y)) } else { training.append((rows[r], y)) }
            }
        }
    }
    print("\(training.count) training phones, \(heldOut.count) held out; \(skippedWords) of \(words) words skipped (alignment differs)")
    guard let tree = RegressionTree.fit(rows: training.map(\.row), targets: training.map(\.y), minimumLeaf: leaf, maximumDepth: depth) else { throw UsageError() }
    try PropertyListEncoder.binary.encode(DurationPredictor(tree: tree, sampleRate: rate)).write(to: URL(filePath: arguments[2]))

    // Baseline: median per (phone, stress, phrase-final syllable) from training.
    typealias F = DurationPredictor.Feature
    func key(_ row: [Float]) -> [Float] { [row[F.phone.rawValue], row[F.stress.rawValue], row[F.phraseFinalSyllable.rawValue]] }
    var groups: [[Float]: [Float]] = [:]
    for t in training { groups[key(t.row), default: []].append(t.y) }
    let medians = groups.mapValues { $0.sorted()[$0.count / 2] }
    var model = 0.0, base = 0.0, n = 0.0
    for h in heldOut {
        guard let p = tree.predict(h.row), let b = medians[key(h.row)] else { continue }
        model += Double((p - h.y) * (p - h.y)); base += Double((b - h.y) * (b - h.y)); n += 1
    }
    print(String(format: "trained: %d nodes. held-out RMS error %.3f octaves (per-phone medians %.3f) over %.0f phones",
                 tree.nodes.count, (model / n).squareRoot(), (base / n).squareRoot(), n))
}

/// voicebuild break-fit <cmudict.dict> <lts.plist> <out.plist> [--depth N] [--leaf N] <corpus dir> <alignments.tsv>
/// Fits a phrase-break model to where the speaker paused (at least
/// `minimumPause`) between words that punctuation does not separate. The
/// threshold maximizes F1 on the training junctures; utterances held out
/// by `evaluate` (every 64th) are scored.
func breakFitCommand(_ arguments: [String]) throws {
    var arguments = arguments
    func option(_ name: String, default value: Int) throws -> Int {
        guard let i = arguments.firstIndex(of: name) else { return value }
        guard i + 1 < arguments.count, let v = Int(arguments[i + 1]), v > 0 else { throw UsageError() }
        arguments.removeSubrange(i...(i + 1))
        return v
    }
    let depth = try option("--depth", default: 8)
    let leaf = try option("--leaf", default: 200)
    guard arguments.count == 5 else { throw UsageError() }
    let lexicon = try Lexicon(contentsOf: URL(filePath: arguments[0]))
    let lts = try PropertyListDecoder().decode(LetterToSound.self, from: Data(contentsOf: URL(filePath: arguments[1])))
    let phonemizer = Phonemizer(lexicon: lexicon, letterToSound: lts)
    let entries = try loadCorpus(URL(filePath: arguments[3]))
    let frameSeconds = 221.0 / 22_050, minimumPause = 0.15
    // Per utterance, rows in order: word index (nil for a pause) and frames.
    var rows: [String: [(word: Int?, start: Int, end: Int)]] = [:]
    var order: [String] = []
    for line in try String(contentsOf: URL(filePath: arguments[4]), encoding: .utf8).split(separator: "\n") where !line.hasPrefix("#") {
        let f = line.split(separator: "\t", omittingEmptySubsequences: false)
        guard f.count == 8, let start = Int(f[4]), let end = Int(f[7]) else { continue }
        let id = String(f[0])
        if order.last != id { order.append(id) }
        rows[id, default: []].append((Int(f[1]), start, end))
    }
    let position = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
    var train: [(row: [Float], y: Float)] = [], held: [(row: [Float], y: Float)] = []
    var pauses: [Double] = []
    for e in entries {
        guard let i = position[e.id], let r = rows[e.id] else { continue }
        let isHeld = i % 64 == 32
        // Longest pause after each word.
        var pauseAfter: [Int: Double] = [:]
        var lastWord: Int?
        for x in r {
            if let w = x.word { lastWord = w } else if let w = lastWord {
                pauseAfter[w] = max(pauseAfter[w] ?? 0, Double(x.end - x.start) * frameSeconds)
            }
        }
        let phrases = phonemizer.phonemize(e.text)
        var w = 0
        for (p, phrase) in phrases.enumerated() {
            let features = PhraseBreakModel.features(phrase, utteranceFinal: p == phrases.count - 1)
            for (k, row) in features.enumerated() {
                let pause = pauseAfter[w + k] ?? 0
                let y: Float = pause >= minimumPause ? 1 : 0
                if y == 1, !isHeld { pauses.append(pause) }
                if isHeld { held.append((row, y)) } else { train.append((row, y)) }
            }
            w += phrase.words.count
        }
    }
    guard let tree = RegressionTree.fit(rows: train.map(\.row), targets: train.map(\.y), minimumLeaf: leaf, maximumDepth: depth) else { throw UsageError() }
    func scores(_ set: [(row: [Float], y: Float)], _ t: Float) -> (precision: Double, recall: Double, f1: Double, predicted: Int) {
        var tp = 0.0, fp = 0.0, fn = 0.0, predicted = 0
        for s in set {
            let hit = (tree.predict(s.row) ?? 0) >= t
            if hit { predicted += 1 }
            if hit && s.y == 1 { tp += 1 } else if hit { fp += 1 } else if s.y == 1 { fn += 1 }
        }
        let p = tp / max(1, tp + fp), r = tp / max(1, tp + fn)
        return (p, r, p + r > 0 ? 2 * p * r / (p + r) : 0, predicted)
    }
    let threshold = stride(from: Float(0.2), through: 0.8, by: 0.05).max { scores(train, $0).f1 < scores(train, $1).f1 } ?? 0.5
    pauses.sort()
    let median = pauses.isEmpty ? 0.2 : pauses[pauses.count / 2]
    try PropertyListEncoder.binary.encode(PhraseBreakModel(tree: tree, threshold: threshold, pauseSeconds: median))
        .write(to: URL(filePath: arguments[2]))
    let h = scores(held, threshold)
    let actual = held.filter { $0.y == 1 }.count
    print(String(format: "%d training junctures (%.1f%% breaks), %d nodes, threshold %.2f, break pause %.0f ms",
                 train.count, 100 * Double(train.filter { $0.y == 1 }.count) / Double(train.count), tree.nodes.count, threshold, median * 1000))
    print(String(format: "held out: %d junctures, %d breaks, %d predicted; precision %.2f recall %.2f F1 %.2f",
                 held.count, actual, h.predicted, h.precision, h.recall, h.f1))
}
