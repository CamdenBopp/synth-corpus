import Foundation

/// Time-domain pitch-synchronous overlap-add (TD-PSOLA; Moulines and
/// Charpentier, Speech Communication 1990): changes pitch and timing of
/// recorded speech by re-spacing its glottal periods.
///
/// Analysis marks sit on glottal closures in voiced speech and on a fixed
/// grid in unvoiced speech. Each mark's grain spans from the previous mark
/// to the next, under a window that rises as a raised-cosine over the left
/// gap and falls over the right gap. Neighbouring halves then sum to exactly
/// one, so placing every grain back at its own mark returns the input
/// unchanged. Synthesis lays grains at new marks: closer together to raise
/// pitch, repeated or skipped to follow a time warp.
public struct PSOLA: Sendable {
    /// Unvoiced stretches get analysis marks this far apart.
    public var unvoicedSpacingSeconds = 0.005
    /// Gaps between epochs wider than this are unvoiced (a period longer than
    /// 20 ms is below 50 Hz).
    public var maximumPeriodSeconds = 0.020
    /// Pitch factors are clamped to this range (an octave either way).
    public static let factorRange: ClosedRange<Double> = 0.5...2
    /// In voiced stretches, each output period blends the two recorded
    /// periods either side of its source time instead of copying the
    /// nearest, so raising pitch never repeats one period verbatim. A
    /// repeated period stamps its high band's noise periodically, which
    /// Acero (ICSLP 1998) identifies as the "metallic" PSOLA vowel.
    public var interpolateGrains = false

    public init() {}

    public struct Mark: Sendable, Equatable {
        public var sample: Int
        public var voiced: Bool
        public init(sample: Int, voiced: Bool) { self.sample = sample; self.voiced = voiced }
    }

    /// Analysis marks for a signal of `count` samples: the epochs (voiced
    /// where neighbouring epochs are a plausible period apart), plus grid
    /// marks across unvoiced gaps and at both ends.
    public func marks(epochs: [Int], count: Int, sampleRate: Double) -> [Mark] {
        guard count > 1 else { return count == 1 ? [Mark(sample: 0, voiced: false)] : [] }
        let maxPeriod = max(1, Int(maximumPeriodSeconds * sampleRate))
        let spacing = max(1, Int(unvoicedSpacingSeconds * sampleRate))
        let inside = epochs.filter { $0 > 0 && $0 < count - 1 }.sorted()
        var marks: [Mark] = []
        func grid(from a: Int, to b: Int) {
            // Evenly spaced marks strictly between a and b, about `spacing` apart.
            let gaps = max(1, Int((Double(b - a) / Double(spacing)).rounded()))
            for g in 1..<gaps { marks.append(Mark(sample: a + (b - a) * g / gaps, voiced: false)) }
        }
        marks.append(Mark(sample: 0, voiced: false))
        var previous = 0
        for (i, e) in inside.enumerated() {
            guard e > previous else { continue }
            if e - previous > maxPeriod { grid(from: previous, to: e) }
            let nearLeft = i > 0 && e - inside[i - 1] <= maxPeriod
            let nearRight = i + 1 < inside.count && inside[i + 1] - e <= maxPeriod
            marks.append(Mark(sample: e, voiced: nearLeft || nearRight))
            previous = e
        }
        if count - 1 - previous > maxPeriod { grid(from: previous, to: count - 1) }
        marks.append(Mark(sample: count - 1, voiced: false))
        return marks
    }

    /// A monotone piecewise-linear map from input to output sample time,
    /// through `anchors` (input, output) pairs sorted by both coordinates.
    public struct Warp: Sendable, Equatable {
        public var anchors: [(input: Double, output: Double)]
        public init(anchors: [(input: Double, output: Double)]) { self.anchors = anchors }
        public static func identity(_ count: Int) -> Warp { Warp(anchors: [(0, 0), (Double(count), Double(count))]) }
        public var outputLength: Double { anchors.last?.output ?? 0 }

        /// Input time for output time `t`.
        public func input(at t: Double) -> Double {
            guard let first = anchors.first, let last = anchors.last else { return t }
            if t <= first.output { return first.input }
            if t >= last.output { return last.input }
            var lo = 0, hi = anchors.count - 1
            while hi - lo > 1 { let mid = (lo + hi) / 2; if anchors[mid].output <= t { lo = mid } else { hi = mid } }
            let a = anchors[lo], b = anchors[hi]
            let span = b.output - a.output
            return span > 0 ? a.input + (t - a.output) / span * (b.input - a.input) : a.input
        }

