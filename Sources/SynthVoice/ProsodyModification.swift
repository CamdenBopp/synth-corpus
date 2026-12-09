import Foundation
import SynthDSP
import SynthText

/// Nudges concatenated speech toward its pitch and duration targets with
/// TD-PSOLA, but only where the selected units miss by more than a
/// tolerance, so units that already fit keep their recorded prosody
/// sample for sample. Needs the voice's glottal closures (epochs.bin).
public struct ProsodyModification: Sendable {
    public var enabled = false
    /// Pitch misses within this many semitones are left alone; beyond it,
    /// only the excess is corrected.
    public var pitchToleranceSemitones: Float = 2
    /// Largest pitch change applied, in semitones. TD-PSOLA stays clean to
    /// about a fourth either way.
    public var maximumShiftSemitones: Float = 5
    /// Phone lengths within this many octaves of the duration model are left
    /// alone (0.35 octave is about 27% either way).
    public var durationToleranceOctaves: Float = 0.35
    /// Phrase-final syllables are only ever lengthened: a short unit there
    /// may be fine, but cutting a long one clips the ending.
    public var shortenFinalSyllables = false
    /// Largest length change applied to one phone, in octaves.
    public var maximumStretchOctaves: Float = 1
    /// Scales the selection rule's question rise for the modified pitch.
    /// At 1 the yes/no endings measured on the audio rise most (median
    /// +3.5 semitones against +3.0 at 0.8 and +2.1 at 0.6).
    public var questionRiseScale: Float = 1
    /// Correct pitch only over a yes/no question's rising ending. Correcting
    /// statements toward the contour's medians cost recognition in every
    /// setting tried (28 errors against 25 unmodified, 2026-12-07).
    public var pitchOnlyInQuestionEndings = true
    /// In a yes/no question's ending, only raise: an ending that already
    /// rises past its target keeps its rise.
    public var lowerQuestionEndings = false
    /// Factors are averaged over this many voiced marks either side, so the
    /// pitch glides rather than steps.
    public var smoothingMarks = 2
    /// Spread the pitch step at each join over `joinSmoothingSeconds`
    /// either side: each side moves half the step's excess over
    /// `joinStepToleranceSemitones` toward the other, fully at the join and
    /// not at all at the window's edge. Steps beyond
    /// `maximumJoinStepSemitones` are left alone (likely a tracking error).
    public var smoothJoinPitch = false
    /// Blend neighbouring periods instead of repeating one (see PSOLA).
    public var interpolateGrains = false
    /// Shift pitch only below this frequency; the band above follows the
    /// timing at its recorded pitch, so its noise is never repeated
    /// periodically (after Stylianou's harmonic plus noise model, 2001).
    /// Nil: shift the whole signal.
    public var unshiftedAboveHz: Double?
    public var joinSmoothingSeconds = 0.04
    public var joinStepToleranceSemitones: Float = 0.5
    public var maximumJoinStepSemitones: Float = 6

    public init() {}

    static func lengthenable(_ phone: Phone) -> Bool {
        switch phone.manner {
        case .vowel, .nasal, .liquid, .glide: true
        case .stop, .fricative, .affricate, .silence: false
        }
    }

    public enum Skipped: Error, Sendable, Equatable { case disabled, noEpochs, unitsDoNotMatchPhones }

    /// What was planned, for inspection and tests.
    public struct Plan: Sendable {
        public var warp: PSOLA.Warp
        public var marks: [PSOLA.Mark]
        public var factors: [Double]
        /// Per phone: length before and after, in samples.
        public var lengths: [(before: Int, after: Int)]
    }

