import Foundation
import SynthText

/// One utterance prepared for training: normalized features and transcript.
public struct TrainingUtterance: Sendable {
    public var id: String
    public var features: [Float]
    public var frames: Int
    public var transcript: [TranscriptSegment]

    public init(id: String, features: [Float], frames: Int, transcript: [TranscriptSegment]) {
        self.id = id
        self.features = features
        self.frames = frames
        self.transcript = transcript
    }
}

/// Per-utterance cepstral mean and variance normalization, in place.
public func normalizeMeanVariance(_ features: inout [Float], frames: Int, dimension: Int) {
    guard frames > 1 else { return }
    for d in 0..<dimension {
        var mean: Double = 0, square: Double = 0
        for t in 0..<frames { let v = Double(features[t * dimension + d]); mean += v; square += v * v }
        mean /= Double(frames)
        let sd = max((square / Double(frames) - mean * mean).squareRoot(), 1e-6)
        for t in 0..<frames { features[t * dimension + d] = Float((Double(features[t * dimension + d]) - mean) / sd) }
    }
}

/// Trains a phone HMM acoustic model from transcribed audio with no prior
/// alignment: uniform segmentation, then Viterbi re-estimation with mixture
/// splitting (1, 2, 4, 8 components per state). Classical HTK-style training;
/// no neural network.
public struct AlignerTrainer: Sendable {
    public struct Configuration: Sendable {
        /// (components, iterations) stages; each stage after the first doubles
        /// the components by splitting.
        public var schedule: [(components: Int, iterations: Int)] = [(1, 4), (2, 3), (4, 3), (8, 3)]
        /// Variance floor as a fraction of the global variance (HTK uses 0.01).
        public var varianceFloorFraction: Float = 0.01
        /// Minimum frames' worth of occupancy to re-estimate a component.
        public var minimumOccupancy: Double = 20
        /// Fixed work split, so accumulation order and results do not depend on
        /// thread scheduling.
        public var chunks = 64
        /// Normalized c0 below this at an utterance edge counts as silence for
        /// the initial segmentation.
        public var edgeSilenceThreshold: Float = -0.8

        public init() {}
    }

    public var configuration: Configuration
    public var log: @Sendable (String) -> Void

    public init(configuration: Configuration = .init(), log: @escaping @Sendable (String) -> Void = { _ in }) {
        self.configuration = configuration
        self.log = log
    }

    public func train(_ utterances: [TrainingUtterance], dimension: Int) -> AcousticModel {
        // Global statistics give the starting point and the variance floor.
        var mean = [Double](repeating: 0, count: dimension), square = mean
        var total = 0
        for u in utterances {
            for t in 0..<u.frames {
                for d in 0..<dimension { let v = Double(u.features[t * dimension + d]); mean[d] += v; square[d] += v * v }
            }
            total += u.frames
        }
        let globalMean = mean.map { Float($0 / Double(max(total, 1))) }
        let globalVariance = (0..<dimension).map { Float(square[$0] / Double(max(total, 1))) - globalMean[$0] * globalMean[$0] }
        let floor = globalVariance.map { max($0 * configuration.varianceFloorFraction, 1e-6) }
        let stateCount = Phone.allCases.count * statesPerPhone
        var model = AcousticModel(dimension: dimension, states: Array(repeating: GaussianMixture(mean: globalMean, variance: globalVariance), count: stateCount))

        // Stage zero: uniform segmentation.
        model = reestimate(model, utterances, floor: floor) { utterance, _ in uniformStates(utterance) }

        var components = 1
        for (stageIndex, stage) in configuration.schedule.enumerated() {
            while components < stage.components {
                model.states = model.states.map { $0.split() }
                components *= 2
            }
            for iteration in 0..<stage.iterations {
                let result = reestimateWithScore(model, utterances, floor: floor)
                model = result.model
                log(String(format: "stage %d (%d mix) iteration %d: mean log-likelihood %.3f per frame, %d of %d utterances aligned",
                           stageIndex, components, iteration + 1, result.averageScore, result.aligned, utterances.count))
            }
        }
        return model
    }

