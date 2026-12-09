import Foundation
import SynthText

/// Where to breathe inside a phrase: a regression tree over each word
/// juncture that punctuation does not already break, learned from where
/// the speaker paused (Taylor & Black's CART phrasing, 1998). Readers
/// pause before "and", "that", "which", "to" and after long subjects;
/// punctuation alone never finds those. Deterministic at synthesis time.
public struct PhraseBreakModel: Sendable, Codable {
    /// Predicts the probability of a pause after a word.
    public var tree: RegressionTree
    /// Breaks where the prediction reaches this.
    public var threshold: Float
    /// Pause length for a predicted break, in seconds.
    public var pauseSeconds: Double

    public init(tree: RegressionTree, threshold: Float, pauseSeconds: Double) {
        self.tree = tree; self.threshold = threshold; self.pauseSeconds = pauseSeconds
    }

    public enum Feature: Int, CaseIterable, Sendable {
        case wordsFromPhraseStart, wordsToPhraseEnd, wordsInPhrase, syllablesFromPhraseStart, syllablesToPhraseEnd,
             currentClass, nextClass, currentSyllables, nextSyllables, utteranceFinalPhrase
    }

    /// Word classes as feature values: 0 content, 1 coordinator, 2
    /// relative/complementizer, 3 "to", 4 preposition, 5 determiner,
    /// 6 pronoun, 7 auxiliary, 8 other wh-word.
    static let classes: [String: Float] = {
        var c: [String: Float] = [:]
        for w in ["and", "or", "but", "nor", "yet", "so"] { c[w] = 1 }
        for w in ["that", "which", "who", "whom", "whose"] { c[w] = 2 }
        c["to"] = 3
        for w in ["of", "in", "on", "by", "with", "from", "for", "at", "as", "into", "onto", "upon", "about", "after", "before",
                  "during", "under", "over", "between", "through", "against", "without", "within", "until", "since", "than", "like"] { c[w] = 4 }
        for w in ["the", "a", "an", "this", "these", "those", "his", "her", "its", "their", "our", "my", "your", "some", "any", "no", "every", "each"] { c[w] = 5 }
        for w in ["he", "she", "it", "they", "we", "i", "you", "him", "them", "us", "me"] { c[w] = 6 }
        for w in ["was", "were", "is", "are", "be", "been", "being", "had", "has", "have", "would", "could", "should", "will",
                  "shall", "may", "might", "must", "can", "did", "do", "does", "not"] { c[w] = 7 }
        for w in ["when", "where", "why", "how", "what", "while", "because", "if", "although", "though", "whether"] { c[w] = 8 }
        return c
    }()

    static func wordClass(_ word: PhonemizedWord) -> Float {
        classes[word.text.lowercased().trimmingCharacters(in: .punctuationCharacters)] ?? 0
    }

    static func syllables(_ word: PhonemizedWord) -> Float { Float(word.phones.filter { $0.phone.isVowel }.count) }

    /// One row per juncture after word k of `phrase` (k from 0 to count - 2).
    public static func features(_ phrase: PhonemizedPhrase, utteranceFinal: Bool) -> [[Float]] {
        let words = phrase.words
        guard words.count >= 2 else { return [] }
        let syllables = words.map(Self.syllables)
        let total = syllables.reduce(0, +)
        var before: Float = 0
        var rows: [[Float]] = []
        for k in 0..<(words.count - 1) {
            before += syllables[k]
            var row = [Float](repeating: 0, count: Feature.allCases.count)
            row[Feature.wordsFromPhraseStart.rawValue] = Float(k + 1)
            row[Feature.wordsToPhraseEnd.rawValue] = Float(words.count - k - 1)
            row[Feature.wordsInPhrase.rawValue] = Float(words.count)
            row[Feature.syllablesFromPhraseStart.rawValue] = before
            row[Feature.syllablesToPhraseEnd.rawValue] = total - before
            row[Feature.currentClass.rawValue] = wordClass(words[k])
            row[Feature.nextClass.rawValue] = wordClass(words[k + 1])
            row[Feature.currentSyllables.rawValue] = syllables[k]
            row[Feature.nextSyllables.rawValue] = syllables[k + 1]
            row[Feature.utteranceFinalPhrase.rawValue] = utteranceFinal ? 1 : 0
            rows.append(row)
        }
        return rows
    }

    /// `phrases` with a break inserted (a phrase ending `.minor`) at every
    /// juncture the model predicts. A phrase is split at most where the
    /// prediction is highest first, and no piece is left shorter than
    /// `minimumWords` words.
    public func apply(_ phrases: [PhonemizedPhrase], minimumWords: Int = 3) -> [PhonemizedPhrase] {
        var out: [PhonemizedPhrase] = []
        for (p, phrase) in phrases.enumerated() {
            let rows = Self.features(phrase, utteranceFinal: p == phrases.count - 1)
            var scored: [(word: Int, p: Float)] = []
            for (k, row) in rows.enumerated() {
                if let p = tree.predict(row), p >= threshold { scored.append((k, p)) }
            }
            scored.sort { $0.p != $1.p ? $0.p > $1.p : $0.word < $1.word }
            var cuts: [Int] = []   // break after word k
            for (k, _) in scored {
                let edges = ([-1] + cuts + [phrase.words.count - 1]).sorted()
                guard let i = edges.firstIndex(where: { $0 >= k }), i > 0 else { continue }
                if k - edges[i - 1] >= minimumWords && edges[i] - k >= minimumWords { cuts.append(k) }
            }
            var start = 0
            for k in cuts.sorted() {
                out.append(PhonemizedPhrase(words: Array(phrase.words[start...k]), ending: .minor))
                start = k + 1
            }
            out.append(PhonemizedPhrase(words: Array(phrase.words[start...]), ending: phrase.ending))
        }
        return out
    }
}
