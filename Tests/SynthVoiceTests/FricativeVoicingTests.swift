import Foundation
import Testing
@testable import SynthText
@testable import SynthVoice

@Suite("Fricative voicing")
struct FricativeVoicingTests {
    static let rate = 16_000.0
    static let half = 1_600

    /// Hiss (every sample's sign flips: energy near Nyquist), plus a
    /// 120 Hz voice bar when `voiced`.
    static func fricative(voiced: Bool) -> [Float] {
        var g = SystemRandomNumberGenerator()
        return (0..<half).map { n in
            let hiss = Float.random(in: 0.05...0.1, using: &g) * (n % 2 == 0 ? 1 : -1)
            return hiss + (voiced ? 0.1 * Float(sin(2 * Double.pi * 120 * Double(n) / rate)) : 0)
        }
    }

    /// Units 0 and 1: Z-IY with a voiced and a devoiced Z. Units 2 and 3:
    /// sil-Z, the same.
    static func selector() -> UnitSelector {
        let edge = JoinFeatures(cepstrum: [Float](repeating: 0, count: JoinFeatures.cepstrumCount), f0: nil)
        let context = UnitContext(leftStress: nil, rightStress: 1, wordBoundary: false, pauseBefore: false, pauseAfter: false)
        var samples: [Float] = []
        var units: [DiphoneUnit] = []
        for (left, right, zLeft) in [(Phone.Z, Phone.IY, true), (.sil, .Z, false)] {
            for voiced in [true, false] {
                let start = samples.count
                let other = [Float](repeating: 0, count: half)
                samples += zLeft ? fricative(voiced: voiced) + other : other + fricative(voiced: voiced)
                units.append(DiphoneUnit(left: left, right: right, context: context, start: start, end: start + 2 * half,
                                         boundary: start + half, startJoin: edge, endJoin: edge, utterance: 0, position: 0))
            }
        }
        let pool = PCMPool(samples: samples.map { Int16(max(-1, min(1, $0)) * 32_000) })
        var selector = UnitSelector(database: UnitDatabase(sampleRate: rate, units: units, pool: pool))
        selector.weights.fricativeVoicing = 10
        return selector
    }

    static func target(_ left: Phone, _ right: Phone, next: Phone?) -> DiphoneTarget {
        var t = DiphoneTarget(left: left, right: right,
                              context: UnitContext(leftStress: nil, rightStress: 1, wordBoundary: false, pauseBefore: false, pauseAfter: false))
        t.next = next
        return t
    }

    @Test func voiceBarSeparatesVoicedFromDevoiced() {
        let voiced = UnitSelector.voiceBar(Self.fricative(voiced: true), sampleRate: Self.rate)
        let devoiced = UnitSelector.voiceBar(Self.fricative(voiced: false), sampleRate: Self.rate)
        #expect(voiced > 0.2, "\(voiced)")
        #expect(devoiced < 0.01, "\(devoiced)")
    }

    @Test func aDevoicedZBeforeAVowelCosts() {
        let selector = Self.selector()
        let opening = Self.target(.Z, .IY, next: nil)
        #expect(selector.fricativeCost(0, opening) == 0)
        #expect(selector.fricativeCost(1, opening) > 9)
        // The Z closing the unit before ("sil Z" then "Z IY") is charged too.
        let closing = Self.target(.sil, .Z, next: .IY)
        #expect(selector.fricativeCost(2, closing) == 0)
        #expect(selector.fricativeCost(3, closing) > 9)
        // A Z before a pause may devoice: no charge.
        #expect(selector.fricativeCost(3, Self.target(.sil, .Z, next: .sil)) == 0)
    }

}