    /// Frame-to-state labels from uniform segmentation, with edge silence
    /// detected from normalized c0.
    func uniformStates(_ u: TrainingUtterance) -> [Int]? {
        let d = u.features.count / max(u.frames, 1)
        var lead = 0, trail = u.frames
        while lead < u.frames && u.features[lead * d] < configuration.edgeSilenceThreshold { lead += 1 }
        while trail > lead && u.features[(trail - 1) * d] < configuration.edgeSilenceThreshold { trail -= 1 }
        let phones = u.transcript.filter { !$0.optional }.map(\.phone.phone)
        let stateCount = phones.count * statesPerPhone
        let middle = trail - lead
        guard stateCount > 0, middle >= stateCount else { return nil }
        var states = [Int](repeating: AcousticModel.stateIndex(.sil, 1), count: u.frames)
        for t in lead..<trail {
            let k = (t - lead) * stateCount / middle
            states[t] = AcousticModel.stateIndex(phones[k / statesPerPhone], k % statesPerPhone)
        }
        return states
    }

    struct Pass { var model: AcousticModel; var averageScore: Double; var aligned: Int }

    func reestimateWithScore(_ model: AcousticModel, _ utterances: [TrainingUtterance], floor: [Float]) -> Pass {
        let scores = ScoreBox(count: utterances.count)
        let updated = reestimate(model, utterances, floor: floor) { utterance, index in
            let result = utterance.features.withUnsafeBufferPointer {
                ForcedAligner.align(features: $0, frames: utterance.frames, transcript: utterance.transcript, model: model)
            }
            scores.set(index, result.map { (Double($0.score), utterance.frames) })
            return result?.frameStates
        }
        var sum = 0.0, frames = 0, aligned = 0
        for entry in scores.values { if let entry { sum += entry.0; frames += entry.1; aligned += 1 } }
        return Pass(model: updated, averageScore: frames > 0 ? sum / Double(frames) : -.infinity, aligned: aligned)
    }

    /// One re-estimation pass. `label` gives each frame's state, or nil to skip
    /// the utterance.
    func reestimate(
        _ model: AcousticModel, _ utterances: [TrainingUtterance], floor: [Float],
        label: @Sendable (TrainingUtterance, Int) -> [Int]?
    ) -> AcousticModel {
        let chunkCount = min(configuration.chunks, max(utterances.count, 1))
        let partials = ChunkResults(count: chunkCount)
        let dimension = model.dimension
        DispatchQueue.concurrentPerform(iterations: chunkCount) { chunk in
            var stats = model.states.map { MixtureStatistics(components: $0.components, dimension: dimension) }
            let maxComponents = model.states.map(\.components).max() ?? 1
            let scratch = UnsafeMutablePointer<Float>.allocate(capacity: maxComponents)
            defer { scratch.deallocate() }
            var index = chunk
            while index < utterances.count {
                let utterance = utterances[index]
                if let states = label(utterance, index) {
                    utterance.features.withUnsafeBufferPointer { features in
                        for t in 0..<utterance.frames {
                            stats[states[t]].add(features.baseAddress! + t * dimension, mixture: model.states[states[t]], scratch: scratch)
                        }
                    }
                }
                index += chunkCount
            }
            partials.set(chunk, stats)
        }
        var merged = model.states.map { MixtureStatistics(components: $0.components, dimension: dimension) }
        for chunk in 0..<chunkCount {
            guard let stats = partials.values[chunk] else { continue }
            for s in merged.indices { merged[s].merge(stats[s]) }
        }
        var result = model
        for s in result.states.indices {
            result.states[s] = merged[s].reestimate(previous: model.states[s], varianceFloor: floor, minimumOccupancy: configuration.minimumOccupancy)
        }
        return result
    }
}

/// Write-once slots filled from concurrent workers, one slot per index.
final class ChunkResults: @unchecked Sendable {
    private(set) var values: [[MixtureStatistics]?]
    private let lock = NSLock()
    init(count: Int) { values = Array(repeating: nil, count: count) }
    func set(_ index: Int, _ value: [MixtureStatistics]) { lock.lock(); values[index] = value; lock.unlock() }
}

final class ScoreBox: @unchecked Sendable {
    private(set) var values: [(Double, Int)?]
    private let lock = NSLock()
    init(count: Int) { values = Array(repeating: nil, count: count) }
    func set(_ index: Int, _ value: (Double, Int)?) { lock.lock(); values[index] = value; lock.unlock() }
}
