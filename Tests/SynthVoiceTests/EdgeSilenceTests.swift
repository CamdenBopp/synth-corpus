import Testing
@testable import SynthVoice

/// The opening and closing pause units can carry a neighbouring word from
/// their source sentence ("Dismiss" heard as "Dismissing").
@Suite("Edge silence")
struct EdgeSilenceTests {
    @Test func onlyTheEdgePausesAreSilenced() {
        let rate = 1_000.0
        var samples = [Float](repeating: 0.5, count: 1_000)
        let edges = [0, 100, 500, 900, 1_000]   // pause | phone | phone | pause
        Synthesizer.silenceOutsideSpeech(&samples, edges: edges, graceSeconds: 0.02, fadeSeconds: 0.01, sampleRate: rate)
        #expect(samples[0..<80].allSatisfy { $0 == 0 })
        #expect(samples[920...].allSatisfy { $0 == 0 })
        #expect(samples[90..<910].allSatisfy { $0 == 0.5 })
        #expect(samples[80] < samples[85] && samples[85] < 0.5)
    }

    @Test func tooFewPhonesLeavesAudioAlone() {
        var samples = [Float](repeating: 0.5, count: 100)
        Synthesizer.silenceOutsideSpeech(&samples, edges: [0, 50, 100], graceSeconds: 0.02, fadeSeconds: 0.01, sampleRate: 1_000)
        #expect(samples.allSatisfy { $0 == 0.5 })
    }
}
