import Foundation
import Testing
@testable import SynthText
@testable import SynthVoice

@Suite("Word-final stop gain")
struct CodaStopGainTests {
    @Test func onlyAWordsLastDOrTIsChosen() {
        // "tried to": T R AY D | T UW, then a pause.
        let phones: [(phone: Phone, word: Int?)] = [(.T, 0), (.R, 0), (.AY, 0), (.D, 0), (.T, 1), (.UW, 1), (.sil, nil)]
        #expect(Synthesizer.wordFinalStops(phones) == [3])
    }

    @Test func aWiderSetChoosesOtherFinalPhones() {
        // "causes": K AA Z IH Z, then "they".
        let phones: [(phone: Phone, word: Int?)] = [(.K, 0), (.AA, 0), (.Z, 0), (.IH, 0), (.Z, 0), (.DH, 1), (.EY, 1)]
        #expect(Synthesizer.wordFinalStops(phones).isEmpty)
        #expect(Synthesizer.wordFinalStops(phones, of: [.S, .Z]) == [4])
    }

    @Test func theSpanIsRaisedAndRampedAtItsEdges() {
        var samples = [Float](repeating: 0.1, count: 1_000)
        Synthesizer.applyGain(&samples, spans: [200..<600], db: 6, rampSeconds: 0.005, sampleRate: 10_000)
        let full = 0.1 * Float(pow(10, 6.0 / 20))
        #expect(abs(samples[400] - full) < 1e-5)
        #expect(samples[100] == 0.1 && samples[700] == 0.1)
        #expect(samples[200] == 0.1 && samples[225] > 0.1 && samples[225] < full)
    }
}
