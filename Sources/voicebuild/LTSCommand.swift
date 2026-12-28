import Foundation
import SynthText

/// voicebuild lts <cmudict.dict> <out.plist>
/// Trains letter-to-sound rules, reports held-out word accuracy (every 20th
/// word held out), then retrains on everything and saves the model.
func ltsCommand(_ arguments: [String]) throws {
    guard arguments.count == 2 else { throw UsageError() }
    let lexicon = try Lexicon(contentsOf: URL(filePath: arguments[0]))
    print("lexicon: \(lexicon.count) words, \(lexicon.issues.count) unparsed lines")
    let words = lexicon.entries.keys.sorted()
    let heldOut = Set(words.enumerated().filter { $0.offset % 20 == 0 }.map(\.element))
    let clock = ContinuousClock()
    let start = clock.now
    var model = LetterToSound.train(lexicon: lexicon) { heldOut.contains($0) }
    let trainTime = clock.now - start
    let evaluation = LetterToSound.evaluate(model, lexicon: lexicon, words: heldOut.sorted())
    print(String(format: "held-out word accuracy %.1f%% (%d of %d), %d rules, trained in %@",
                 evaluation.wordAccuracy * 100, evaluation.wordsCorrect, evaluation.words, model.ruleCount,
                 "\(trainTime)"))
    var guarded = model
    guarded.nucleusGuard = true
    let guardedEvaluation = LetterToSound.evaluate(guarded, lexicon: lexicon, words: heldOut.sorted())
    let changed = heldOut.filter { model.pronounce($0) != guarded.pronounce($0) }.count
    print(String(format: "with nucleus guard %.1f%% (%d of %d); %d held-out words changed",
                 guardedEvaluation.wordAccuracy * 100, guardedEvaluation.wordsCorrect, guardedEvaluation.words, changed))
    for word in ["weybridge", "paroxysms", "rhythms", "prism"] {
        print("  \(word): \(model.pronounce(word).map(\.description).joined(separator: " ")) -> \(guarded.pronounce(word).map(\.description).joined(separator: " "))")
    }
    for word in ["synthesizer", "voiceover", "kubernetes", "camden", "photograph", "knight", "thoughtfully"] {
        print("  \(word): \(model.pronounce(word).map(\.description).joined(separator: " "))")
    }
    model = LetterToSound.train(lexicon: lexicon)
    let data = try PropertyListEncoder.binary.encode(model)
    try data.write(to: URL(filePath: arguments[1]))
    print("saved \(model.ruleCount) rules, \(data.count / 1024) KB")
}

struct UsageError: Error {}

extension PropertyListEncoder {
    static var binary: PropertyListEncoder {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        return encoder
    }
}

/// voicebuild morph-eval <cmudict.dict>
/// Held-out comparison of the morphological fallback with letter-to-sound:
/// every 20th word is hidden (from the rules' training and from the
/// lexicon lookup); for the words morphology can build, how often each
/// matches the dictionary exactly, and phone error rate.
func morphEvalCommand(_ arguments: [String]) throws {
    guard arguments.count == 1 || arguments.count == 2 else { throw UsageError() }
    let lexicon = try Lexicon(contentsOf: URL(filePath: arguments[0]))
    let words = lexicon.entries.keys.sorted()
    let heldOut = Set(words.enumerated().filter { $0.offset % 20 == 0 }.map(\.element))
    let lts = LetterToSound.train(lexicon: lexicon) { heldOut.contains($0) }
    var phonemizer = Phonemizer(lexicon: lexicon, letterToSound: lts)
    phonemizer.morphology = true
    phonemizer.compounds = arguments.count == 2 && arguments[1] == "--compounds"
    func distance(_ a: [String], _ b: [String]) -> Int {
        var d = Array(0...b.count)
        for i in 1...max(1, a.count) where !a.isEmpty {
            var prev = d[0]; d[0] = i
            for j in stride(from: 1, through: b.count, by: 1) {
                let cur = min(d[j] + 1, d[j - 1] + 1, prev + (a[i - 1] == b[j - 1] ? 0 : 1)); prev = d[j]; d[j] = cur
            }
        }
        return a.isEmpty ? b.count : d[b.count]
    }
    var n = 0, morphExact = 0, ltsExact = 0, morphErrors = 0, ltsErrors = 0, phones = 0
    var morphNoStress = 0, ltsNoStress = 0
    var examples: [String] = []
    for word in heldOut.sorted() where word.allSatisfy({ $0.isLetter || $0 == "'" }) {
        guard let truth = lexicon.pronunciations(of: word).first,
              let morph = phonemizer.morphological(word, depth: Phonemizer.morphologyDepth, hiding: word) else { continue }
        let guess = lts.pronounce(word)
        let t = truth.map(\.description), m = morph.map(\.description), g = guess.map(\.description)
        let strip = { (x: [String]) in x.map { s in s.filter { $0.isLetter } } }
        let variants = lexicon.pronunciations(of: word).map { $0.map(\.description) }
        n += 1; phones += t.count
        if variants.contains(m) { morphExact += 1 }
        if variants.contains(g) { ltsExact += 1 }
        if variants.map(strip).contains(strip(m)) { morphNoStress += 1 }
        if variants.map(strip).contains(strip(g)) { ltsNoStress += 1 }
        morphErrors += variants.map { distance($0, m) }.min() ?? 0
        ltsErrors += variants.map { distance($0, g) }.min() ?? 0
        if !variants.contains(m), examples.count < 40 { examples.append("\(word): morph \(m.joined(separator: " ")) | dict \(t.joined(separator: " ")) | lts \(g.joined(separator: " "))") }
    }
    print("\(heldOut.count) held-out words; morphology builds \(n)")
    print(String(format: "exact: morphology %.1f%%, letter-to-sound %.1f%%; ignoring stress: %.1f%%, %.1f%%; phone errors per 100 phones: %.1f, %.1f",
                 100 * Double(morphExact) / Double(n), 100 * Double(ltsExact) / Double(n),
                 100 * Double(morphNoStress) / Double(n), 100 * Double(ltsNoStress) / Double(n),
                 100 * Double(morphErrors) / Double(phones), 100 * Double(ltsErrors) / Double(phones)))
    for e in examples { print("  " + e) }
}
