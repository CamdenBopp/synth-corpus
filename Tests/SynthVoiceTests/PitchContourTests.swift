import Foundation
import Testing
@testable import SynthText
@testable import SynthVoice

/// Chained units for utterances given as phones with the F0 at each phone's
/// middle (nil for unvoiced). Audio is irrelevant here, so the pool is empty.
enum PitchFixture {
    static func units(_ utterances: [[(Phone, Float?)]]) -> [DiphoneUnit] {
        var units: [DiphoneUnit] = []
        for (u, phones) in utterances.enumerated() {
            for i in 0..<(phones.count - 1) {
                let context = UnitContext(leftStress: nil, rightStress: nil, wordBoundary: false,
                                          pauseBefore: phones[i].0 == .sil, pauseAfter: phones[i + 1].0 == .sil)
                units.append(DiphoneUnit(left: phones[i].0, right: phones[i + 1].0, context: context,
                                         start: 0, end: 0, boundary: 0,
                                         startJoin: JoinFeatures(cepstrum: Array(repeating: 0, count: 13), f0: phones[i].1),
                                         endJoin: JoinFeatures(cepstrum: Array(repeating: 0, count: 13), f0: phones[i + 1].1),
                                         utterance: Int32(u), position: Int32(i)))
            }
        }
        return units
    }

    /// "sil AA M AA M AA sil" falling 20 Hz per phone from 250 Hz.
    static let falling: [(Phone, Float?)] = [(.sil, nil), (.AA, 250), (.M, 230), (.AA, 210), (.M, 190), (.AA, 170), (.sil, nil)]
}

@Suite("Pitch contour")
struct PitchContourTests {
    @Test("Learns a phrase's fall from its first phone to its last")
    func learnsFall() throws {
        let contour = PitchContour(units: PitchFixture.units(Array(repeating: PitchFixture.falling, count: 5)))
        let first = PhrasePosition(fromStart: 0, fromEnd: 4, utteranceFinal: true, stressed: false)
        let last = PhrasePosition(fromStart: 4, fromEnd: 0, utteranceFinal: true, stressed: false)
        #expect(try #require(contour.target(first)) == 250)
        #expect(try #require(contour.target(last)) == 170)
    }

    @Test("Only the last phrase of an utterance is utterance-final")
    func finalPhrase() throws {
        let twoPhrases: [(Phone, Float?)] = [(.sil, nil), (.AA, 220), (.M, 220), (.sil, nil), (.AA, 150), (.M, 150), (.sil, nil)]
        let contour = PitchContour(units: PitchFixture.units(Array(repeating: twoPhrases, count: 3)))
        let end = { (final: Bool) in PhrasePosition(fromStart: 1, fromEnd: 0, utteranceFinal: final, stressed: false) }
        #expect(try #require(contour.target(end(false))) == 220)
        #expect(try #require(contour.target(end(true))) == 150)
    }

    @Test("A unit pitched far from the contour costs more than one on it")
    func selectorChargesPitch() throws {
        // Five falling utterances, plus one AA-sil unit an octave above the
        // phrase-final target.
        var units = PitchFixture.units(Array(repeating: PitchFixture.falling, count: 5))
        let onContour = try #require(units.lastIndex { $0.left == .AA && $0.right == .sil })
        var high = units[onContour]
        high.utterance = 99
        high.startJoin.f0 = 340
        units.append(high)
        let selector = UnitSelector(database: UnitDatabase(sampleRate: 16_000, units: units, pool: PCMPool(samples: [])))
        var target = DiphoneTarget.sequence([.init(phone: .M, word: 0), .init(phone: .AA, word: 0), .init(phone: .sil)])[1]
        target.leftPosition = PhrasePosition(fromStart: 4, fromEnd: 0, utteranceFinal: true, stressed: false)
        target.previous = nil   // the copy has no recorded neighbours; keep context cost out of it
        let w = selector.weights
        let gap = selector.targetCost(Int32(units.count - 1), target) - selector.targetCost(Int32(onContour), target)
        // 340 vs 170 Hz is 12 semitones; minus the tolerance, per octave.
        #expect(abs(gap - w.pitch * (12 - w.pitchTolerance) / 12) < 0.01, "gap \(gap)")
    }

    @Test("Phrase positions: runs between pauses, the last one utterance-final")
    func positions() throws {
        var phones: [TargetPhone] = [.init(phone: .sil), .init(phone: .AA, stress: 1, word: 0), .init(phone: .M, word: 0), .init(phone: .sil),
                                     .init(phone: .AA, stress: 0, word: 1), .init(phone: .M, word: 1), .init(phone: .sil)]
        Synthesizer.assignPhrasePositions(&phones, endings: [.none, .minor, .minor, .none, .question, .question, .none])
        #expect(phones[0].position == nil)
        #expect(phones[1].position == PhrasePosition(fromStart: 0, fromEnd: 1, utteranceFinal: false, question: false, stressed: true,
                                                     finalSyllable: true))
        #expect(phones[5].position == PhrasePosition(fromStart: 1, fromEnd: 0, utteranceFinal: true, question: true, stressed: false,
                                                     finalSyllable: true))
    }
}

@Suite("Question intonation")
struct QuestionIntonationTests {
    @Test("A yes/no question's ending target rises; a statement's does not")
    func riseTarget() throws {
        let contour = PitchContour(units: PitchFixture.units(Array(repeating: PitchFixture.falling, count: 5)))
        let end = { (question: Bool) in PhrasePosition(fromStart: 4, fromEnd: 0, utteranceFinal: true, question: question, stressed: false) }
        let statement = try #require(contour.target(end(false)))
        let question = try #require(contour.target(end(true)))
        #expect(12 * log2(question / statement) > 6, "statement \(statement) Hz, question \(question) Hz")
    }

    @Test("Wh-questions fall like statements; yes/no questions rise")
    func whQuestions() {
        func phrase(_ words: [String]) -> PhonemizedPhrase {
            PhonemizedPhrase(words: words.map { PhonemizedWord(text: $0, phones: [], source: .lexicon) }, ending: .question)
        }
        #expect(Synthesizer.pitchEnding(phrase(["Where", "is", "it"])) == .major)
        #expect(Synthesizer.pitchEnding(phrase(["how", "many"])) == .major)
        #expect(Synthesizer.pitchEnding(phrase(["Is", "it", "on"])) == .question)
    }

    @Test("At a rising ending, a pitch-less vowel costs more than a high one")
    func unvoicedVowelPaysAtRise() throws {
        var units = PitchFixture.units(Array(repeating: PitchFixture.falling, count: 5))
        let original = try #require(units.lastIndex { $0.left == .AA && $0.right == .sil })
        var silent = units[original]
        silent.utterance = 98
        silent.startJoin.f0 = nil
        var high = units[original]
        high.utterance = 99
        high.startJoin.f0 = 400
        units += [silent, high]
        let selector = UnitSelector(database: UnitDatabase(sampleRate: 16_000, units: units, pool: PCMPool(samples: [])))
        var target = DiphoneTarget.sequence([.init(phone: .M, word: 0), .init(phone: .AA, word: 0), .init(phone: .sil)])[1]
        target.leftPosition = PhrasePosition(fromStart: 4, fromEnd: 0, utteranceFinal: true, question: true, stressed: false)
        target.previous = nil
        #expect(selector.targetCost(Int32(units.count - 2), target) > selector.targetCost(Int32(units.count - 1), target))
    }
}
