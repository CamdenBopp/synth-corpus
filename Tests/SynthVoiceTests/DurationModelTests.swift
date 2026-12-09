import Foundation
import Testing
@testable import SynthText
@testable import SynthVoice

/// Units cut from utterances whose phone lengths are known exactly: phone k
/// spans [s_k, s_k + L_k), and unit i runs from the middle of phone i to the
/// middle of phone i + 1, as the voice builder cuts them.
enum DurationFixture {
    static func units(_ utterances: [[(Phone, Int?, Int)]]) -> [DiphoneUnit] {
        var units: [DiphoneUnit] = []
        var offset = 0
        for (u, phones) in utterances.enumerated() {
            var starts: [Int] = []
            for (_, _, length) in phones { starts.append(offset); offset += length }
            let middle = { (k: Int) in starts[k] + phones[k].2 / 2 }
            for i in 0..<(phones.count - 1) {
                let context = UnitContext(leftStress: phones[i].1, rightStress: phones[i + 1].1, wordBoundary: false,
                                          pauseBefore: phones[i].0 == .sil, pauseAfter: phones[i + 1].0 == .sil)
                let edge = JoinFeatures(cepstrum: Array(repeating: 0, count: 13), f0: nil)
                units.append(DiphoneUnit(left: phones[i].0, right: phones[i + 1].0, context: context,
                                         start: middle(i), end: middle(i + 1), boundary: starts[i + 1],
                                         startJoin: edge, endJoin: edge, utterance: Int32(u), position: Int32(i)))
            }
        }
        return units
    }

    /// "sil AA1 M AA1 sil": the first AA is mid-phrase (100), the second is
    /// in the final syllable (160).
    static let lengthening: [(Phone, Int?, Int)] = [(.sil, nil, 400), (.AA, 1, 100), (.M, nil, 60), (.AA, 1, 160), (.sil, nil, 400)]
}

@Suite("Duration model")
struct DurationModelTests {
    @Test("Learns phrase-final lengthening from phone lengths")
    func finalLengthening() throws {
        let units = DurationFixture.units(Array(repeating: DurationFixture.lengthening, count: 25))
        let model = DurationModel(phones: CorpusPhone.all(units))
        #expect(model.samples(.AA, stress: 1, finalSyllable: false) == 100)
        #expect(model.samples(.AA, stress: 1, finalSyllable: true) == 160)
        #expect(model.samples(.M, stress: nil, finalSyllable: false) == 60)
    }

    @Test("A sparse bin backs off to the phone's broader median")
    func backoff() {
        let units = DurationFixture.units(Array(repeating: DurationFixture.lengthening, count: 25))
        let model = DurationModel(phones: CorpusPhone.all(units))
        // No secondary-stressed AA in the corpus: falls back to all AA.
        #expect(model.samples(.AA, stress: 2, finalSyllable: false) != nil)
        #expect(model.samples(.ZH, stress: nil, finalSyllable: false) == nil)
    }

    @Test("A unit far longer than expected costs more than one at the expected length")
    func selectorChargesDuration() throws {
        var units = DurationFixture.units(Array(repeating: DurationFixture.lengthening, count: 25))
        // Mid-phrase AA1-M units; copy one and stretch its AA half to 4x.
        let typical = try #require(units.firstIndex { $0.left == .AA && $0.right == .M })
        var long = units[typical]
        long.utterance = 99
        long.start = long.boundary - 4 * (long.boundary - long.start)
        units.append(long)
        let selector = UnitSelector(database: UnitDatabase(sampleRate: 16_000, units: units, pool: PCMPool(samples: [])))
        var phones: [TargetPhone] = [.init(phone: .sil), .init(phone: .AA, stress: 1, word: 0), .init(phone: .M, word: 0),
                                     .init(phone: .AA, stress: 1, word: 0), .init(phone: .sil)]
        Synthesizer.assignPhrasePositions(&phones, endings: [.none, .none, .none, .none, .none])
        var target = DiphoneTarget.sequence(phones)[1]
        target.previous = nil; target.next = nil   // the copy has no recorded neighbours
        let gap = selector.targetCost(Int32(units.count - 1), target) - selector.targetCost(Int32(typical), target)
        // A 4x half is 2 octaves off; minus the tolerance, per octave.
        let w = selector.weights
        #expect(abs(gap - w.duration * (2 - w.durationTolerance)) < 0.01, "gap \(gap)")
    }
}
