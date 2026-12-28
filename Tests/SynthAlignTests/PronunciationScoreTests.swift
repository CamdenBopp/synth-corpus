import Testing
@testable import SynthAlign
@testable import SynthText

@Suite("Pronunciation score")
struct PronunciationScoreTests {
    /// A one-dimensional model where AA's states sit at 0 and IY's at 10.
    static func model() -> AcousticModel {
        let far = GaussianMixture(mean: [100], variance: [1])
        var states = [GaussianMixture](repeating: far, count: Phone.allCases.count * statesPerPhone)
        for s in 0..<statesPerPhone {
            states[AcousticModel.stateIndex(.AA, s)] = GaussianMixture(mean: [0], variance: [1])
            states[AcousticModel.stateIndex(.IY, s)] = GaussianMixture(mean: [10], variance: [1])
        }
        return AcousticModel(dimension: 1, states: states)
    }

    @Test func theRightPhoneScoresZeroAndTheWrongOneBelow() throws {
        let model = Self.model()
        let audio: [Float] = [0, 0, 0, 0, 0, 0]   // sounds like AA throughout
        for (phone, expectZero) in [(Phone.AA, true), (.IY, false)] {
            let transcript = [TranscriptSegment(phone: StressedPhone(phone), word: 0, optional: false)]
            let alignment = try #require(audio.withUnsafeBufferPointer {
                ForcedAligner.align(features: $0, frames: audio.count, transcript: transcript, model: model)
            })
            let scores = audio.withUnsafeBufferPointer {
                PronunciationScore.phoneScores(features: $0, alignment: alignment, model: model)
            }
            #expect(scores.count == 1)
            if expectZero { #expect(scores[0] == 0) } else { #expect(scores[0] < -40) }
        }
    }
}
