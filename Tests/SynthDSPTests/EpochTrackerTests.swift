import Foundation
import Testing
@testable import SynthDSP

/// Glottal-pulse-train fixtures with known closure instants.
enum GlottalFixtures {
    static let sampleRate = 22_050.0
    static let openingFraction = 0.40
    static let closingFraction = 0.16

    /// Voiced fixture whose instantaneous F0 runs linearly from `startHz`
    /// to `endHz`. The source is the derivative of a Rosenberg glottal flow
    /// pulse (opening 40 % of the period, closing 16 %), the shape REAPER's
    /// residual is meant to approximate: a gradual negative lobe that snaps
    /// back to zero at closure. Each closure is placed on an integer sample,
    /// so the true glottal closure instants are exact. Two resonances stand
    /// in for the vocal tract.
    static func pulseTrain(startHz: Double, endHz: Double, seconds: Double) -> (audio: MonoAudio, pulses: [Int], f0: (Double) -> Double) {
        let count = Int(seconds * sampleRate)
        let f0 = { (t: Double) in startHz + (endHz - startHz) * t / seconds }
        // Closure times: integrate the F0 track, round each to a sample.
        var pulses: [Int] = []
        var phase = 0.0
        for i in 0..<count {
            phase += f0(Double(i) / sampleRate) / sampleRate
            if phase >= 1 {
                phase -= 1
                pulses.append(i)
            }
        }
        var excitation = [Double](repeating: 0, count: count)
        for closure in pulses {
            let period = sampleRate / f0(Double(closure) / sampleRate)
            let opening = openingFraction * period, closing = closingFraction * period
            let onset = Double(closure) - opening - closing
            var n = Int(onset.rounded(.up))
            while n <= closure {
                let t = Double(n) - onset
                if n >= 0 {
                    excitation[n] += t <= opening
                        ? 0.5 * .pi / opening * sin(.pi * t / opening)
                        : -.pi / (2 * closing) * sin(.pi * (t - opening) / (2 * closing))
                }
                n += 1
            }
        }
        var signal = excitation
        for (formant, bandwidth) in [(500.0, 80.0), (1500.0, 120.0)] {
            let r = exp(-.pi * bandwidth / sampleRate)
            let a1 = 2 * r * cos(2 * .pi * formant / sampleRate), a2 = -r * r
            var y1 = 0.0, y2 = 0.0
            for i in 0..<count {
                let y = signal[i] + a1 * y1 + a2 * y2
                y2 = y1; y1 = y
                signal[i] = y
            }
        }
        let peak = signal.map(abs).max() ?? 1
        let samples = signal.map { Float(0.5 * $0 / peak) }
        return (MonoAudio(samples: samples, sampleRate: sampleRate), pulses, f0)
    }
}

@Suite("REAPER epoch tracker")
struct EpochTrackerTests {
    let tracker = EpochTracker()
    /// Edge frames and pulses are left out of the synthetic checks: REAPER
    /// needs a period of context on both sides before it commits to voicing.
    static let edgeSeconds = 0.05

    /// Checks one synthetic fixture: interior frames voiced and within 1 %
    /// of the true F0, every interior closure marked within 1 sample, and
    /// no epoch farther than 1 sample from a true closure.
    func checkPulseTrain(startHz: Double, endHz: Double, seconds: Double) {
        let fixture = GlottalFixtures.pulseTrain(startHz: startHz, endHz: endHz, seconds: seconds)
        let result = tracker.track(fixture.audio)
        let interior = result.frames.filter { $0.time > Self.edgeSeconds && $0.time < seconds - Self.edgeSeconds }
        #expect(!interior.isEmpty)
        for frame in interior {
            guard let hz = frame.frequency else {
                Issue.record("frame at \(frame.time) s is unvoiced in a voiced fixture")
                continue
            }
            let truth = fixture.f0(frame.time)
            #expect(abs(hz / truth - 1) < 0.01, "frame at \(frame.time) s: \(hz) Hz, true \(truth) Hz")
        }
        let edge = Int(Self.edgeSeconds * GlottalFixtures.sampleRate)
        let last = fixture.audio.samples.count - edge
        for pulse in fixture.pulses where pulse > edge && pulse < last {
            let nearest = result.epochs.map { abs($0 - pulse) }.min() ?? .max
            #expect(nearest <= 1, "closure at sample \(pulse): nearest epoch \(nearest) samples away")
        }
        for epoch in result.epochs {
            let nearest = fixture.pulses.map { abs($0 - epoch) }.min() ?? .max
            #expect(nearest <= 1, "epoch at sample \(epoch) is \(nearest) samples from any closure")
        }
    }

