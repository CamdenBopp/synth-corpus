import Foundation
@testable import SynthDSP

/// SplitMix64: a tiny seeded generator so noise fixtures are identical on
/// every run and every machine.
struct SplitMix64: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

enum Fixtures {
    static let sampleRate = 22_050.0

    static func sine(frequency: Double, seconds: Double) -> MonoAudio {
        let count = Int(seconds * sampleRate)
        let samples = (0..<count).map { Float(sin(2 * .pi * frequency * Double($0) / sampleRate)) }
        return MonoAudio(samples: samples, sampleRate: sampleRate)
    }

    /// Impulse train through one two-pole resonator: a crude vowel-like
    /// source-filter signal whose strongest harmonic is not the fundamental.
    static func resonantPulseTrain(frequency: Double, formant: Double, bandwidth: Double, seconds: Double) -> MonoAudio {
        let count = Int(seconds * sampleRate)
        let period = sampleRate / frequency
        let r = exp(-.pi * bandwidth / sampleRate)
        let a1 = 2 * r * cos(2 * .pi * formant / sampleRate)
        let a2 = -r * r
        var y1 = 0.0, y2 = 0.0, phase = 0.0
        var samples = [Float](repeating: 0, count: count)
        for i in 0..<count {
            var input = 0.0
            phase += 1
            if phase >= period { phase -= period; input = 1 }
            let y = input + a1 * y1 + a2 * y2
            y2 = y1; y1 = y
            samples[i] = Float(y)
        }
        let peak = samples.map(abs).max() ?? 1
        return MonoAudio(samples: samples.map { $0 / peak }, sampleRate: sampleRate)
    }

    static func whiteNoise(seconds: Double, seed: UInt64) -> MonoAudio {
        var rng = SplitMix64(seed: seed)
        let count = Int(seconds * sampleRate)
        let samples = (0..<count).map { _ in Float.random(in: -1...1, using: &rng) }
        return MonoAudio(samples: samples, sampleRate: sampleRate)
    }

    static func median(_ values: [Double]) -> Double? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        return sorted[sorted.count / 2]
    }
}
