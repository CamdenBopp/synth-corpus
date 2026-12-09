import Foundation
import Testing
@testable import SynthText
@testable import SynthVoice

@Suite("Tail pitch")
struct TailPitchTests {
    static let rate = 16_000.0
    static let half = 3_200   // 0.2 s left half

    /// One AA-sil unit whose left half is a tone gliding from `from` to
    /// `to` Hz, followed by silence.
    static func database(from: Double, to: Double) -> UnitDatabase {
        var samples: [Int16] = []
        var phase = 0.0
        for n in 0..<half {
            let hz = from + (to - from) * Double(n) / Double(half)
            phase += 2 * .pi * hz / rate
            samples.append(Int16(8_000 * sin(phase)))
        }
        samples += [Int16](repeating: 0, count: half)
        let edge = JoinFeatures(cepstrum: [Float](repeating: 0, count: JoinFeatures.cepstrumCount), f0: nil)
        let unit = DiphoneUnit(left: .AA, right: .sil,
                               context: UnitContext(leftStress: 1, rightStress: nil, wordBoundary: true, pauseBefore: false, pauseAfter: true),
                               start: 0, end: 2 * half, boundary: half, startJoin: edge, endJoin: edge, utterance: 0, position: 0)
        return UnitDatabase(sampleRate: rate, units: [unit], pool: PCMPool(samples: samples))
    }

    @Test func tailReadsTheEndOfTheVowel() throws {
        let rising = try #require(UnitSelector.tailF0(Self.database(from: 140, to: 280).units[0], Self.database(from: 140, to: 280)))
        let steady = try #require(UnitSelector.tailF0(Self.database(from: 140, to: 140).units[0], Self.database(from: 140, to: 140)))
        #expect(rising > 240, "\(rising)")
        #expect(abs(steady - 140) < 5, "\(steady)")
    }

    @Test func onlyTheUtterancesLastVowelIsTailed() {
        func target(_ left: Phone, _ right: Phone, final: Bool, finalSyllable: Bool) -> DiphoneTarget {
            var t = DiphoneTarget(left: left, right: right,
                                  context: UnitContext(leftStress: 1, rightStress: nil, wordBoundary: false, pauseBefore: false, pauseAfter: false))
            t.leftPosition = PhrasePosition(fromStart: 3, fromEnd: 1, utteranceFinal: final, stressed: true, finalSyllable: finalSyllable)
            return t
        }
        #expect(UnitSelector.endsUtterance(target(.EY, .Z, final: true, finalSyllable: true)))
        #expect(UnitSelector.endsUtterance(target(.ER, .sil, final: true, finalSyllable: true)))
        #expect(!UnitSelector.endsUtterance(target(.EY, .Z, final: false, finalSyllable: true)))
        #expect(!UnitSelector.endsUtterance(target(.EY, .Z, final: true, finalSyllable: false)))
        #expect(!UnitSelector.endsUtterance(target(.D, .EY, final: true, finalSyllable: true)))
    }

    @Test func flatOrRisingEndingsFallShort() throws {
        let position = PhrasePosition(fromStart: 3, fromEnd: 1, utteranceFinal: true, stressed: true, finalSyllable: true)
        func shortfall(from: Double, to: Double, _ position: PhrasePosition) -> Float {
            var selector = UnitSelector(database: Self.database(from: from, to: to))
            selector.weights.tailFall = 1
            return selector.tailFallShortfall(0, position)
        }
        #expect(shortfall(from: 200, to: 140, position) == 0)
        #expect(shortfall(from: 140, to: 140, position) > 0.15)
        #expect(shortfall(from: 140, to: 180, position) > shortfall(from: 140, to: 140, position))
        var question = position
        question.question = true
        #expect(shortfall(from: 140, to: 180, question) == 0)
    }
}
