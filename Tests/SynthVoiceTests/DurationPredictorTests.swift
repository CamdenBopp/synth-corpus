import Foundation
import Testing
@testable import SynthText
@testable import SynthVoice

@Suite("Duration predictor")
struct DurationPredictorTests {
    typealias F = DurationPredictor.Feature

    @Test func featuresDescribeContext() {
        // "the pizza." : DH AH0 | P IY1 T S AH0, then a pause.
        let phrase = PhonemizedPhrase(words: [IntonationModelTests.word("the", "DH AH0"), IntonationModelTests.word("pizza", "P IY1 T S AH0")],
                                      ending: .major)
        let rows = DurationPredictor.features([phrase])
        #expect(rows.count == 7)
        let iy = rows[3]
        #expect(iy[F.phone.rawValue] == Float(Phone.IY.index))
        #expect(iy[F.stress.rawValue] == 1)
        #expect(iy[F.nextVoiced.rawValue] == 0)            // T follows
        #expect(iy[F.nextManner.rawValue] == 1)             // a stop
        #expect(iy[F.syllablesInWord.rawValue] == 2)
        #expect(iy[F.syllablesToWordEnd.rawValue] == 2)
        #expect(iy[F.syllablesToPhraseEnd.rawValue] == 2)
        #expect(iy[F.phraseFinalSyllable.rawValue] == 0)
        #expect(rows[0][F.afterPause.rawValue] == 1 && rows[0][F.functionWord.rawValue] == 1)
        let last = rows[6]
        #expect(last[F.beforePause.rawValue] == 1 && last[F.nextManner.rawValue] == 7 && last[F.nextVoiced.rawValue] == -1)
        #expect(last[F.phraseFinalSyllable.rawValue] == 1 && last[F.syllablesToWordEnd.rawValue] == 1)
        #expect(rows[5][F.syllablesToWordEnd.rawValue] == 1 && rows[5][F.phonesToWordEnd.rawValue] == 1)
    }

    @Test func phrasesWithoutPunctuationRunOn() {
        let a = PhonemizedPhrase(words: [IntonationModelTests.word("go", "G OW1")], ending: .none)
        let b = PhonemizedPhrase(words: [IntonationModelTests.word("now", "N AW1")], ending: .major)
        let rows = DurationPredictor.features([a, b])
        #expect(rows[1][F.beforePause.rawValue] == 0 && rows[1][F.nextManner.rawValue] == 4)
        #expect(rows[2][F.afterPause.rawValue] == 0 && rows[2][F.previousManner.rawValue] == 0)
    }

    @Test func predictionsScaleToTheVoiceRate() throws {
        // A one-leaf tree: log2 length 10, 1024 samples at 22050 Hz.
        let model = DurationPredictor(tree: RegressionTree(nodes: [.init(feature: -1, threshold: 0, left: -1, right: -1, value: 10)]), sampleRate: 22_050)
        let phrase = PhonemizedPhrase(words: [IntonationModelTests.word("go", "G OW1")], ending: .major)
        let lengths = model.samples([phrase], rate: 11_025)
        #expect(lengths == [512, 512])
    }

    @Test func expectedLengthsLandOnSpokenPhones() {
        var phones = [Phone.sil, .G, .OW, .sil].map { TargetPhone(phone: $0) }
        for i in 1...2 { phones[i].position = PhrasePosition(fromStart: i - 1, fromEnd: 2 - i, utteranceFinal: true, stressed: false) }
        Synthesizer.assignExpectedLengths(&phones, [300, 900])
        #expect(phones[1].position?.expectedSamples == 300 && phones[2].position?.expectedSamples == 900)
        var mismatched = phones
        mismatched[1].position?.expectedSamples = nil; mismatched[2].position?.expectedSamples = nil
        Synthesizer.assignExpectedLengths(&mismatched, [300])
        #expect(mismatched[1].position?.expectedSamples == nil)
    }

    @Test func selectionChargesAgainstThePredictedLength() {
        let selector = UnitSelector(database: UnitDatabase(sampleRate: 16_000, units: [], pool: PCMPool(samples: [])))
        var position = PhrasePosition(fromStart: 0, fromEnd: 0, utteranceFinal: true, stressed: true)
        position.expectedSamples = 1_000
        // A half of 500 samples is exactly half the expected length: free.
        #expect(selector.durationMismatch(500, .AA, 1, position) == 0)
        // Four times too long: two octaves, past the 0.8 tolerance.
        #expect(abs(selector.durationMismatch(2_000, .AA, 1, position) - 1.2) < 1e-5)
    }
}
