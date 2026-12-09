import Foundation
import SynthText

/// Per-vowel pitch targets from a regression tree over what the front end
/// knows about each syllable: stress, word class, place in the word and the
/// phrase, the phrase's kind, and where its accents fall. Learned offline
/// from recordings (and a reference voice's renderings); deterministic at
/// synthesis time.
public struct IntonationModel: Sendable, Codable {
    /// Predictions are semitones relative to this pitch (the training
    /// vowels' median).
    public var referenceHz: Float
    public var tree: RegressionTree

    public init(referenceHz: Float, tree: RegressionTree) { self.referenceHz = referenceHz; self.tree = tree }

    /// Feature columns, in row order. Closed set: a new feature is a new case.
    public enum Feature: Int, CaseIterable, Sendable {
        case stress, functionWord, syllablesInWord, syllablesToWordEnd, wordsFromPhraseStart, wordsToPhraseEnd,
             syllablesFromPhraseStart, syllablesToPhraseEnd, phraseKind, utteranceFinal, nuclear, firstAccent,
             phraseIndex, phrasesInUtterance, relativePosition,
             // Accents (stressed content syllables) before this vowel in its
             // phrase, and after it: each peak in a reading sits lower.
             accentsBefore, accentsAfter,
             // A content word already said in this utterance is deaccented.
             given,
             // Stress of the vowels either side (-1 at the phrase's edges).
             previousStress, nextStress,
             // log2 of the word's frequency rank in the LJSpeech text, and
             // the rarest content word of the phrase.
             informativeness, rarestInPhrase
    }

    /// Phrase kinds, as feature values.
    public enum PhraseKind: Int, Sendable { case final, comma, yesNoQuestion, whQuestion }

    static let functionWords: Set<String> = [
        "a", "an", "the", "and", "or", "but", "nor", "so", "if", "of", "to", "in", "on", "at", "by", "for", "with", "from",
        "as", "into", "onto", "than", "that", "this", "these", "those", "it", "its", "it's", "i", "me", "my", "you", "your",
        "he", "him", "his", "she", "her", "we", "us", "our", "they", "them", "their", "is", "am", "are", "was", "were",
        "be", "been", "being", "do", "does", "did", "have", "has", "had", "will", "would", "can", "could", "shall",
        "should", "may", "might", "must", "not", "there", "then", "which", "who", "whom", "what", "when", "where",
        "why", "how", "all", "some", "any", "no", "up", "out", "about", "over", "after", "before", "while", "because",
        "we'll", "i'm", "you're", "don't", "let's", "i'll", "we're", "they're", "that's"]

    static let whWords: Set<String> = ["who", "whom", "whose", "what", "when", "where", "why", "which", "how"]

