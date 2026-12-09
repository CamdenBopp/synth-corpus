import Foundation
import Testing
@testable import SynthDSP

@Suite("PSOLA")
struct PSOLATests {
    static let rate = GlottalFixtures.sampleRate

    /// F0 of a signal as REAPER measures it: median over voiced frames.
    static func medianF0(_ samples: [Float]) -> Double {
        let frames = EpochTracker().track(MonoAudio(samples: samples, sampleRate: rate)).frames
        let f0 = frames.compactMap(\.frequency).sorted()
        return f0.isEmpty ? 0 : Double(f0[f0.count / 2])
    }

    @Test func unchangedRequestReturnsTheInputExactly() {
        let (audio, pulses, _) = GlottalFixtures.pulseTrain(startHz: 140, endHz: 180, seconds: 0.5)
        let psola = PSOLA()
        let marks = psola.marks(epochs: pulses, count: audio.samples.count, sampleRate: Self.rate)
        let out = psola.render(audio.samples, marks: marks, warp: .identity(audio.samples.count)) { _ in 1 }
        #expect(out.count == audio.samples.count)
        let worst = zip(out, audio.samples).map { abs($0 - $1) }.max() ?? 1
        #expect(worst < 1e-6)
    }

    @Test(arguments: [0.8, 1.25, 1.5])
    func pitchFactorScalesF0(_ factor: Double) {
        let (audio, pulses, _) = GlottalFixtures.pulseTrain(startHz: 150, endHz: 150, seconds: 0.6)
        let psola = PSOLA()
        let marks = psola.marks(epochs: pulses, count: audio.samples.count, sampleRate: Self.rate)
        let out = psola.render(audio.samples, marks: marks, warp: .identity(audio.samples.count)) { _ in factor }
        #expect(out.count == audio.samples.count)
        let measured = Self.medianF0(out)
        #expect(abs(measured / (150 * factor) - 1) < 0.02, "wanted \(150 * factor) Hz, got \(measured)")
    }

    @Test func warpChangesLengthButNotPitch() {
        let (audio, pulses, _) = GlottalFixtures.pulseTrain(startHz: 160, endHz: 160, seconds: 0.5)
        let psola = PSOLA()
        let marks = psola.marks(epochs: pulses, count: audio.samples.count, sampleRate: Self.rate)
        let n = Double(audio.samples.count)
        let out = psola.render(audio.samples, marks: marks, warp: PSOLA.Warp(anchors: [(0, 0), (n, n * 1.5)])) { _ in 1 }
        #expect(out.count == Int((n * 1.5).rounded()))
        #expect(abs(Self.medianF0(out) / 160 - 1) < 0.02)
    }

    @Test func unvoicedGapsGetGridMarks() {
        // Epochs at 100 and 200, then nothing until the end: the long gap is
        // unvoiced and filled every 5 ms; the two close epochs are voiced.
        let psola = PSOLA()
        let marks = psola.marks(epochs: [100, 200], count: 2_000, sampleRate: 22_050)
        #expect(marks.first == PSOLA.Mark(sample: 0, voiced: false))
        #expect(marks.last == PSOLA.Mark(sample: 1_999, voiced: false))
        #expect(marks.filter(\.voiced).map(\.sample) == [100, 200])
        let gaps = zip(marks.dropFirst(), marks).map { $0.sample - $1.sample }
        #expect(gaps.allSatisfy { $0 <= 441 })
        #expect(marks.count > 15)
    }

    @Test func warpInvertsPiecewise() {
        let warp = PSOLA.Warp(anchors: [(0, 0), (100, 200), (200, 250)])
        #expect(warp.input(at: 100) == 50)
        #expect(warp.input(at: 225) == 150)
        #expect(warp.input(at: 999) == 200)
    }

    @Test("shiftPitch scales F0 and keeps length", arguments: [0.85, 1.2])
    func shiftPitchScalesF0(factor: Double) throws {
        let source = Fixtures.resonantPulseTrain(frequency: 140, formant: 700, bandwidth: 90, seconds: 1.0)
        let out = PSOLA().shiftPitch(source, by: factor)
        #expect(out.samples.count == source.samples.count)
        let f0 = try #require(Fixtures.median(YINPitchTracker().track(out).compactMap(\.frequency)))
        #expect(abs(f0 - 140 * factor) / (140 * factor) < 0.03, "factor \(factor): F0 \(f0)")
    }
}
