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
    /// Splice inside the hiss if the donor leads into a different vowel or
    /// if voicing would leak into a following consonant.
    public var protectFricativeOnsets = false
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
    /// Look for matching continuations on both sides of a phase-aligned cut.
    public var bidirectionalSearch = false
    /// Choose the overlap according to the sound that carries the join.
    public var phonemeFades = false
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

    static func overlap(_ phone: Phone, period: Int, rate: Double) -> Int {
        let ms: Double
        switch phone.manner {
        case .vowel: ms = min(14, 2000 * Double(period) / rate)
        case .nasal, .liquid, .glide: ms = min(10, 1500 * Double(period) / rate)
        case .stop, .affricate: ms = 2
        case .fricative: ms = 4
        case .silence: return period
        }
        return max(1, Int((ms * rate / 1000).rounded()))
    }

    /// Slide the two cuts together after phase alignment. Both the outgoing
    /// recording's continuation and the incoming recording's lead-in must
    /// agree. A shared offset keeps the rendered phone length unchanged.
    static func continuationOffset(_ x: [Float], _ y: [Float], centre: Int,
                                   radius: Int, width: Int, step: Int) -> Int {
        func mismatch(_ start: Int) -> Float {
            var residual: Float = 0, power: Float = 0
            for k in start..<(start + width) {
                let d = x[k] - y[k]
                residual += d * d
                power += x[k] * x[k] + y[k] * y[k]
            }
            // A pair of nearly silent windows is weak evidence of a match.
            return power > Float(width) * 0.0001 ? residual / power : 1
        }
        func score(_ offset: Int) -> Float {
            let before = mismatch(centre + offset - width)
            let after = mismatch(centre + offset)
            return max(before, after) + 0.5 * min(before, after)
                 + 0.08 * Float(abs(offset)) / Float(radius)
        }
        var best = 0, minimum = score(0)
        for delta in stride(from: step, through: radius, by: step) {
            for offset in [-delta, delta] {
                let value = score(offset)
                if value < minimum { best = offset; minimum = value }
            }
        }
        return best
    }

    /// Keep both windows inside the shared phone, including the portions
    /// that would have played had each source recording continued naturally.
    private func splice(left: Int, right: Int, cut: Int, begin: Int, period: Int,
                        voiced: Bool, available: Int, length: inout Int) -> Int {
        let units = database.units
        guard bidirectionalSearch || phonemeFades, units.indices.contains(left + 1), right > 0 else { return 0 }
        let a = units[left], next = units[left + 1], b = units[right], prior = units[right - 1]
        guard a.right == b.left, a.right != .sil, next.follows(a), b.follows(prior) else { return 0 }
        let rightRoom = min(next.boundary - cut, b.boundary - begin)
        guard rightRoom > 0 else { return 0 }
        let rate = database.sampleRate
        if phonemeFades { length = Self.overlap(a.right, period: period, rate: rate) }
        length = min(length, rightRoom)
        guard bidirectionalSearch, voiced, a.right.isVowel || UnitSelector.sonorants.contains(a.right) else { return 0 }

        let leftRoom = min(cut - a.boundary, begin - prior.boundary)
        let half = length / 2, width = max(half + 1, period)
        let radius = min(Int(0.008 * rate), leftRoom + half - width, rightRoom - half - width, available)
        let step = max(1, Int(0.0005 * rate))
        guard radius >= step else { return 0 }
        let pad = radius + width
        func context(_ start: Int) -> [Float] {
            let centre = start + half
            return database.pool.floats((centre - pad)..<(centre + pad))
        }
        return Self.continuationOffset(context(cut), context(begin), centre: pad,
                                       radius: radius, width: width, step: step)
    }

    private static func correlation(_ x: [Float], _ y: [Float], start: Int) -> Float {
        var dot: Float = 0, energyA: Float = 0, energyB: Float = 0
        for k in x.indices {
            let a = x[k], b = y[start + k]
            dot += a * b; energyA += a * a; energyB += b * b
        }
        return dot / max((energyA * energyB).squareRoot(), 1e-9)
    }

    /// A phase match over one period may drift across a longer voiced fade.
    /// Keep the longer transition unless a whole period matches clearly better.
    /// Slide the energy sums to avoid allocating or rescanning each window.
    static func coherentInset(_ x: [Float], _ y: [Float], width: Int) -> Int? {
        guard width > 0, x.count == y.count, width < x.count else { return nil }
        let threshold = Double(correlation(x, y, start: 0)) + 0.05
        guard threshold < 1 else { return nil }
        var xx = 0.0, yy = 0.0, xy = 0.0
        func add(_ i: Int, sign: Double) {
            let a = Double(x[i]), b = Double(y[i])
            xx += sign * a * a
            yy += sign * b * b
            xy += sign * a * b
        }
        var best: Int?
        var score = max(0, threshold)
        for i in x.indices {
            add(i, sign: 1)
            if i >= width { add(i - width, sign: -1) }
            guard i + 1 >= width, xx > 1e-9, yy > 1e-9 else { continue }
            let match = xy / (xx * yy).squareRoot()
            if match > score {
                best = i + 1 - width
                score = match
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
               unit.end > unit.boundary,
               !(protectFricativeOnsets && a.context.wordBoundary &&
                 (a.right == .S || a.right == .SH) && next.right.isVowel && next.right != unit.right) {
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
            var length = voiced == nil ? onePeriod : max(1, Int((Double(onePeriod) * crossfadePeriods).rounded()))
            // Optimal coupling moves A's cut (trimming or extending what was
            // copied) and B's start.
            let (da, db) = voiced == nil ? (0, 0) : coupling(a, unit)
            let aEnd = a.end + da, bStart = unit.start + db
            let tail = pool.floats(aEnd..<(aEnd + length))
            let window = pool.floats((bStart - search)..<(bStart + search + length))
            var bestShift = 0
            var bestScore = -Float.infinity
            for shift in -search...search {
                let score = Self.correlation(tail, window, start: shift + search)
                if score > bestScore { bestScore = score; bestShift = shift }
            }
            let offset = splice(left: previousIndex, right: Int(index), cut: aEnd, begin: bStart + bestShift,
                                period: onePeriod, voiced: voiced != nil,
                                available: out.count + da - (boundaries.last ?? 0), length: &length)
            var cut = aEnd + offset, begin = bStart + bestShift + offset
            if phonemeFades, voiced != nil, length > onePeriod,
               a.right.isVowel || UnitSelector.sonorants.contains(a.right),
               let inset = Self.coherentInset(pool.floats(cut..<(cut + length)),
                                              pool.floats(begin..<(begin + length)), width: onePeriod) {
                // Move both cuts equally to preserve duration and phone boundaries.
                cut += inset
                begin += inset
                length = onePeriod
            }
            if cut < a.end {
                out.removeLast(min(a.end - cut, out.count))
                while let last = epochs.last, last >= out.count { epochs.removeLast() }
            } else if cut > a.end {
                copy(a.end, cut)
            }
            let changed = cut != aEnd || length != tail.count
            let outgoing = changed ? pool.floats(cut..<(cut + length)) : tail
            let incoming = pool.floats(begin..<(begin + length))
            if changed { bestScore = Self.correlation(outgoing, incoming, start: 0) }
            let fadeStart = out.count
            joins.append(fadeStart + length / 2); atBoundary.append(false)
            starts.append(fadeStart)
            boundaries.append(fadeStart + unit.boundary - begin)
            // The raised-cosine weight crosses one half at the fade's middle.
            let half = length / 2
            for e in database.epochs(in: cut..<(cut + half)) { epochs.append(fadeStart + Int(e) - cut) }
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
                let x = outgoing[k] * leftGain, y = incoming[k] * rightGain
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
