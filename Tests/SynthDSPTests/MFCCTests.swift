import Foundation
import Testing
@testable import SynthDSP

@Suite("MFCC")
struct MFCCTests {
    let extractor = MFCCExtractor(configuration: .init(sampleRate: Fixtures.sampleRate))!

    @Test("vDSP power spectrum matches a direct DFT")
    func spectrumOracle() {
        var rng = SplitMix64(seed: 7)
        let frame = (0..<extractor.configuration.windowLength).map { _ in Float.random(in: -1...1, using: &rng) }
        let fast = extractor.powerSpectrum(frame)
        let n = extractor.fftLength
        for k in [0, 1, 17, 200, n / 2 - 1, n / 2] {
            var re = 0.0, im = 0.0
            for (t, x) in frame.enumerated() {
                let angle = -2 * Double.pi * Double(k * t) / Double(n)
                re += Double(x) * cos(angle); im += Double(x) * sin(angle)
            }
            let direct = re * re + im * im
            #expect(abs(Double(fast[k]) - direct) <= 1e-3 * max(1, direct), "bin \(k): \(fast[k]) vs \(direct)")
        }
    }

    @Test("Frame count and layout")
    func shape() {
        let audio = Fixtures.sine(frequency: 300, seconds: 1)
        let features = extractor.features(audio)
        let frames = extractor.frameCount(sampleCount: audio.samples.count)
        #expect(extractor.configuration.hop == 221)   // 220.5 rounds away from zero
        #expect(frames == 100)   // frames start at 0, 221, ..., 21879 < 22050
        #expect(features.count == frames * 39)
    }

    // A pulse train whose period equals the hop puts an identical waveform in
    // every frame, so the static cepstra repeat and the deltas must vanish.
    // (A pure sine is a bad fixture here: most mel bands hold only leakage,
    // and the log of leakage swings with the sine's phase.)
    @Test("A frame-periodic signal has near-zero deltas away from the edges")
    func steadyDeltas() {
        let hop = Double(extractor.configuration.hop)
        let audio = Fixtures.resonantPulseTrain(frequency: Fixtures.sampleRate / hop, formant: 700, bandwidth: 100, seconds: 0.5)
        let features = extractor.features(audio)
        let frames = features.count / 39
        for f in 5..<(frames - 5) {
            for k in 13..<39 { #expect(abs(features[f * 39 + k]) < 0.01, "frame \(f) coefficient \(k): \(features[f * 39 + k])") }
        }
    }

    @Test("Deltas of a linear ramp equal its slope in the interior")
    func rampDeltas() {
        let frames = 20
        let ramp = (0..<frames).map { Float(3 * $0) }   // slope 3 per frame, one coefficient
        let deltas = MFCCExtractor.deltas(ramp, frames: frames, width: 1, window: 2)
        for f in 2..<(frames - 2) { #expect(abs(deltas[f] - 3) < 1e-5, "frame \(f): \(deltas[f])") }
    }

    @Test("Different vowel-like spectra give distinct cepstra")
    func discriminates() {
        let low = extractor.features(Fixtures.resonantPulseTrain(frequency: 120, formant: 400, bandwidth: 80, seconds: 0.3))
        let high = extractor.features(Fixtures.resonantPulseTrain(frequency: 120, formant: 2000, bandwidth: 80, seconds: 0.3))
        let mid = 10 * 39
        let distance = (1..<13).reduce(Float(0)) { $0 + pow(low[mid + $1] - high[mid + $1], 2) }.squareRoot()
        #expect(distance > 2, "cepstral distance \(distance)")
    }

    @Test("One frame's cepstrum equals the matching frame of features")
    func singleFrame() throws {
        let audio = Fixtures.resonantPulseTrain(frequency: 140, formant: 900, bandwidth: 120, seconds: 0.2)
        let extractor = try #require(MFCCExtractor(configuration: .init(sampleRate: audio.sampleRate)))
        let all = extractor.features(audio), c = extractor.configuration
        for f in [0, 7, 15] {
            let one = extractor.staticCepstrum(audio.samples, centredOn: f * c.hop)
            let expected = all[(f * c.featureCount)..<(f * c.featureCount + c.cepstra)]
            #expect(zip(one, expected).allSatisfy { abs($0 - $1) < 1e-3 }, "frame \(f)")
        }
    }
}