    /// Phone k of `phones` spans from unit k-1's boundary to unit k's.
    public func plan(_ rendering: Concatenator.Rendering, phones: [TargetPhone], contour: PitchContour,
                     durations: DurationModel, sampleRate rate: Double) -> Plan? {
        let n = rendering.samples.count
        guard phones.count >= 2, rendering.unitBoundaries.count == phones.count - 1,
              rendering.unitStarts.count == phones.count - 1, n > 0 else { return nil }
        var edges = [0] + rendering.unitBoundaries + [n]
        for i in 1..<edges.count { edges[i] = min(n, max(edges[i], edges[i - 1])) }

        // Durations: correct each non-pause phone toward the model.
        var lengths: [(before: Int, after: Int)] = []
        var anchors: [(input: Double, output: Double)] = [(0, 0)]
        var outputTime = 0.0
        for (k, phone) in phones.enumerated() {
            let before = edges[k + 1] - edges[k]
            var after = Double(before)
            if phone.phone != .sil, before > 0,
               let expected = phone.position?.expectedSamples ?? durations.samples(phone.phone, stress: phone.stress,
                                                          finalSyllable: phone.position?.finalSyllable ?? false) {
                let octaves = log2(Float(before) / expected)
                let excess = octaves > durationToleranceOctaves ? octaves - durationToleranceOctaves
                    : octaves < -durationToleranceOctaves ? octaves + durationToleranceOctaves : 0
                var change = max(-maximumStretchOctaves, min(maximumStretchOctaves, excess))
                if change > 0, !shortenFinalSyllables, phone.position?.finalSyllable == true { change = 0 }
                // Lengthening repeats grains; repeated 5 ms noise grains buzz
                // at 200 Hz, so only voiced sonorants are lengthened.
                if change < 0, !Self.lengthenable(phone.phone) { change = 0 }
                after = Double(before) / Double(pow(2, change))
            }
            outputTime += after
            anchors.append((Double(edges[k + 1]), outputTime))
            lengths.append((before, Int(after.rounded())))
        }

        // Pitch: target per phone at its middle (the unit start).
        let psola = PSOLA()
        let marks = psola.marks(epochs: rendering.epochs, count: n, sampleRate: rate)
        var targets: [(time: Int, hz: Float?)] = []
        var inQuestionEnding: [Bool] = []   // per phone with a unit start
        for (k, start) in rendering.unitStarts.enumerated() {
            let position = phones[k].position
            inQuestionEnding.append(position.map { $0.question && $0.fromEnd < PitchContour.endBins } ?? false)
            let wanted = !pitchOnlyInQuestionEndings || (position.map { $0.question && $0.fromEnd < PitchContour.endBins } ?? false)
            targets.append((start, wanted ? position.flatMap { contour.target($0, riseScale: questionRiseScale) } : nil))
        }
        func target(at t: Int) -> Float? {
            guard let after = targets.firstIndex(where: { $0.time >= t }) else { return targets.last?.hz }
            guard after > 0 else { return targets[0].hz }
            let a = targets[after - 1], b = targets[after]
            switch (a.hz, b.hz) {
            case let (x?, y?):
                let span = Float(b.time - a.time)
                return span > 0 ? x + (y - x) * Float(t - a.time) / span : y
            case let (x?, nil): return x
            // Ahead of the first target, scoped correction has nothing to aim at.
            case let (nil, y?): return pitchOnlyInQuestionEndings ? nil : y
            default: return nil
            }
        }
        var raw = [Double](repeating: 1, count: marks.count)
        for k in marks.indices where marks[k].voiced {
            var spans: [Int] = []
            if k > 0, marks[k - 1].voiced { spans.append(marks[k].sample - marks[k - 1].sample) }
            if k + 1 < marks.count, marks[k + 1].voiced { spans.append(marks[k + 1].sample - marks[k].sample) }
            guard !spans.isEmpty, let want = target(at: marks[k].sample) else { continue }
            let measured = Float(rate) * Float(spans.count) / Float(spans.reduce(0, +))
            let miss = 12 * log2(want / measured)
            let excess = miss > pitchToleranceSemitones ? miss - pitchToleranceSemitones
                : miss < -pitchToleranceSemitones ? miss + pitchToleranceSemitones : 0
            var shift = max(-maximumShiftSemitones, min(maximumShiftSemitones, excess))
            // An ending that already rises past its target keeps its rise.
            // The phone a mark is in: the first whose end lies past it.
            if !lowerQuestionEndings, let phone = rendering.unitBoundaries.firstIndex(where: { $0 > marks[k].sample }),
               inQuestionEnding.indices.contains(phone), inQuestionEnding[phone] {
                shift = max(0, shift)
            }
            raw[k] = Double(pow(2, shift / 12))
        }
        if smoothJoinPitch { smoothJoins(rendering.joins, marks: marks, rate: rate, into: &raw) }
        // Smooth within voiced runs.
        var factors = raw
        for k in marks.indices where marks[k].voiced {
            var sum = 0.0, count = 0.0
            var j = k
            while j >= 0 && k - j <= smoothingMarks && marks[j].voiced { sum += log2(raw[j]); count += 1; j -= 1 }
            j = k + 1
            while j < marks.count && j - k <= smoothingMarks && marks[j].voiced { sum += log2(raw[j]); count += 1; j += 1 }
            factors[k] = pow(2, sum / count)
        }
        return Plan(warp: PSOLA.Warp(anchors: anchors), marks: marks, factors: factors, lengths: lengths)
    }

