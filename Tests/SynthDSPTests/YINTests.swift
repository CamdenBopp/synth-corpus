import Foundation
import Testing
@testable import SynthDSP

@Suite("YIN pitch tracker")
struct YINTests {
    let tracker = YINPitchTracker()

    @Test("Pure tones are tracked to within 0.2 percent", arguments: [80.0, 120.0, 220.0, 440.0])
    func pureTone(frequency: Double) throws {
        let frames = tracker.track(Fixtures.sine(frequency: frequency, seconds: 0.5))
        let voiced = frames.compactMap(\.frequency)
        #expect(voiced.count == frames.count, "every frame of a steady tone is voiced")
        let estimate = try #require(Fixtures.median(voiced))
        #expect(abs(estimate - frequency) / frequency < 0.002, "got \(estimate) Hz for \(frequency) Hz")
    }

    // A 110 Hz source with a formant at 660 Hz has its 6th harmonic loudest.
    // A naive autocorrelation peak picker reports a harmonic; YIN's first-dip
    // rule must still return the fundamental.
    @Test("Formant-shaped pulse trains report the fundamental, not a harmonic")
    func noOctaveErrors() throws {
        let audio = Fixtures.resonantPulseTrain(frequency: 110, formant: 660, bandwidth: 80, seconds: 0.5)
        let frames = tracker.track(audio)
        let voiced = frames.compactMap(\.frequency)
        #expect(Double(voiced.count) >= 0.95 * Double(frames.count))
        for f in voiced {
            #expect(abs(f - 110) / 110 < 0.01, "frame reported \(f) Hz")
        }
    }

    @Test("White noise is reported unvoiced")
    func noiseIsUnvoiced() {
        let frames = tracker.track(Fixtures.whiteNoise(seconds: 0.5, seed: 42))
        let voicedFraction = Double(frames.filter { $0.frequency != nil }.count) / Double(frames.count)
        #expect(voicedFraction < 0.05, "voiced fraction \(voicedFraction)")
    }

    @Test("Silence is unvoiced, never a made-up pitch")
    func silenceIsUnvoiced() {
        let silence = MonoAudio(samples: .init(repeating: 0, count: 11_025), sampleRate: Fixtures.sampleRate)
        #expect(tracker.track(silence).allSatisfy { $0.frequency == nil })
    }

    @Test("Frames advance by the configured hop")
    func frameTiming() throws {
        let frames = tracker.track(Fixtures.sine(frequency: 200, seconds: 0.3))
        let first = try #require(frames.first), second = frames[1]
        #expect(abs((second.time - first.time) - 0.005) < 1.0 / Fixtures.sampleRate)
    }

    @Test("Identical input gives bit-identical output")
    func deterministic() {
        let audio = Fixtures.resonantPulseTrain(frequency: 140, formant: 500, bandwidth: 90, seconds: 0.3)
        #expect(tracker.track(audio) == tracker.track(audio))
    }

    @Test("Audio shorter than one analysis span yields no frames")
    func tooShort() {
        #expect(tracker.track(MonoAudio(samples: [0, 0, 0], sampleRate: Fixtures.sampleRate)).isEmpty)
    }
}

@Suite("Audio file IO")
struct AudioFileTests {
    @Test("Float WAV round trip is lossless")
    func roundTrip() throws {
        let original = Fixtures.resonantPulseTrain(frequency: 120, formant: 700, bandwidth: 100, seconds: 0.2)
        let url = FileManager.default.temporaryDirectory.appending(path: "synth-roundtrip-\(UUID()).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        try original.write(to: url)
        let loaded = try MonoAudio(contentsOf: url)
        #expect(loaded == original)
    }
}
