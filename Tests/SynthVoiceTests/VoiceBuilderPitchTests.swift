import Foundation
import Testing
@testable import SynthDSP
@testable import SynthText
@testable import SynthVoice

@Suite("Voice builder pitch")
struct VoiceBuilderPitchTests {
    /// One second of a 147 Hz pulse train through a single resonance: steady
    /// voicing that both trackers follow.
    static let audio: MonoAudio = {
        let rate = 22_050.0, period = 150
        var signal = [Double](repeating: 0, count: Int(rate))
        for i in stride(from: 0, to: signal.count, by: period) { signal[i] = 1 }
        let r = exp(-.pi * 100 / rate), a1 = 2 * r * cos(2 * .pi * 600 / rate), a2 = -r * r
        var y1 = 0.0, y2 = 0.0
        for i in signal.indices {
            let y = signal[i] + a1 * y1 + a2 * y2
            y2 = y1; y1 = y; signal[i] = y
        }
        let peak = signal.map(abs).max() ?? 1
        return MonoAudio(samples: signal.map { Float(0.5 * $0 / peak) }, sampleRate: rate)
    }()

    static func edgeF0(_ tracking: VoiceBuilder.PitchTracking) throws -> Float {
        let extractor = try #require(MFCCExtractor(configuration: .init(sampleRate: 22_050)))
        var builder = VoiceBuilder(extractor: extractor)
        builder.pitch = tracking
        let aa = try #require(StressedPhone(arpabet: "AA1")), m = try #require(StressedPhone(arpabet: "M"))
        let utterance = AlignedUtterance(id: "u", segments: [
            AlignedSegment(phone: aa, word: 0, start: 0, state1: 40, state2: 60, end: 100),
            AlignedSegment(phone: m, word: 0, start: 100, state1: 140, state2: 160, end: 199),
        ])
        let units = builder.units(for: utterance, audio: audio, utteranceIndex: 0, poolOffset: 0)
        return try #require(units.first?.startJoin.f0)
    }

    @Test func reaperMeasuresEdges() throws {
        // REAPER reports F0 as sample rate over an integer lag: 22050 / 150.
        #expect(try Self.edgeF0(.reaper(EpochTracker())) == 147)
    }

    @Test func buildsWithYINByDefault() throws {
        let extractor = try #require(MFCCExtractor(configuration: .init(sampleRate: 22_050)))
        guard case .yin = VoiceBuilder(extractor: extractor).pitch else {
            Issue.record("default pitch tracking is not YIN"); return
        }
        // YIN interpolates its lag, so it lands near 147 Hz but not exactly on it.
        let yin = try Self.edgeF0(.yin(YINPitchTracker()))
        #expect(abs(yin - 147) < 1.5)
        #expect(yin != 147)
    }
}
