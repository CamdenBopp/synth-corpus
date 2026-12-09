import Testing
@testable import SynthVoice

@Suite("Trailing silence")
struct TrailingSilenceTests {
    @Test func padsWithSilenceAndFades() {
        var samples = [Float](repeating: 0.5, count: 100)
        var edges = [0, 40, 100]
        Synthesizer.padSilence(&samples, edges: &edges, seconds: 0.03, fadeSeconds: 0.01, sampleRate: 1000)
        #expect(samples.count == 130)
        #expect(edges == [0, 40, 130])
        #expect(samples[129] == 0 && samples[100] == 0)
        #expect(samples[99] == 0)                 // fade reaches zero at the cut
        #expect(samples[90] == 0.5 * 9 / 10)      // and starts at the fade's first sample
        #expect(samples[89] == 0.5)               // untouched before the fade
    }

    @Test func shortAudioFadesWhatItHas() {
        var samples: [Float] = [1, 1]
        var edges = [0, 2]
        Synthesizer.padSilence(&samples, edges: &edges, seconds: 0.002, fadeSeconds: 0.01, sampleRate: 1000)
        #expect(samples == [0.5, 0, 0, 0] && edges == [0, 4])
    }
}