        public static func == (a: Warp, b: Warp) -> Bool {
            a.anchors.count == b.anchors.count && zip(a.anchors, b.anchors).allSatisfy { $0 == $1 }
        }
    }

    /// The mark at or before `a` and how far `a` lies toward the next one
    /// (0 to 1); nil outside the marks.
    static func bracket(_ a: Double, _ positions: [Double]) -> (Int, Double)? {
        guard positions.count >= 2, let first = positions.first, let last = positions.last, a >= first, a < last else { return nil }
        var lo = 0, hi = positions.count - 1
        while hi - lo > 1 { let mid = (lo + hi) / 2; if positions[mid] <= a { lo = mid } else { hi = mid } }
        let span = positions[lo + 1] - positions[lo]
        return (lo, span > 0 ? (a - positions[lo]) / span : 0)
    }

    /// Resynthesizes `signal`. `factor(k)` is the pitch factor wanted at
    /// mark k (above 1 raises pitch; unvoiced marks ignore it). Output
    /// length follows the warp.
    public func render(_ signal: [Float], marks: [Mark], warp: Warp, factor: (Int) -> Double) -> [Float] {
        let outputCount = Int(warp.outputLength.rounded())
        guard marks.count >= 2, outputCount > 0, !signal.isEmpty else { return [Float](repeating: 0, count: max(0, outputCount)) }
        var out = [Float](repeating: 0, count: outputCount)
        let positions = marks.map { Double($0.sample) }

        func nearest(_ a: Double) -> Int {
            var lo = 0, hi = positions.count - 1
            while hi - lo > 1 { let mid = (lo + hi) / 2; if positions[mid] <= a { lo = mid } else { hi = mid } }
            return a - positions[lo] <= positions[hi] - a ? lo : hi
        }

        func addGrain(_ k: Int, at t: Int, weight: Float = 1) {
            let centre = marks[k].sample
            let left = k > 0 ? centre - marks[k - 1].sample : 0
            let right = k + 1 < marks.count ? marks[k + 1].sample - centre : 0
            let from = max(-left, -t, -centre)
            let to = min(right, outputCount - 1 - t, signal.count - 1 - centre)
            guard from <= to else { return }
            for d in from...to {
                let w: Float
                if d < 0 { w = Float(0.5 + 0.5 * cos(Double.pi * Double(d) / Double(left))) }
                else if d > 0 { w = Float(0.5 + 0.5 * cos(Double.pi * Double(d) / Double(right))) }
                else { w = 1 }
                // A zero-length side contributes only the centre sample.
                out[t + d] += weight * w * signal[centre + d]
            }
        }

        // The first synthesis mark is where the first analysis mark lands.
        var t = 0.0
        var k = 0
        while t < Double(outputCount) {
            let source = warp.input(at: t)
            k = nearest(source)
            if interpolateGrains, let (lo, frac) = Self.bracket(source, positions), marks[lo].voiced, marks[lo + 1].voiced {
                addGrain(lo, at: Int(t.rounded()), weight: Float(1 - frac))
                addGrain(lo + 1, at: Int(t.rounded()), weight: Float(frac))
            } else {
                addGrain(k, at: Int(t.rounded()))
            }
            guard k + 1 < marks.count else {
                // Past the last gap: repeat the final grain spacing.
                let step = Double(max(1, marks[k].sample - marks[max(0, k - 1)].sample))
                t += step
                continue
            }
            var step = Double(marks[k + 1].sample - marks[k].sample)
            if marks[k].voiced && marks[k + 1].voiced {
                step /= min(Self.factorRange.upperBound, max(Self.factorRange.lowerBound, factor(k)))
            }
            t += max(1, step)
        }
        return out
    }
}

extension PSOLA {
    /// `audio` with every voiced period scaled by `factor` (above 1 raises
    /// pitch), same length. Epochs come from `tracker`; audio with none
    /// comes back unchanged.
    public func shiftPitch(_ audio: MonoAudio, by factor: Double, tracker: EpochTracker = EpochTracker()) -> MonoAudio {
        guard factor != 1, !audio.samples.isEmpty else { return audio }
        let epochs = tracker.track(audio).epochs
        guard !epochs.isEmpty else { return audio }
        let marks = marks(epochs: epochs, count: audio.samples.count, sampleRate: audio.sampleRate)
        let clamped = min(max(factor, Self.factorRange.lowerBound), Self.factorRange.upperBound)
        let samples = render(audio.samples, marks: marks, warp: .identity(audio.samples.count)) { _ in clamped }
        return MonoAudio(samples: samples, sampleRate: audio.sampleRate)
    }
}