    /// One feature row per vowel, in spoken order.
    public static func features(_ phrases: [PhonemizedPhrase]) -> [[Float]] {
        var rows: [[Float]] = []
        let phraseCount = phrases.count
        var said: Set<String> = []
        for (p, phrase) in phrases.enumerated() {
            let kind: PhraseKind = switch phrase.ending {
            case .question: whWords.contains(phrase.words.first?.text.lowercased() ?? "") ? .whQuestion : .yesNoQuestion
            case .minor: p == phraseCount - 1 ? .final : .comma
            case .major, .none: .final
            }
            // Vowels of the phrase with their word.
            var vowels: [(word: Int, stress: Int, content: Bool)] = []
            for (w, word) in phrase.words.enumerated() {
                let content = !functionWords.contains(word.text.lowercased())
                for ph in word.phones where ph.phone.isVowel { vowels.append((w, ph.stress ?? 0, content)) }
            }
            let information = phrase.words.map { WordFrequency.informativeness($0.text) }
            let rarest = phrase.words.indices.filter { !functionWords.contains(phrase.words[$0].text.lowercased()) }
                .max { information[$0] < information[$1] }
            let accented = vowels.indices.filter { vowels[$0].stress == 1 && vowels[$0].content }
            let nuclear = accented.last, first = accented.first
            // Words already said before this phrase or earlier in it.
            var givenWords = [Bool](repeating: false, count: phrase.words.count)
            for (w, word) in phrase.words.enumerated() {
                let key = word.text.lowercased()
                if !functionWords.contains(key) { givenWords[w] = said.contains(key); said.insert(key) }
            }
            for (k, v) in vowels.enumerated() {
                let inWord = vowels.indices.filter { vowels[$0].word == v.word }
                var row = [Float](repeating: 0, count: Feature.allCases.count)
                row[Feature.stress.rawValue] = Float(v.stress)
                row[Feature.functionWord.rawValue] = v.content ? 0 : 1
                row[Feature.syllablesInWord.rawValue] = Float(inWord.count)
                row[Feature.syllablesToWordEnd.rawValue] = Float((inWord.last ?? k) - k)
                row[Feature.wordsFromPhraseStart.rawValue] = Float(v.word)
                row[Feature.wordsToPhraseEnd.rawValue] = Float(phrase.words.count - 1 - v.word)
                row[Feature.syllablesFromPhraseStart.rawValue] = Float(k)
                row[Feature.syllablesToPhraseEnd.rawValue] = Float(vowels.count - 1 - k)
                row[Feature.phraseKind.rawValue] = Float(kind.rawValue)
                row[Feature.utteranceFinal.rawValue] = p == phraseCount - 1 ? 1 : 0
                // -1 before the nuclear accent, 0 on it, 1 after (the tail).
                row[Feature.nuclear.rawValue] = nuclear.map { Float((k > $0 ? 1 : 0) - (k < $0 ? 1 : 0)) } ?? 2
                row[Feature.firstAccent.rawValue] = first.map { Float((k > $0 ? 1 : 0) - (k < $0 ? 1 : 0)) } ?? 2
                row[Feature.phraseIndex.rawValue] = Float(p)
                row[Feature.phrasesInUtterance.rawValue] = Float(phraseCount)
                row[Feature.relativePosition.rawValue] = vowels.count > 1 ? Float(k) / Float(vowels.count - 1) : 1
                row[Feature.accentsBefore.rawValue] = Float(accented.filter { $0 < k }.count)
                row[Feature.accentsAfter.rawValue] = Float(accented.filter { $0 > k }.count)
                row[Feature.given.rawValue] = givenWords[v.word] ? 1 : 0
                row[Feature.previousStress.rawValue] = k > 0 ? Float(vowels[k - 1].stress) : -1
                row[Feature.nextStress.rawValue] = k + 1 < vowels.count ? Float(vowels[k + 1].stress) : -1
                row[Feature.informativeness.rawValue] = information[v.word]
                row[Feature.rarestInPhrase.rawValue] = rarest == v.word ? 1 : 0
                rows.append(row)
            }
        }
        return rows
    }

    /// Target pitch in Hz for each vowel, in spoken order; nil where the
    /// tree cannot answer.
    public func targets(_ phrases: [PhonemizedPhrase], spreadScale: Float = 1) -> [Float?] {
        let semitones = Self.features(phrases).map { tree.predict($0) }
        let scaled = Self.expand(semitones, by: spreadScale)
        return scaled.map { $0.map { referenceHz * pow(2, $0 / 12) } }
    }

    /// Spreads predictions around their mean by `scale`. A regression tree
    /// predicts each vowel's average pitch, so its contours move about half
    /// as far as the speaker's (held-out spread ratio 0.51); scaling them
    /// back up is the simple form of global-variance compensation (Toda and
    /// Tokuda 2007).
    static func expand(_ semitones: [Float?], by scale: Float) -> [Float?] {
        let known = semitones.compactMap { $0 }
        guard scale != 1, !known.isEmpty else { return semitones }
        let mean = known.reduce(0, +) / Float(known.count)
        return semitones.map { $0.map { mean + scale * ($0 - mean) } }
    }
}

