import Foundation

/// Distances between synthetic speech and a real recording of the same
/// sentence: how the words are timed, how pitch moves across them, and how
/// far apart the spectra are. Deterministic; used to judge voice changes
/// against the speaker rather than by ear alone.
public enum ReferenceComparison {
    /// A word and where it is in its audio, in samples.
    public struct TimedWord: Sendable, Equatable {
        public var text: String
        public var start: Int
        public var end: Int
        public init(text: String, start: Int, end: Int) { self.text = text; self.start = start; self.end = end }
        public var length: Int { end - start }
    }

    /// Lowercased letters, digits and apostrophes: "Hello," and "hello" match.
    static func normalized(_ word: String) -> String {
        String(word.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0 == "'" }.map(Character.init))
    }

    /// Index pairs (synthetic, real) of words that match, in order: the
    /// longest common subsequence of normalized spellings. Text processing
    /// can split or spell words differently; those words are left out.
    public static func matchWords(_ a: [String], _ b: [String]) -> [(Int, Int)] {
        let x = a.map(normalized), y = b.map(normalized)
        guard !x.isEmpty, !y.isEmpty else { return [] }
        var table = [[Int]](repeating: [Int](repeating: 0, count: y.count + 1), count: x.count + 1)
        for i in stride(from: x.count - 1, through: 0, by: -1) {
            for j in stride(from: y.count - 1, through: 0, by: -1) {
                table[i][j] = x[i] == y[j] && !x[i].isEmpty ? table[i + 1][j + 1] + 1 : max(table[i + 1][j], table[i][j + 1])
            }
        }
        var pairs: [(Int, Int)] = []
        var i = 0, j = 0
        while i < x.count && j < y.count {
            if x[i] == y[j] && !x[i].isEmpty { pairs.append((i, j)); i += 1; j += 1 }
            else if table[i + 1][j] >= table[i][j + 1] { i += 1 }
            else { j += 1 }
        }
        return pairs
    }

    /// Median of the voiced F0 values whose times fall inside the word.
    public static func medianF0(_ frames: [(time: Double, hz: Double)], from start: Double, to end: Double) -> Double? {
        let inside = frames.filter { $0.time >= start && $0.time < end }.map(\.hz).sorted()
        return inside.isEmpty ? nil : inside[inside.count / 2]
    }

    public static func pearson(_ a: [Double], _ b: [Double]) -> Double? {
        guard a.count == b.count, a.count >= 3 else { return nil }
        let ma = a.reduce(0, +) / Double(a.count), mb = b.reduce(0, +) / Double(b.count)
        var sab = 0.0, saa = 0.0, sbb = 0.0
        for (x, y) in zip(a, b) { sab += (x - ma) * (y - mb); saa += (x - ma) * (x - ma); sbb += (y - mb) * (y - mb) }
        guard saa > 0, sbb > 0 else { return nil }
        return sab / (saa * sbb).squareRoot()
    }

    /// Mel-cepstral distortion in dB between two frame sequences after
    /// dynamic time warping, over cepstra 1..<`count` of frames `stride`
    /// floats apart (c0, the energy term, is skipped as is customary).
    /// Frames are whatever cepstrum the caller extracts; values are
    /// comparable only between runs of the same extractor.
    public static func melCepstralDistortion(_ a: [Float], _ b: [Float], stride: Int, count: Int) -> Double? {
        let n = a.count / stride, m = b.count / stride
        guard n > 0, m > 0, count > 1, count <= stride else { return nil }
        func distance(_ i: Int, _ j: Int) -> Double {
            var sum = 0.0
            for k in 1..<count { let d = Double(a[i * stride + k] - b[j * stride + k]); sum += d * d }
            return sum.squareRoot()
        }
        // Classic DTW with steps (1,0), (0,1), (1,1); track path length.
        var cost = [Double](repeating: .infinity, count: m), steps = [Int](repeating: 0, count: m)
        var previousCost = cost, previousSteps = steps
        for i in 0..<n {
            for j in 0..<m {
                let d = distance(i, j)
                if i == 0 && j == 0 { cost[j] = d; steps[j] = 1; continue }
                var best = Double.infinity, bestSteps = 0
                if i > 0, previousCost[j] < best { best = previousCost[j]; bestSteps = previousSteps[j] }
                if j > 0, cost[j - 1] < best { best = cost[j - 1]; bestSteps = steps[j - 1] }
                if i > 0, j > 0, previousCost[j - 1] <= best { best = previousCost[j - 1]; bestSteps = previousSteps[j - 1] }
                cost[j] = best + d; steps[j] = bestSteps + 1
            }
            swap(&cost, &previousCost); swap(&steps, &previousSteps)
        }
        return 10 / log(10) * 2.0.squareRoot() * previousCost[m - 1] / Double(previousSteps[m - 1])
    }

    /// Spectral change across `sample`: the cepstral distance (in the same
    /// dB scale as `melCepstralDistortion`, c0 skipped) between the frames
    /// `span` frames before and after the frame nearest it. Measured at a
    /// join it is the join's discontinuity plus the speech's own movement;
    /// measured mid-phone in real speech, the movement alone.
    public static func spectralStep(_ frames: [Float], stride: Int, count: Int, hop: Int, at sample: Int, span: Int) -> Double? {
        let n = frames.count / stride
        guard hop > 0, span > 0, count > 1, count <= stride else { return nil }
        let center = Int((Double(sample) / Double(hop)).rounded())
        let a = center - span, b = center + span
        guard a >= 0, b < n else { return nil }
        var sum = 0.0
        for k in 1..<count { let d = Double(frames[a * stride + k] - frames[b * stride + k]); sum += d * d }
        return 10 / log(10) * 2.0.squareRoot() * sum.squareRoot()
    }

    /// Frame-to-frame F0 jumps larger than `semitones` between adjacent
    /// voiced frames: octave errors and glitches. Real speech has few.
    public static func pitchJumps(_ frames: [Double?], semitones: Double = 7) -> Int {
        zip(frames.dropFirst(), frames).reduce(0) { count, pair in
            guard let a = pair.0, let b = pair.1 else { return count }
            return abs(12 * log2(a / b)) > semitones ? count + 1 : count
        }
    }

    /// Per-sentence scores of synthetic speech against the real recording.
    public struct Scores: Sendable {
        /// Words matched between the two.
        public var words: Int
        /// RMS of log2(synthetic / real) word length.
        public var durationError: Double
        /// Correlation of word lengths.
        public var durationCorrelation: Double?
        /// RMS distance in semitones between per-word pitch, each relative
        /// to its own sentence median (so a voice pitched a little higher
        /// overall is not penalised).
        public var pitchError: Double?
        /// Correlation of per-word pitch: does it rise and fall in the same places.
        public var pitchCorrelation: Double?
        /// Spread of per-word pitch (standard deviation in semitones),
        /// synthetic over real: below 1, flatter than the speaker.
        public var pitchSpreadRatio: Double?
        public var melCepstralDistortion: Double?
        /// Pitch jumps per second of voiced synthetic speech, and in the real recording.
        public var jumpsPerSecond: Double
        public var realJumpsPerSecond: Double
    }

    /// Standard deviation of `synthetic` over that of `real`; nil under
    /// three values or for a flat reference.
    public static func spreadRatio(_ synthetic: [Double], _ real: [Double]) -> Double? {
        func sd(_ x: [Double]) -> Double {
            let m = x.reduce(0, +) / Double(x.count)
            return (x.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(x.count)).squareRoot()
        }
        guard synthetic.count >= 3, synthetic.count == real.count, sd(real) > 0 else { return nil }
        return sd(synthetic) / sd(real)
    }

    /// Compares one sentence. Frames are (time in seconds, F0 or nil).
    public static func score(synthetic: [TimedWord], real: [TimedWord], sampleRate: Double,
                             syntheticF0: [(time: Double, hz: Double?)], realF0: [(time: Double, hz: Double?)],
                             syntheticCepstra: [Float], realCepstra: [Float], cepstrumStride: Int, cepstra: Int) -> Scores? {
        let pairs = matchWords(synthetic.map(\.text), real.map(\.text)).filter { synthetic[$0.0].length > 0 && real[$0.1].length > 0 }
        guard !pairs.isEmpty else { return nil }
        let lengthRatios = pairs.map { log2(Double(synthetic[$0.0].length) / Double(real[$0.1].length)) }
        let durationError = (lengthRatios.map { $0 * $0 }.reduce(0, +) / Double(lengthRatios.count)).squareRoot()
        let durationCorrelation = pearson(pairs.map { log2(Double(synthetic[$0.0].length)) }, pairs.map { log2(Double(real[$0.1].length)) })

        let sf = syntheticF0.compactMap { f in f.hz.map { (time: f.time, hz: $0) } }
        let rf = realF0.compactMap { f in f.hz.map { (time: f.time, hz: $0) } }
        var sp: [Double] = [], rp: [Double] = []
        for (i, j) in pairs {
            let s = synthetic[i], r = real[j]
            guard let a = medianF0(sf, from: Double(s.start) / sampleRate, to: Double(s.end) / sampleRate),
                  let b = medianF0(rf, from: Double(r.start) / sampleRate, to: Double(r.end) / sampleRate) else { continue }
            sp.append(12 * log2(a)); rp.append(12 * log2(b))
        }
        var pitchError: Double?
        if sp.count >= 2 {
            let ms = sp.sorted()[sp.count / 2], mr = rp.sorted()[rp.count / 2]
            let d = zip(sp, rp).map { ($0 - ms) - ($1 - mr) }
            pitchError = (d.map { $0 * $0 }.reduce(0, +) / Double(d.count)).squareRoot()
        }
        let hop = { (f: [(time: Double, hz: Double?)]) in f.count > 1 ? f[1].time - f[0].time : 0.01 }
        let voicedSeconds = { (f: [(time: Double, hz: Double?)]) in max(hop(f), Double(f.filter { $0.hz != nil }.count) * hop(f)) }
        return Scores(words: pairs.count, durationError: durationError, durationCorrelation: durationCorrelation,
                      pitchError: pitchError, pitchCorrelation: pearson(sp, rp), pitchSpreadRatio: spreadRatio(sp, rp),
                      melCepstralDistortion: melCepstralDistortion(syntheticCepstra, realCepstra, stride: cepstrumStride, count: cepstra),
                      jumpsPerSecond: Double(pitchJumps(syntheticF0.map(\.hz))) / voicedSeconds(syntheticF0),
                      realJumpsPerSecond: Double(pitchJumps(realF0.map(\.hz))) / voicedSeconds(realF0))
    }
}
