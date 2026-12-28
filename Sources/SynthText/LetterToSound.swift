import Foundation

/// Letter-to-sound rules learned from a pronouncing dictionary, for words the
/// dictionary does not contain.
///
/// Classical and deterministic:
/// 1. Align letters to phones with hard (Viterbi) EM. Each letter emits nothing,
///    one phone, or two phones ("x" -> K S).
/// 2. For each letter, record its output under nested letter contexts, from the
///    letter alone out to 4 letters either side.
/// 3. Keep a context only where its majority output differs from what the next
///    more general context predicts. Prediction walks from the most specific
///    stored context to the most general and takes the first hit.
///
/// This is a pruned decision list over letter windows, in the family of
/// Festival's context-window letter-to-sound trees. Nothing is neural.
public struct LetterToSound: Sendable, Codable {
    /// Context levels, most general first: (left letters, right letters).
    /// Each level contains the previous one, so pruning against it is exact.
    static let levels: [(left: Int, right: Int)] = [
        (0, 0), (0, 1), (1, 1), (1, 2), (2, 2), (2, 3), (3, 3), (3, 4), (4, 4),
    ]

    /// Output labels: "" for silent letters, otherwise space-joined ARPAbet.
    var labels: [String]
    /// One table per level, packed context key to label index.
    var tables: [[UInt64: Int32]]

    public var ruleCount: Int { tables.reduce(0) { $0 + $1.count } }
    /// Repairs the two letter-to-sound faults that drop a syllable: a vowel
    /// letter group with no vowel phone (weybridge -> W B R IH JH) backs off
    /// to less specific contexts until one yields a vowel, and a final
    /// "sm"/"sms" gets the schwa CMUdict gives "-ism" (paroxysms).
    public var nucleusGuard = false
    private enum CodingKeys: String, CodingKey { case labels, tables }

    // MARK: Letters

    /// Letters the model understands. Anything else in a word is skipped.
    static let alphabet: [Character] = Array("abcdefghijklmnopqrstuvwxyz'")
    static let boundaryCode: UInt64 = 28   // padding beyond the word edge
    static let letterCode: [Character: UInt64] = Dictionary(
        uniqueKeysWithValues: alphabet.enumerated().map { ($1, UInt64($0 + 1)) })

    static func codes(_ word: String) -> [UInt64] {
        word.lowercased().compactMap { letterCode[$0] }
    }

    /// Packs the window around `position` into a key: 5 bits per letter.
    static func key(_ codes: [UInt64], _ position: Int, _ level: (left: Int, right: Int)) -> UInt64 {
        var key: UInt64 = 0
        for offset in -level.left...level.right {
            let index = position + offset
            let code = (0..<codes.count).contains(index) ? codes[index] : boundaryCode
            key = (key << 5) | code
        }
        return key
    }

    // MARK: Training

    public struct Evaluation: Sendable {
        public var words: Int
        public var wordsCorrect: Int
        public var wordAccuracy: Double { words == 0 ? 0 : Double(wordsCorrect) / Double(words) }
    }

    /// Trains on every entry whose spelling is all letters the model knows.
    /// `holdOut` returns true for words to leave out (for evaluation).
    public static func train(lexicon: Lexicon, holdOut: (String) -> Bool = { _ in false }) -> LetterToSound {
        var words: [(codes: [UInt64], phones: [StressedPhone])] = []
        for word in lexicon.entries.keys.sorted() where !holdOut(word) {
            let codes = Self.codes(word)
            guard codes.count == word.count, let phones = lexicon.entries[word]?.first else { continue }
            words.append((codes, phones))
        }
        let alignments = Aligner.align(words)

        var labelIndex: [String: Int32] = [:]
        var labels: [String] = []
        func intern(_ label: String) -> Int32 {
            if let index = labelIndex[label] { return index }
            let index = Int32(labels.count)
            labels.append(label)
            labelIndex[label] = index
            return index
        }

        // Count (key, label) per level by sorting packed pairs, then pick the
        // majority with ties broken by the smaller label index.
        var majority: [[UInt64: Int32]] = []
        for level in levels {
            var pairs: [(UInt64, Int32)] = []
            for (word, outputs) in zip(words, alignments) {
                for position in 0..<word.codes.count {
                    pairs.append((key(word.codes, position, level), intern(outputs[position])))
                }
            }
            pairs.sort { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1 < $1.1 }
            var table: [UInt64: Int32] = [:]
            var i = 0
            while i < pairs.count {
                let key = pairs[i].0
                var bestLabel = pairs[i].1, bestCount = 0
                while i < pairs.count && pairs[i].0 == key {
                    let label = pairs[i].1
                    var count = 0
                    while i < pairs.count && pairs[i].0 == key && pairs[i].1 == label { count += 1; i += 1 }
                    if count > bestCount { bestCount = count; bestLabel = label }
                }
                table[key] = bestLabel
            }
            majority.append(table)
        }

        // Prune: keep level 0 whole; keep a deeper key only when it changes the
        // answer its parent chain would give.
        var model = LetterToSound(labels: labels, tables: Array(repeating: [:], count: levels.count))
        model.tables[0] = majority[0]
        for levelIndex in 1..<levels.count {
            var kept: [UInt64: Int32] = [:]
            for word in words {
                for position in 0..<word.codes.count {
                    let k = key(word.codes, position, levels[levelIndex])
                    guard kept[k] == nil, let label = majority[levelIndex][k] else { continue }
                    if model.predictLabel(word.codes, position, maxLevel: levelIndex - 1) != label {
                        kept[k] = label
                    }
                }
            }
            model.tables[levelIndex] = kept
        }
        return model
    }