    @Test("Steady glottal pulse trains: F0 within 1 %, epochs within 1 sample", arguments: [120.0, 220.0])
    func steadyPulseTrain(frequency: Double) {
        checkPulseTrain(startHz: frequency, endHz: frequency, seconds: 0.5)
    }

    @Test("A 100 to 200 Hz glide: F0 within 1 %, epochs within 1 sample")
    func glide() {
        checkPulseTrain(startHz: 100, endHz: 200, seconds: 1.0)
    }

    @Test("White noise is unvoiced and has no epochs", arguments: [1, 42] as [UInt64])
    func noiseIsUnvoiced(seed: UInt64) {
        let result = tracker.track(Fixtures.whiteNoise(seconds: 0.5, seed: seed))
        #expect(!result.frames.isEmpty)
        #expect(result.frames.allSatisfy { $0.frequency == nil })
        #expect(result.epochs.isEmpty)
    }

    @Test("Silence is unvoiced over its whole length, never a made-up pitch")
    func silenceIsUnvoiced() {
        let silence = MonoAudio(samples: .init(repeating: 0, count: 11_025), sampleRate: Fixtures.sampleRate)
        let result = tracker.track(silence)
        #expect(result.frames.count == 100)
        #expect(result.frames.allSatisfy { $0.frequency == nil && $0.aperiodicity == 1 })
        #expect(result.epochs.isEmpty)
    }

    @Test("Real speech matches the C++ REAPER output exactly")
    func matchesReference() throws {
        let audio = try #require(ReaperReferenceFixture.audio())
        #expect(audio.samples.count == 26_460)
        let result = tracker.track(audio)
        #expect(result.epochs == ReaperReferenceFixture.epochs)
        let periods = result.frames.map { frame in
            frame.frequency.map { Int((ReaperReferenceFixture.sampleRate / $0).rounded()) } ?? 0
        }
        #expect(periods == ReaperReferenceFixture.periods)
        for (i, frame) in result.frames.enumerated() {
            #expect(abs(frame.time - Double(i) * 0.005) < 1e-6)
            #expect((0...1).contains(frame.aperiodicity))
        }
    }

    /// FNV-1a 64 over the IEEE bit patterns of a float array.
    static func fnv1a(_ values: [Float]) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for v in values {
            hash ^= UInt64(v.bitPattern)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return hash
    }

    /// Sizes and FNV-1a hashes of the C++ debug dumps (`reaper -d`) for the
    /// reference excerpt, from REAPER built with -ffp-contract=off. Default
    /// clang builds fuse multiply-adds, which changes low bits from the
    /// first FFT on; the port does no fusing, so it matches the strict build.
    static let referenceStages: [String: (count: Int, hash: UInt64)] = [
        "pcm": (26460, 0xfcee0c2bf84c08d5),
        "resid": (26460, 0xb12b6507fadbfed6),
        "nresid": (26460, 0x58bfb6b0ec72436c),
        "bprms": (589, 0x467e9d24c6c540a0),
        "onsetp": (589, 0x21646eecc4ec264a),
        "offsetp": (589, 0x78c04b183118bba2),
        "pvoiced": (589, 0x7e690b23c31e8dc8),
        "pvals": (26460, 0x13905176e01015ee),
        "bestcorr": (2454, 0xb2ae86a26fc652d2),
        "f0ap": (585, 0x7da000c7d8869a07),
    ]

    @Test("Every intermediate stage is bit-identical to the C++ on real speech",
          arguments: ["pcm", "resid", "nresid", "bprms", "onsetp", "offsetp", "pvoiced", "pvals", "bestcorr", "f0ap"])
    func stagesMatchReference(stage: String) throws {
        let audio = try #require(ReaperReferenceFixture.audio())
        let expected = try #require(Self.referenceStages[stage])
        let values = try #require(tracker.diagnostics(audio)[stage], "port has no \(stage) stage")
        #expect(values.count == expected.count)
        #expect(Self.fnv1a(values) == expected.hash, "\(stage) differs from the C++ in at least one bit")
    }

    @Test("Identical input gives bit-identical output")
    func deterministic() {
        let audio = GlottalFixtures.pulseTrain(startHz: 140, endHz: 160, seconds: 0.3).audio
        #expect(tracker.track(audio) == tracker.track(audio))
    }

    @Test("Audio shorter than 50 ms, or with NaN samples, does not crash")
    func degenerateInput() {
        #expect(tracker.track(MonoAudio(samples: [0, 0, 0], sampleRate: Fixtures.sampleRate)).frames.isEmpty)
        var samples = Fixtures.sine(frequency: 150, seconds: 0.3).samples
        samples[100] = .nan
        samples[200] = .infinity
        _ = tracker.track(MonoAudio(samples: samples, sampleRate: Fixtures.sampleRate))
    }
}