    /// Multiplies `raw` by the shifts that spread each join's pitch step.
    func smoothJoins(_ joins: [Int], marks: [PSOLA.Mark], rate: Double, into raw: inout [Double]) {
        let window = Int(joinSmoothingSeconds * rate)
        guard window > 0 else { return }
        // Pitch at each voiced mark from its spacing to the next voiced mark.
        func hz(_ k: Int) -> Float? {
            guard marks[k].voiced, k + 1 < marks.count, marks[k + 1].voiced else { return nil }
            let gap = marks[k + 1].sample - marks[k].sample
            return gap > 0 ? Float(rate) / Float(gap) : nil
        }
        func median(_ v: [Float]) -> Float? { v.count < 2 ? nil : v.sorted()[v.count / 2] }
        for join in joins {
            let left = marks.indices.filter { marks[$0].sample >= join - window && marks[$0].sample < join }
            let right = marks.indices.filter { marks[$0].sample >= join && marks[$0].sample < join + window }
            guard let a = median(left.compactMap(hz)), let b = median(right.compactMap(hz)) else { continue }
            let step = 12 * log2(b / a)
            guard abs(step) > joinStepToleranceSemitones, abs(step) <= maximumJoinStepSemitones else { continue }
            let excess = step > 0 ? step - joinStepToleranceSemitones : step + joinStepToleranceSemitones
            for k in left where marks[k].voiced {
                let w = 1 - Float(join - marks[k].sample) / Float(window)
                raw[k] *= Double(pow(2, excess / 2 * w / 12))
            }
            for k in right where marks[k].voiced {
                let w = 1 - Float(marks[k].sample - join) / Float(window)
                raw[k] *= Double(pow(2, -excess / 2 * w / 12))
            }
        }
    }

    /// Modified audio and the phone edges in it (phones.count + 1 sample
    /// positions, from 0 to the end).
    public struct Output: Sendable, Equatable {
        public var samples: [Float]
        public var phoneEdges: [Int]
    }

    /// The modified audio, or the reason nothing was done.
    public func apply(_ rendering: Concatenator.Rendering, phones: [TargetPhone],
                      selector: UnitSelector) -> Result<Output, Skipped> {
        guard enabled else { return .failure(.disabled) }
        guard !selector.database.epochs.isEmpty else { return .failure(.noEpochs) }
        guard let plan = plan(rendering, phones: phones, contour: selector.contour, durations: selector.durations,
                              sampleRate: selector.database.sampleRate) else { return .failure(.unitsDoNotMatchPhones) }
        let factors = plan.factors
        var psola = PSOLA()
        psola.interpolateGrains = interpolateGrains
        let samples: [Float]
        if let cutoff = unshiftedAboveHz {
            let bands = BandSplit(cutoffHz: cutoff).split(rendering.samples, sampleRate: selector.database.sampleRate)
            let low = psola.render(bands.low, marks: plan.marks, warp: plan.warp) { factors[$0] }
            let high = psola.render(bands.high, marks: plan.marks, warp: plan.warp) { _ in 1 }
            samples = zip(low, high).map { $0 + $1 }
        } else {
            samples = psola.render(rendering.samples, marks: plan.marks, warp: plan.warp) { factors[$0] }
        }
        let edges = plan.warp.anchors.map { min(samples.count, Int($0.output.rounded())) }
        return .success(Output(samples: samples, phoneEdges: edges))
    }
}
