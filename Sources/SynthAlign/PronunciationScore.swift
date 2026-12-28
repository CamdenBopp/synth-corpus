import Foundation

/// Goodness of pronunciation (Witt and Young, Speech Communication 2000),
/// frame-level form: for each aligned phone, the mean over its frames of the
/// log-likelihood of the state the alignment put there minus the best
/// log-likelihood of any state of any phone. Never above 0; 0 means no other
/// phone explains those frames better. Deterministic: the same features and
/// model always give the same scores.
public enum PronunciationScore {
    /// One score per phone of `alignment`, in order.
    public static func phoneScores(features: UnsafeBufferPointer<Float>, alignment: AlignmentResult,
                                   model: AcousticModel) -> [Float] {
        guard let base = features.baseAddress else { return [] }
        let frames = alignment.frameStates.count
        var margin = [Float](repeating: 0, count: frames)
        for t in 0..<frames {
            let x = base + t * model.dimension
            var best = -Float.infinity
            for state in model.states { best = max(best, state.logLikelihood(x)) }
            margin[t] = model.states[alignment.frameStates[t]].logLikelihood(x) - best
        }
        return alignment.phones.map { p in
            guard p.end > p.start else { return 0 }
            return margin[p.start..<p.end].reduce(0, +) / Float(p.end - p.start)
        }
    }
}
