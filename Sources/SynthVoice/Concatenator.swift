import Foundation
import SynthDSP
import SynthText

/// Joins selected units into one waveform.
///
/// Corpus-adjacent units are copied straight through. At a real join the
/// next unit is slid by up to one pitch period to line up with the waveform
/// the previous unit would have continued with (it is still there in the
/// pool past the cut), then the two are crossfaded over one period.
public struct Concatenator: Sendable {
    public var database: UnitDatabase
    /// Crossfade for unvoiced joins: 5 ms.
    public var unvoicedCrossfadeSeconds = 0.005
    /// Voiced crossfade and search span clamps, in seconds (2.5 to 15 ms covers
    /// F0 from about 67 to 400 Hz).
    public var minimumPeriodSeconds = 0.0025
    public var maximumPeriodSeconds = 0.015
    /// Unvoiced joins fade with equal power (sine/cosine weights), which
    /// keeps the level of two unrelated noises steady; equal-amplitude
    /// weights dip it 3 dB at the middle.
    public var equalPowerUnvoiced = false
    /// Phones in which a join moves to the phone's far edge: the left unit
    /// keeps its own recording's whole phone and the right unit starts at
    /// its boundary (half-phone joins, as in AT&T's NextGen). Two tokens of
    /// a fricative differ audibly when spliced mid-noise; at its edge the
    /// spectrum changes anyway.
    public var boundaryJoinPhones: Set<Phone> = []
    /// Optimal coupling (Conkie & Isard 1997): at a voiced mid-phone join,
    /// both cut points may move up to this far, in steps of
    /// `couplingStepSeconds`, to the pair of frames whose spectra match
    /// best. 0 turns it off. Cuts stay at least `couplingMarginSeconds`
    /// inside the phone.
    public var couplingSearchSeconds = 0.0
    public var couplingStepSeconds = 0.005
    public var couplingMarginSeconds = 0.01
    let extractor: MFCCExtractor?
    /// Voiced crossfade length in pitch periods.
    public var crossfadePeriods = 1.0
    /// Compensate for cancellation at joins between unrelated waveforms.
    public var adaptiveFade = false
    /// Attenuate the louder side of a voiced splice before blending.
    public var levelMatch: Float = 0

    /// Compare equal windows from the halves that will actually play.
    /// Keep natural level changes and never amplify a quiet or noisy cut.
    static func seamGains(_ a: ArraySlice<Float>, _ b: ArraySlice<Float>, share: Float) -> (Float, Float) {
        guard !a.isEmpty, a.count == b.count else { return (1, 1) }
        let x = a.reduce(Float(0)) { $0 + $1 * $1 }
        let y = b.reduce(Float(0)) { $0 + $1 * $1 }
        guard min(x, y) > Float(a.count) * 0.0001 else { return (1, 1) }
        let step = 10 * log10(x / y)
        let correction = min(5, max(0, abs(step) - 1.5) * share)
        let gain = pow(10, -correction / 20)
        return step > 0 ? (gain, 1) : (1, gain)
    }

    public init(database: UnitDatabase) {
        self.database = database
        extractor = MFCCExtractor(configuration: .init(sampleRate: database.sampleRate))
    }

    /// Offsets (left cut, right cut) in samples that best match the
    /// spectra either side of a join, within the search span.
    func coupling(_ a: DiphoneUnit, _ b: DiphoneUnit) -> (Int, Int) {
        guard couplingSearchSeconds > 0, let extractor else { return (0, 0) }
        let rate = database.sampleRate
        let step = max(1, Int(couplingStepSeconds * rate)), reach = Int(couplingSearchSeconds * rate)
        let margin = Int(couplingMarginSeconds * rate)
        let window = extractor.configuration.windowLength
        // A's cut may move within its right phone's first half and a little
        // past; B's within its left phone's second half.
        let aOffsets = stride(from: -reach, through: reach, by: step).filter { a.end + $0 >= a.boundary + margin }
        let bOffsets = stride(from: -reach, through: reach, by: step).filter { b.start + $0 <= b.boundary - margin }
        guard !aOffsets.isEmpty, !bOffsets.isEmpty else { return (0, 0) }
        func frames(_ centre: Int, _ offsets: [Int]) -> [[Float]] {
            let lo = centre - reach - window, hi = centre + reach + window
            let samples = database.pool.floats(lo..<hi)
            return offsets.map { Array(extractor.staticCepstrum(samples, centredOn: centre + $0 - lo).dropFirst()) }
        }
        let fa = frames(a.end, aOffsets), fb = frames(b.start, bOffsets)
        var best = (0, 0), bestDistance = Float.infinity
        for (i, x) in fa.enumerated() {
            for (j, y) in fb.enumerated() {
                var d: Float = 0
                for k in x.indices { d += (x[k] - y[k]) * (x[k] - y[k]) }
                // Ties keep the cuts nearest the original ones.
                let moved = abs(aOffsets[i]) + abs(bOffsets[j])
                if d < bestDistance || (d == bestDistance && moved < abs(best.0) + abs(best.1)) {
                    bestDistance = d; best = (aOffsets[i], bOffsets[j])
                }
            }
        }
        return best
    }

