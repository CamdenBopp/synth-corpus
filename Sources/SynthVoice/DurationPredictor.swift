import Foundation
import SynthText

/// Expected length of every phone from a regression tree over its context,
/// learned from the speaker's recordings: the effects Klatt's duration rules
/// describe (a vowel shortens before a voiceless consonant, syllables shorten
/// in long words and lengthen before a pause, unstressed and function-word
/// syllables shrink) found from data rather than written by hand.
/// Deterministic at synthesis time.
public struct DurationPredictor: Sendable, Codable {
    /// Predicts log2 of the length in samples at `sampleRate`.
    public var tree: RegressionTree
    public var sampleRate: Double

    public init(tree: RegressionTree, sampleRate: Double) { self.tree = tree; self.sampleRate = sampleRate }

    /// Feature columns, in row order.
    public enum Feature: Int, CaseIterable, Sendable {
        case phone, manner, stress, previousManner, nextManner, nextVoiced, beforePause, afterPause,
             syllablesInWord, syllablesToWordEnd, phonesFromWordStart, phonesToWordEnd, functionWord,
             syllablesToPhraseEnd, phraseFinalSyllable, utteranceFinal, phraseKind, wordsInPhrase
    }

    /// Manner as a feature value; a pause is its own manner.
    static func manner(_ phone: Phone?) -> Float {
        guard let phone else { return 7 }
        return switch phone.manner {
        case .vowel: 0
        case .stop: 1
        case .fricative: 2
        case .affricate: 3
        case .nasal: 4
        case .liquid: 5
        case .glide: 6
        case .silence: 7
        }
    }

    static func voiced(_ phone: Phone) -> Bool {
        switch phone.manner {
        case .vowel, .nasal, .liquid, .glide: true
        default: [.B, .D, .G, .V, .DH, .Z, .ZH, .JH].contains(phone)
        }
    }

    /// One row per phone of `phrases`, in spoken order. A phrase that ends
    /// in punctuation (or the last one) is followed by a pause.
    public static func features(_ phrases: [PhonemizedPhrase]) -> [[Float]] {
        var rows: [[Float]] = []
        // Neighbours run across phrase edges that have no pause.
        let all = phrases.flatMap { $0.words.flatMap(\.phones) }
        var overall = 0
        for (p, phrase) in phrases.enumerated() {
            let pauseAfter = phrase.ending != .none || p == phrases.count - 1
            let pauseBefore = p == 0 || phrases[p - 1].ending != .none
            let kind: IntonationModel.PhraseKind = switch phrase.ending {
            case .question: IntonationModel.whWords.contains(phrase.words.first?.text.lowercased() ?? "") ? .whQuestion : .yesNoQuestion
            case .minor: p == phrases.count - 1 ? .final : .comma
            case .major, .none: .final
            }
            let phones = phrase.words.flatMap(\.phones)
            let vowelsInPhrase = phones.filter { $0.phone.isVowel }.count
            var vowelsSoFar = 0
            var index = 0
            for word in phrase.words {
                let content = !IntonationModel.functionWords.contains(word.text.lowercased())
                let syllables = word.phones.filter { $0.phone.isVowel }.count
                for (k, ph) in word.phones.enumerated() {
                    let previous = index > 0 || (!pauseBefore && overall > 0) ? all[overall - 1].phone : nil
                    let next = index + 1 < phones.count || (!pauseAfter && overall + 1 < all.count) ? all[overall + 1].phone : nil
                    var row = [Float](repeating: 0, count: Feature.allCases.count)
                    row[Feature.phone.rawValue] = Float(ph.phone.index)
                    row[Feature.manner.rawValue] = manner(ph.phone)
                    row[Feature.stress.rawValue] = ph.stress.map(Float.init) ?? -1
                    row[Feature.previousManner.rawValue] = manner(previous)
                    row[Feature.nextManner.rawValue] = manner(next)
                    row[Feature.nextVoiced.rawValue] = next.map { voiced($0) ? 1 : 0 } ?? -1
                    row[Feature.beforePause.rawValue] = next == nil ? 1 : 0
                    row[Feature.afterPause.rawValue] = previous == nil ? 1 : 0
                    row[Feature.syllablesInWord.rawValue] = Float(syllables)
                    // Counting this phone's own vowel: 1 in the last syllable.
                    let vowelsAhead = word.phones[k...].filter { $0.phone.isVowel }.count
                    row[Feature.syllablesToWordEnd.rawValue] = Float(vowelsAhead)
                    row[Feature.phonesFromWordStart.rawValue] = Float(k)
                    row[Feature.phonesToWordEnd.rawValue] = Float(word.phones.count - 1 - k)
                    row[Feature.functionWord.rawValue] = content ? 0 : 1
                    let vowelsAheadInPhrase = vowelsInPhrase - vowelsSoFar
                    row[Feature.syllablesToPhraseEnd.rawValue] = Float(vowelsAheadInPhrase)
                    row[Feature.phraseFinalSyllable.rawValue] = vowelsAheadInPhrase <= 1 ? 1 : 0
                    row[Feature.utteranceFinal.rawValue] = p == phrases.count - 1 ? 1 : 0
                    row[Feature.phraseKind.rawValue] = Float(kind.rawValue)
                    row[Feature.wordsInPhrase.rawValue] = Float(phrase.words.count)
                    rows.append(row)
                    if ph.phone.isVowel { vowelsSoFar += 1 }
                    index += 1; overall += 1
                }
            }
        }
        return rows
    }

    /// Expected length in samples at `rate` for each phone, in spoken order.
    public func samples(_ phrases: [PhonemizedPhrase], rate: Double) -> [Float?] {
        Self.features(phrases).map { row in tree.predict(row).map { pow(2, $0) * Float(rate / sampleRate) } }
    }
}