    // MARK: Prediction

    func predictLabel(_ codes: [UInt64], _ position: Int, maxLevel: Int) -> Int32? {
        for levelIndex in stride(from: maxLevel, through: 0, by: -1) {
            if let label = tables[levelIndex][Self.key(codes, position, Self.levels[levelIndex])] {
                return label
            }
        }
        return nil
    }

    /// Predicts a pronunciation. Letters outside a-z and apostrophe are skipped.
    public func pronounce(_ word: String) -> [StressedPhone] {
        let codes = Self.codes(word)
        var perLetter: [[StressedPhone]] = (0..<codes.count).map { position in
            guard let label = predictLabel(codes, position, maxLevel: Self.levels.count - 1) else { return [] }
            return phones(label)
        }
        if nucleusGuard {
            for group in Self.vowelGroups(codes) where !group.flatMap({ perLetter[$0] }).contains(where: \.phone.isVowel) {
                // Back off level by level, letter by letter, to the first vowel.
                search: for level in stride(from: Self.levels.count - 2, through: 0, by: -1) {
                    for position in group {
                        if let label = predictLabel(codes, position, maxLevel: level),
                           case let candidate = phones(label), candidate.contains(where: \.phone.isVowel) {
                            perLetter[position] = candidate
                            break search
                        }
                    }
                }
            }
        }
        var out = perLetter.flatMap { $0 }
        if nucleusGuard, let m = Self.syllabicM(word.lowercased(), out) {
            out.insert(StressedPhone(.AH, stress: 0), at: m)
        }
        return out
    }

    private func phones(_ label: Int32) -> [StressedPhone] {
        labels[Int(label)].split(separator: " ").compactMap { StressedPhone(arpabet: $0) }
    }

    static let vowelCodes: Set<UInt64> = Set("aeiouy".compactMap { letterCode[$0] })

    /// Runs of vowel letters that must carry a vowel sound: all but a silent
    /// final "e" (also in final "es"/"ed" after a consonant) and a
    /// consonantal "y" before a vowel.
    static func vowelGroups(_ codes: [UInt64]) -> [[Int]] {
        let e = letterCode["e"], y = letterCode["y"]
        var groups: [[Int]] = [], current: [Int] = []
        for (i, c) in codes.enumerated() {
            let consonantalY = c == y && i + 1 < codes.count && vowelCodes.contains(codes[i + 1]) && current.isEmpty
            if vowelCodes.contains(c) && !consonantalY { current.append(i) } else if !current.isEmpty { groups.append(current); current = [] }
        }
        if !current.isEmpty { groups.append(current) }
        let n = codes.count
        return groups.filter { g in
            guard g.count == 1, codes[g[0]] == e, g[0] > 0 else { return true }
            let silentFinal = g[0] == n - 1
                || (g[0] == n - 2 && [letterCode["s"], letterCode["d"]].contains(codes[n - 1]))
            return !silentFinal || groups.count == 1
        }
    }

    /// Index before which a schwa belongs when the word ends in a
    /// consonant + "m" (+ "s") but the phones end in S/Z M (Z).
    static func syllabicM(_ word: String, _ phones: [StressedPhone]) -> Int? {
        let tail = phones.suffix(word.hasSuffix("sms") ? 3 : 2).map(\.phone)
        if word.hasSuffix("sm"), tail.count == 2, [.S, .Z].contains(tail[0]), tail[1] == .M { return phones.count - 1 }
        if word.hasSuffix("sms"), tail.count == 3, [.S, .Z].contains(tail[0]), tail[1] == .M, tail[2] == .Z { return phones.count - 2 }
        return nil
    }

