import Foundation
import SynthText

/// Three emitting states per phone, left to right with self-loops: the
/// standard HMM topology for phone alignment.
public let statesPerPhone = 3

/// One segment of the transcript as the aligner sees it.
public struct TranscriptSegment: Sendable, Equatable {
    public var phone: StressedPhone
    /// Index of the word this phone belongs to, or nil for silence.
    public var word: Int?
    /// Optional segments (pauses) may be skipped by the alignment.
    public var optional: Bool

    public init(phone: StressedPhone, word: Int?, optional: Bool) {
        self.phone = phone
        self.word = word
        self.optional = optional
    }

    /// A transcript for a sequence of pronounced words: optional silence at
    /// the start, between every pair of words, and at the end.
    public static func transcript(words: [[StressedPhone]]) -> [TranscriptSegment] {
        let pause = TranscriptSegment(phone: StressedPhone(.sil), word: nil, optional: true)
        var segments = [pause]
        for (index, phones) in words.enumerated() {
            segments += phones.map { TranscriptSegment(phone: $0, word: index, optional: false) }
            segments.append(pause)
        }
        return segments
    }
}

/// Where one phone landed: frame indices, end-exclusive, and the frames where
/// each later HMM state begins.
public struct AlignedPhone: Sendable, Equatable {
    public var phone: StressedPhone
    public var word: Int?
    public var start: Int
    /// Start frames of states 1 and 2.
    public var stateStarts: [Int]
    public var end: Int
}

public struct AlignmentResult: Sendable {
    public var phones: [AlignedPhone]
    /// Acoustic-model state index (`AcousticModel.stateIndex`) for every frame.
    public var frameStates: [Int]
    /// Total log-likelihood of the best path.
    public var score: Float
}

/// An HMM acoustic model: one mixture per phone state.
public struct AcousticModel: Sendable, Codable {
    public var dimension: Int
    /// Indexed by `phone.index * statesPerPhone + state`.
    public var states: [GaussianMixture]

    public static func stateIndex(_ phone: Phone, _ state: Int) -> Int { phone.index * statesPerPhone + state }
}

/// Viterbi forced alignment of a feature sequence to a transcript.
public enum ForcedAligner {
    /// Aligns `frames` feature vectors (frame-major) to `transcript`.
    /// Returns nil when no path exists (audio too short for the phones).
    public static func align(
        features: UnsafeBufferPointer<Float>, frames: Int,
        transcript: [TranscriptSegment], model: AcousticModel
    ) -> AlignmentResult? {
        let dimension = model.dimension
        let stateCount = transcript.count * statesPerPhone
        guard frames > 0, stateCount > 0 else { return nil }

        // Distinct HMM states used here, so each frame's likelihoods are computed once.
        var stateModel = [Int](repeating: 0, count: stateCount)
        var localIndex: [Int: Int] = [:]
        var distinct: [Int] = []
        for (segmentIndex, segment) in transcript.enumerated() {
            for s in 0..<statesPerPhone {
                let global = AcousticModel.stateIndex(segment.phone.phone, s)
                if localIndex[global] == nil { localIndex[global] = distinct.count; distinct.append(global) }
                stateModel[segmentIndex * statesPerPhone + s] = localIndex[global]!
            }
        }
        var emissions = [Float](repeating: 0, count: frames * distinct.count)
        for t in 0..<frames {
            let x = features.baseAddress! + t * dimension
            for (k, global) in distinct.enumerated() {
                emissions[t * distinct.count + k] = model.states[global].logLikelihood(x)
            }
        }

        // Entry: a segment's first state can be entered from the previous
        // segment's last state, or skip back over one optional segment.
        func entryPredecessors(_ segment: Int) -> [Int] {
            var result: [Int] = []
            if segment >= 1 { result.append(segment * statesPerPhone - 1) }
            if segment >= 2 && transcript[segment - 1].optional { result.append((segment - 1) * statesPerPhone - 1) }
            return result
        }
        let entryLists = (0..<transcript.count).map(entryPredecessors)
        let canStart: (Int) -> Bool = { s in
            s == 0 || (transcript[0].optional && transcript.count > 1 && s == statesPerPhone)
        }
        let lastSegment = transcript.count - 1
        var finalStates = [stateCount - 1]
        if transcript[lastSegment].optional && lastSegment >= 1 { finalStates.append(lastSegment * statesPerPhone - 1) }

        var previous = [Float](repeating: -.infinity, count: stateCount)
        var current = previous
        var back = [Int32](repeating: -1, count: frames * stateCount)
        for s in 0..<stateCount where canStart(s) {
            previous[s] = emissions[stateModel[s]]
        }
        for t in 1..<max(frames, 1) {
            let rowEmission = t * distinct.count
            let rowBack = t * stateCount
            for s in 0..<stateCount {
                var best = previous[s], from = s   // self-loop
                if s % statesPerPhone != 0 {
                    if previous[s - 1] > best { best = previous[s - 1]; from = s - 1 }
                } else {
                    for p in entryLists[s / statesPerPhone] where previous[p] > best { best = previous[p]; from = p }
                }
                current[s] = best == -.infinity ? -.infinity : best + emissions[rowEmission + stateModel[s]]
                back[rowBack + s] = Int32(from)
            }
            swap(&previous, &current)
        }

        guard let end = finalStates.max(by: { previous[$0] < previous[$1] }), previous[end] > -.infinity else { return nil }
        var path = [Int](repeating: 0, count: frames)
        var s = end
        for t in stride(from: frames - 1, through: 0, by: -1) {
            path[t] = s
            if t > 0 { s = Int(back[t * stateCount + s]) }
        }

        var frameStates = [Int](repeating: 0, count: frames)
        for t in 0..<frames {
            frameStates[t] = AcousticModel.stateIndex(transcript[path[t] / statesPerPhone].phone.phone, path[t] % statesPerPhone)
        }
        var aligned: [AlignedPhone] = []
        var t = 0
        while t < frames {
            let segmentIndex = path[t] / statesPerPhone
            let start = t
            var stateStarts = [Int](repeating: start, count: statesPerPhone - 1)
            while t < frames && path[t] / statesPerPhone == segmentIndex {
                let state = path[t] % statesPerPhone
                if state > 0 && (t == start || path[t - 1] % statesPerPhone != state) { stateStarts[state - 1] = t }
                t += 1
            }
            let segment = transcript[segmentIndex]
            aligned.append(AlignedPhone(phone: segment.phone, word: segment.word, start: start, stateStarts: stateStarts, end: t))
        }
        return AlignmentResult(phones: aligned, frameStates: frameStates, score: previous[end])
    }
}
