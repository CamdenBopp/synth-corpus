import Testing
@testable import SynthDSP

@Suite("WSOLA time stretch")
struct TimeStretchTests {
    let stretcher = TimeStretcher()
    let tracker = YINPitchTracker()

    @Test("Duration scales by 1/rate and pitch is unchanged", arguments: [0.75, 1.5, 2.0, 3.0])
    func rateKeepsPitch(rate: Double) throws {
        let source = Fixtures.resonantPulseTrain(frequency: 140, formant: 700, bandwidth: 90, seconds: 1.0)
        let out = stretcher.stretch(source, rate: rate)
        #expect(abs(out.duration - source.duration / rate) < 0.002)
        let f0 = try #require(Fixtures.median(tracker.track(out).compactMap(\.frequency)))
        #expect(abs(f0 - 140) / 140 < 0.01, "rate \(rate): F0 \(f0)")
    }

    @Test("Overlap-add of a steady tone keeps its amplitude", arguments: [1.3, 1.7])   // hops that are not whole periods
    func noAmplitudeRipple(rate: Double) {
        let source = Fixtures.sine(frequency: 200, seconds: 1.0)
        let out = stretcher.stretch(source, rate: rate).samples
        // RMS per 5 ms block in the interior stays near the source's 0.707.
        // A peak test misses phase cancellation: some sample in each block is
        // always dominated by one frame.
        let block = 110
        for start in stride(from: 4 * block, to: out.count - 6 * block, by: block) {
            let rms = (out[start..<(start + block)].reduce(0) { $0 + $1 * $1 } / Float(block)).squareRoot()
            #expect(rms > 0.65 && rms < 0.76, "block at \(start): rms \(rms)")
        }
    }

    @Test("Rate 1 is the identity")
    func identity() {
        let source = Fixtures.sine(frequency: 300, seconds: 0.2)
        #expect(stretcher.stretch(source, rate: 1) == source)
    }

    @Test("Anchors on a straight line match the constant rate")
    func straightAnchorsMatchRate() {
        let source = Fixtures.sine(frequency: 170, seconds: 0.5)
        let n = source.samples.count, m = Int((Double(n) / 1.6).rounded())
        #expect(stretcher.stretch(source, anchors: [(0, 0), (n, m)]) == stretcher.stretch(source, rate: 1.6))
    }

    @Test("Each anchored span keeps its own length")
    func anchoredSpansKeepTheirLengths() {
        // A burst of noise between two tones: squeeze the tones 2x, keep the burst.
        let rate = 22050.0, tone = Fixtures.sine(frequency: 150, seconds: 0.3).samples
        var g = SystemRandomNumberGenerator()
        let burst = (0..<2205).map { _ in Float.random(in: -0.5...0.5, using: &g) }
        let source = MonoAudio(samples: tone + burst + tone, sampleRate: rate)
        let t = tone.count, b = burst.count
        let out = stretcher.stretch(source, anchors: [(0, 0), (t, t / 2), (t + b, t / 2 + b), (2 * t + b, t + b)]).samples
        #expect(out.count == t + b)
        // The burst sits where its anchors put it: loud there, tonal (lower peak) either side.
        let peak = { (r: Range<Int>) in out[r].map(abs).max() ?? 0 }
        let mid = (t / 2 + 300)..<(t / 2 + b - 300)
        let rms = (out[mid].reduce(0) { $0 + $1 * $1 } / Float(mid.count)).squareRoot()
        #expect(abs(rms - 0.2887) < 0.05, "burst rms \(rms)")
        #expect(peak(400..<(t / 2 - 400)) < 1.05)
    }
}

extension TimeStretchTests {
    @Test func guideControlsOnlyFrameChoices() {
        let guide = Fixtures.sine(frequency: 180, seconds: 0.3)
        let signal = Fixtures.sine(frequency: 277, seconds: 0.3)
        let baseline = stretcher.stretch(signal, rate: 1.6)
        let result = stretcher.stretch(signal, rate: 1.6, guide: guide)
        #expect(result.samples.count == baseline.samples.count)
        #expect(result.samples != baseline.samples)
        var silence = signal
        silence.samples = signal.samples.map { _ in 0 }
        #expect(stretcher.stretch(silence, rate: 1.6, guide: guide).samples.allSatisfy { $0 == 0 })
        var wrong = guide
        wrong.samples.removeLast()
        #expect(stretcher.stretch(signal, rate: 1.6, guide: wrong) == baseline)
    }
}