    public func render(_ selection: [Int32]) -> [Float] { renderDetailed(selection).samples }

    /// Rendered audio plus where things landed in it, for prosody
    /// modification afterwards.
    public struct Rendering: Sendable {
        public var samples: [Float]
        /// Glottal closures carried over from the pool, in output samples,
        /// sorted. Inside a crossfade, the side with the larger weight wins.
        public var epochs: [Int]
        /// Per selected unit: output sample of its start (its left phone's
        /// middle) and of its phone boundary.
        public var unitStarts: [Int]
        public var unitBoundaries: [Int]
        /// Middles of the crossfades where units that were not corpus
        /// neighbours meet.
        public var joins: [Int] = []
        /// Per join: whether it was moved to a phone boundary.
        public var joinAtBoundary: [Bool] = []
    }

    public func renderDetailed(_ selection: [Int32]) -> Rendering {
        let pool = database.pool
        let rate = database.sampleRate
        var out: [Float] = []
        var epochs: [Int] = []
        var starts: [Int] = [], boundaries: [Int] = [], joins: [Int] = [], atBoundary: [Bool] = []
        let ramp = max(1, Int(0.035 * rate))
        // Copies pool[from..<to] to the end of the output with its epochs.
        func copy(_ from: Int, _ to: Int) {
            guard to > from else { return }
            for e in database.epochs(in: from..<to) { epochs.append(out.count + Int(e) - from) }
            out += pool.floats(from..<to)
        }
        var previous: DiphoneUnit?
        var previousIndex = -1
        for index in selection {
            let unit = database.units[Int(index)]
            defer { previous = unit; previousIndex = Int(index) }
            guard let a = previous, !unit.follows(a) else {
                starts.append(out.count)
                boundaries.append(out.count + unit.boundary - unit.start)
                copy(unit.start, unit.end)
                continue
            }
            // Half-phone join: finish A's phone from its own recording, then
            // B from its boundary on.
            if boundaryJoinPhones.contains(a.right), database.units.indices.contains(previousIndex + 1),
               case let next = database.units[previousIndex + 1], next.follows(a), next.boundary > a.end,
               unit.end > unit.boundary {
                copy(a.end, next.boundary)
                let length = min(Int(unvoicedCrossfadeSeconds * rate), unit.end - unit.boundary)
                let tail = pool.floats(next.boundary..<(next.boundary + length))
                let incoming = pool.floats(unit.boundary..<(unit.boundary + length))
                let fadeStart = out.count
                joins.append(fadeStart + length / 2); atBoundary.append(true)
                starts.append(fadeStart)
                boundaries.append(fadeStart)
                let half = length / 2
                for e in database.epochs(in: next.boundary..<(next.boundary + half)) { epochs.append(fadeStart + Int(e) - next.boundary) }
                for e in database.epochs(in: (unit.boundary + half)..<(unit.boundary + length)) { epochs.append(fadeStart + Int(e) - unit.boundary) }
                for k in 0..<length {
                    let w = 0.5 - 0.5 * cos(Float.pi * (Float(k) + 0.5) / Float(length))
                    out.append(tail[k] * (1 - w) + incoming[k] * w)
                }
                copy(unit.boundary + length, unit.end)
                continue
            }
            let voiced: Float? = switch (a.endJoin.f0, unit.startJoin.f0) {
            case let (x?, y?): (x + y) / 2
            default: nil
            }
            let period = voiced.map { Int((rate / Double($0)).rounded()) } ?? Int(unvoicedCrossfadeSeconds * rate)
            let onePeriod = min(max(period, Int(minimumPeriodSeconds * rate)), Int(maximumPeriodSeconds * rate))
            let search = voiced == nil ? 0 : onePeriod
            let length = voiced == nil ? onePeriod : max(1, Int((Double(onePeriod) * crossfadePeriods).rounded()))
            // Optimal coupling moves A's cut (trimming or extending what was
            // copied) and B's start.
            let (da, db) = voiced == nil ? (0, 0) : coupling(a, unit)
            if da < 0 {
                out.removeLast(min(-da, out.count))
                while let last = epochs.last, last >= out.count { epochs.removeLast() }
            } else if da > 0 {
                copy(a.end, a.end + da)
            }
            let aEnd = a.end + da, bStart = unit.start + db
            let tail = pool.floats(aEnd..<(aEnd + length))
            let window = pool.floats((bStart - search)..<(bStart + search + length))
            var bestShift = 0
            var bestScore = -Float.infinity
            for shift in -search...search {
                var dot: Float = 0, energyA: Float = 0, energyB: Float = 0
                for k in 0..<length {
                    let x = tail[k], y = window[shift + search + k]
                    dot += x * y; energyA += x * x; energyB += y * y
                }
                let score = dot / max((energyA * energyB).squareRoot(), 1e-9)
                if score > bestScore { bestScore = score; bestShift = shift }
            }
            let begin = bStart + bestShift
            let incoming = pool.floats(begin..<(begin + length))
            let fadeStart = out.count
            joins.append(fadeStart + length / 2); atBoundary.append(false)
            starts.append(fadeStart)
            boundaries.append(fadeStart + unit.boundary - begin)
            // The raised-cosine weight crosses one half at the fade's middle.
            let half = length / 2
            for e in database.epochs(in: aEnd..<(aEnd + half)) { epochs.append(fadeStart + Int(e) - aEnd) }
            for e in database.epochs(in: (begin + half)..<(begin + length)) { epochs.append(fadeStart + Int(e) - begin) }
            let equalPower = equalPowerUnvoiced && voiced == nil
            var leftGain: Float = 1, rightGain: Float = 1
            if levelMatch > 0, a.right == unit.left,
               a.right.isVowel || UnitSelector.sonorants.contains(a.right) {
                // Avoid borrowing a release or attack from a neighboring phone.
                let span = min(Int(0.012 * rate), fadeStart - boundaries[boundaries.count - 2],
                               unit.boundary - begin, unit.end - begin)
                if span >= max(1, Int(0.005 * rate)) {
                    let right = pool.floats(begin..<(begin + span))
                    (leftGain, rightGain) = Self.seamGains(out.suffix(span), right[...], share: levelMatch)
                    let count = min(ramp, fadeStart - (joins.dropLast().last ?? 0))
                    if count > 0, leftGain < 1 {
                        for k in 0..<count {
                            out[fadeStart - count + k] *= 1 + (leftGain - 1) * Float(k) / Float(count)
                        }
                    }
                }
            }
            let correlation = min(1, max(0, bestScore))
            for k in 0..<length {
                let w = 0.5 - 0.5 * cos(Float.pi * (Float(k) + 0.5) / Float(length))
                let x = tail[k] * leftGain, y = incoming[k] * rightGain
                if adaptiveFade, a.right != .sil {
                    // A linear blend of uncorrelated signals loses 3 dB at
                    // its midpoint. Aligned periodic signals need no boost.
                    let power = 1 - 2 * (1 - correlation) * w * (1 - w)
                    out.append((x * (1 - w) + y * w) / power.squareRoot())
                } else {
                    out.append(equalPower ? x * (1 - w).squareRoot() + y * w.squareRoot()
                                          : x * (1 - w) + y * w)
                }
            }
            let fadeEnd = out.count
            copy(begin + length, unit.end)
            if rightGain < 1 {
                let count = min(ramp, out.count - fadeEnd)
                for k in 0..<count {
                    out[fadeEnd + k] *= 1 + (rightGain - 1) * Float(count - k) / Float(count)
                }
            }
        }
        return Rendering(samples: out, epochs: epochs, unitStarts: starts, unitBoundaries: boundaries, joins: joins,
                         joinAtBoundary: atBoundary)
    }
}
