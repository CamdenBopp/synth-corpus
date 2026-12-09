import Foundation
import Testing
@testable import SynthVoice

@Suite("Join gain")
struct JoinGainTests {
    static let rate = 16_000.0

    /// A tone at amplitude 0.1 that jumps to 0.4 (+12 dB) at sample 4000.
    static func stepped() -> [Float] {
        (0..<8_000).map { n in Float(sin(2 * Double.pi * 200 * Double(n) / rate)) * (n < 4_000 ? 0.1 : 0.4) }
    }

    static func rms(_ x: ArraySlice<Float>) -> Float { (x.reduce(0) { $0 + $1 * $1 } / Float(x.count)).squareRoot() }

    @Test func aLoudJoinIsBroughtDownToTheAllowance() {
        var samples = Self.stepped()
        Synthesizer.matchJoinGain(&samples, at: [4_000], share: 1, sampleRate: Self.rate)
        // 5 ms each side (one period of 200 Hz is 80 samples): the gain is
        // full at the join and eases off, so at least half of the 10.5 dB
        // excess is gone here.
        let before = Self.rms(samples[3_920..<4_000]), after = Self.rms(samples[4_000..<4_080])
        let step = 20 * log10(after / before)
        #expect(step < 12 - 10.5 / 2, "\(step)")
        // Past the ramp the audio is untouched.
        #expect(abs(Self.rms(samples[6_000..<7_000]) - Self.rms(Self.stepped()[6_000..<7_000])) < 1e-4)
    }

    @Test func aStepWithinTheAllowanceIsLeftAlone() {
        var samples: [Float] = (0..<8_000).map { n in Float(sin(2 * Double.pi * 200 * Double(n) / Self.rate)) * (n < 4_000 ? 0.1 : 0.11) }
        let original = samples
        Synthesizer.matchJoinGain(&samples, at: [4_000], share: 1, sampleRate: Self.rate)
        #expect(samples == original)
    }
}
