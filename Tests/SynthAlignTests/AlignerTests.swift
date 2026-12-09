import Foundation
import Testing
@testable import SynthAlign
@testable import SynthText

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

/// Synthetic speech: each phone emits Gaussian frames around its own mean, so
/// the true boundaries are known exactly.
enum SyntheticCorpus {
    static let dimension = 4
    static let phoneMeans: [Phone: [Float]] = [
        .sil: [0, 0, 0, 0], .AA: [3, 0, 0, 0], .S: [0, 3, 0, 0], .M: [0, 0, 3, 0], .T: [0, 0, 0, 3],
    ]

    static func gaussian(_ rng: inout SplitMix64) -> Float {
        let u1 = Double.random(in: Double.ulpOfOne..<1, using: &rng), u2 = Double.random(in: 0..<1, using: &rng)
        return Float((-2 * log(u1)).squareRoot() * cos(2 * .pi * u2))
    }

    /// Returns the utterance and the true start frame of every word phone.
    static func utterance(words: [[Phone]], seed: UInt64) -> (TrainingUtterance, [Int]) {
        var rng = SplitMix64(seed: seed)
        var features: [Float] = []
        var starts: [Int] = []
        var frames = 0
        func emit(_ phone: Phone, _ count: Int) {
            for _ in 0..<count {
                let mean = phoneMeans[phone]!
                features += mean.map { $0 + 0.5 * gaussian(&rng) }
            }
            frames += count
        }
        emit(.sil, Int.random(in: 5...12, using: &rng))
        for (i, word) in words.enumerated() {
            for phone in word { starts.append(frames); emit(phone, Int.random(in: 4...12, using: &rng)) }
            if i < words.count - 1 && Bool.random(using: &rng) { emit(.sil, Int.random(in: 4...10, using: &rng)) }
        }
        emit(.sil, Int.random(in: 5...12, using: &rng))
        let transcript = TranscriptSegment.transcript(words: words.map { $0.map { StressedPhone($0, stress: $0 == .AA ? 1 : nil) } })
        return (TrainingUtterance(id: "u\(seed)", features: features, frames: frames, transcript: transcript), starts)
    }
}

@Suite("HMM aligner")
struct AlignerTests {
    static let vocabulary: [[Phone]] = [[.M, .AA], [.S, .AA, .T], [.T, .AA, .M], [.AA, .S], [.M, .AA, .S, .T]]

    static func corpus(_ count: Int, seedBase: UInt64) -> [(TrainingUtterance, [Int])] {
        (0..<count).map { i in
            var rng = SplitMix64(seed: seedBase + UInt64(i))
            let words = (0..<Int.random(in: 2...4, using: &rng)).map { _ in vocabulary[Int.random(in: 0..<vocabulary.count, using: &rng)] }
            return SyntheticCorpus.utterance(words: words, seed: seedBase * 1000 + UInt64(i))
        }
    }

    @Test("Trained from a flat start, it recovers known boundaries within a frame")
    func recoversBoundaries() throws {
        var configuration = AlignerTrainer.Configuration()
        configuration.schedule = [(1, 4), (2, 2)]
        configuration.minimumOccupancy = 5
        let training = Self.corpus(60, seedBase: 1)
        let model = AlignerTrainer(configuration: configuration).train(training.map(\.0), dimension: SyntheticCorpus.dimension)

        var errors: [Int] = []
        for (utterance, truth) in Self.corpus(20, seedBase: 9) {
            let result = try #require(utterance.features.withUnsafeBufferPointer {
                ForcedAligner.align(features: $0, frames: utterance.frames, transcript: utterance.transcript, model: model)
            })
            let starts = result.phones.filter { $0.word != nil }.map(\.start)
            try #require(starts.count == truth.count)
            errors += zip(starts, truth).map { abs($0 - $1) }
        }
        let withinOne = Double(errors.filter { $0 <= 1 }.count) / Double(errors.count)
        #expect(withinOne > 0.95, "\(withinOne * 100)% of boundaries within one frame")
    }

    @Test("Optional pauses are used only where silence is")
    func optionalPauses() throws {
        var configuration = AlignerTrainer.Configuration()
        configuration.schedule = [(1, 4)]
        configuration.minimumOccupancy = 5
        let model = AlignerTrainer(configuration: configuration).train(Self.corpus(60, seedBase: 1).map(\.0), dimension: SyntheticCorpus.dimension)
        // No pause between the words: no inner silence may be aligned.
        var rng = SplitMix64(seed: 5)
        var features: [Float] = []
        for (phone, count) in [(Phone.sil, 8), (.M, 8), (.AA, 8), (.S, 8), (.AA, 8), (.T, 8), (.sil, 8)] {
            for _ in 0..<count { features += SyntheticCorpus.phoneMeans[phone]!.map { $0 + 0.5 * SyntheticCorpus.gaussian(&rng) } }
        }
        let transcript = TranscriptSegment.transcript(words: [[.M, .AA], [.S, .AA, .T]].map { $0.map { StressedPhone($0, stress: $0 == .AA ? 1 : nil) } })
        let result = try #require(features.withUnsafeBufferPointer { ForcedAligner.align(features: $0, frames: 56, transcript: transcript, model: model) })
        #expect(result.phones.map(\.phone.phone) == [.sil, .M, .AA, .S, .AA, .T, .sil])
    }

    @Test("Too few frames for the transcript returns nil, not a forced path")
    func impossible() {
        let model = AcousticModel(dimension: 1, states: Array(repeating: GaussianMixture(mean: [0], variance: [1]), count: Phone.allCases.count * 3))
        let transcript = TranscriptSegment.transcript(words: [[StressedPhone(.M), StressedPhone(.S)]])
        let result = [Float](repeating: 0, count: 4).withUnsafeBufferPointer { ForcedAligner.align(features: $0, frames: 4, transcript: transcript, model: model) }
        #expect(result == nil)
    }
}