/// A binary regression tree: each internal node sends a row left when its
/// feature is at or below the threshold. Fitted by greedy variance
/// reduction; deterministic (ties go to the lowest feature, then the lowest
/// threshold).
public struct RegressionTree: Sendable, Codable, Equatable {
    public struct Node: Sendable, Codable, Equatable {
        /// -1 for a leaf.
        public var feature: Int
        public var threshold: Float
        public var left: Int
        public var right: Int
        public var value: Float
    }
    public var nodes: [Node]

    /// The leaf value for `row`, or nil when the tree is malformed (it is
    /// decoded from a file) or the row is too short.
    public func predict(_ row: [Float]) -> Float? {
        var i = 0
        for _ in 0...nodes.count {
            guard nodes.indices.contains(i) else { return nil }
            let n = nodes[i]
            guard n.feature >= 0 else { return n.value }
            guard row.indices.contains(n.feature) else { return nil }
            i = row[n.feature] <= n.threshold ? n.left : n.right
        }
        return nil   // a cycle
    }

    /// Fits rows to targets. Leaves hold at least `minimumLeaf` rows; the
    /// tree is at most `maximumDepth` splits deep.
    public static func fit(rows: [[Float]], targets: [Float], minimumLeaf: Int, maximumDepth: Int) -> RegressionTree? {
        guard rows.count == targets.count, let width = rows.first?.count, rows.allSatisfy({ $0.count == width }),
              minimumLeaf > 0 else { return nil }
        var tree = RegressionTree(nodes: [])
        let featureCount = rows[0].count
        func mean(_ idx: [Int]) -> Float { Float(idx.reduce(0.0) { $0 + Double(targets[$1]) } / Double(idx.count)) }
        func grow(_ idx: [Int], depth: Int) -> Int {
            let me = tree.nodes.count
            tree.nodes.append(Node(feature: -1, threshold: 0, left: -1, right: -1, value: mean(idx)))
            guard depth < maximumDepth, idx.count >= 2 * minimumLeaf else { return me }
            var total = 0.0, totalSquares = 0.0
            for i in idx { total += Double(targets[i]); totalSquares += Double(targets[i]) * Double(targets[i]) }
            let parentSSE = totalSquares - total * total / Double(idx.count)
            var best: (gain: Double, feature: Int, threshold: Float)?
            for f in 0..<featureCount {
                let sorted = idx.sorted { rows[$0][f] != rows[$1][f] ? rows[$0][f] < rows[$1][f] : $0 < $1 }
                var leftSum = 0.0, leftSquares = 0.0
                for (k, i) in sorted.enumerated().dropLast() {
                    let y = Double(targets[i]); leftSum += y; leftSquares += y * y
                    let n = k + 1
                    let here = rows[i][f], next = rows[sorted[k + 1]][f]
                    guard here != next, n >= minimumLeaf, idx.count - n >= minimumLeaf else { continue }
                    let rightSum = total - leftSum, rightSquares = totalSquares - leftSquares
                    let sse = (leftSquares - leftSum * leftSum / Double(n)) + (rightSquares - rightSum * rightSum / Double(idx.count - n))
                    let gain = parentSSE - sse
                    if gain > (best?.gain ?? 1e-9) { best = (gain, f, (here + next) / 2) }
                }
            }
            guard let best else { return me }
            let left = idx.filter { rows[$0][best.feature] <= best.threshold }
            let right = idx.filter { rows[$0][best.feature] > best.threshold }
            let l = grow(left, depth: depth + 1)
            let r = grow(right, depth: depth + 1)
            tree.nodes[me].feature = best.feature
            tree.nodes[me].threshold = best.threshold
            tree.nodes[me].left = l
            tree.nodes[me].right = r
            return me
        }
        _ = grow(Array(rows.indices), depth: 0)
        return tree
    }
}