    public static func evaluate(_ model: LetterToSound, lexicon: Lexicon, words: [String]) -> Evaluation {
        var correct = 0, total = 0
        for word in words {
            let codes = Self.codes(word)
            guard codes.count == word.count else { continue }
            let references = lexicon.pronunciations(of: word)
            guard !references.isEmpty else { continue }
            total += 1
            if references.contains(model.pronounce(word)) { correct += 1 }
        }
        return Evaluation(words: total, wordsCorrect: correct)
    }
}

// MARK: - Letter-phone alignment

enum Aligner {
    /// Hard-EM alignment. Returns, for each word, one output label per letter.
    static func align(_ words: [(codes: [UInt64], phones: [StressedPhone])]) -> [[String]] {
        let letterCount = LetterToSound.alphabet.count + 1
        let phoneCount = Phone.allCases.count
        // Log-probabilities of each emission given the letter, ignoring stress.
        // Start roughly uniform, with silent letters and phone pairs penalised
        // so the first pass prefers one phone per letter.
        var silent = [Double](repeating: log(0.1), count: letterCount)
        var single = [[Double]](repeating: [Double](repeating: log(1.0 / Double(phoneCount)), count: phoneCount), count: letterCount)
        var pair: [[Int: Double]] = Array(repeating: [:], count: letterCount)
        let unseenPair = log(0.001 / Double(phoneCount * phoneCount))
        let iterations = 6

        var result: [[(kind: Int, phones: Range<Int>)]] = []
        for _ in 0..<iterations {
            result = words.map { word in
                bestAlignment(word.codes, word.phones.map { $0.phone.index },
                              silent: silent, single: single, pair: pair, unseenPair: unseenPair)
            }
            // Re-estimate with add-one smoothing.
            var silentCount = [Double](repeating: 1, count: letterCount)
            var singleCount = [[Double]](repeating: [Double](repeating: 1, count: phoneCount), count: letterCount)
            var pairCount: [[Int: Double]] = Array(repeating: [:], count: letterCount)
            for (word, alignment) in zip(words, result) {
                for (position, step) in alignment.enumerated() {
                    let letter = Int(word.codes[position])
                    let ids = word.phones[step.phones].map { $0.phone.index }
                    switch ids.count {
                    case 0: silentCount[letter] += 1
                    case 1: singleCount[letter][ids[0]] += 1
                    default: pairCount[letter][ids[0] * phoneCount + ids[1], default: 0] += 1
                    }
                }
            }
            for letter in 0..<letterCount {
                let total = silentCount[letter] + singleCount[letter].reduce(0, +) + pairCount[letter].values.reduce(0, +)
                silent[letter] = log(silentCount[letter] / total)
                single[letter] = singleCount[letter].map { log($0 / total) }
                pair[letter] = pairCount[letter].mapValues { log($0 / total) }
            }
        }
        return zip(words, result).map { word, alignment in
            alignment.map { step in word.phones[step.phones].map(\.description).joined(separator: " ") }
        }
    }

    private static func bestAlignment(
        _ letters: [UInt64], _ phones: [Int],
        silent: [Double], single: [[Double]], pair: [[Int: Double]], unseenPair: Double
    ) -> [(kind: Int, phones: Range<Int>)] {
        let n = letters.count, m = phones.count
        let phoneCount = Phone.allCases.count
        var score = [[Double]](repeating: [Double](repeating: -.infinity, count: m + 1), count: n + 1)
        var back = [[Int]](repeating: [Int](repeating: -1, count: m + 1), count: n + 1)
        score[0][0] = 0
        for i in 1...max(1, n) where n > 0 {
            let letter = Int(letters[i - 1])
            for j in 0...m {
                var best = score[i - 1][j] + silent[letter], from = 0
                if j >= 1 {
                    let s = score[i - 1][j - 1] + single[letter][phones[j - 1]]
                    if s > best { best = s; from = 1 }
                }
                if j >= 2 {
                    let s = score[i - 1][j - 2] + (pair[letter][phones[j - 2] * phoneCount + phones[j - 1]] ?? unseenPair)
                    if s > best { best = s; from = 2 }
                }
                score[i][j] = best
                back[i][j] = from
            }
        }
        // Words whose phones cannot fit (more than two per letter) fall back to
        // giving every leftover phone to the last letter.
        var steps: [(kind: Int, phones: Range<Int>)] = []
        var i = n, j = m
        if n > 0 && score[n][m] == -.infinity {
            let perLetter = (0..<n).map { k in min(k, m)..<min(k + 1, m) }
            return perLetter.enumerated().map { k, range in
                (1, k == n - 1 ? range.lowerBound..<m : range)
            }
        }
        while i > 0 {
            let from = back[i][j]
            steps.append((from, (j - from)..<j))
            j -= from
            i -= 1
        }
        return steps.reversed()
    }
}
