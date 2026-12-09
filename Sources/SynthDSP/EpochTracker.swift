// Copyright 2015 Google Inc. All rights reserved.
// Swift port copyright 2026 the Synth authors.
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.
//
// This file is a Swift port, with modifications, of epoch_tracker/epoch_tracker.cc
// and the driver logic of epoch_tracker_main.cc from REAPER (Robust Epoch And
// Pitch EstimatoR, https://github.com/google/REAPER) by David Talkin.
// Modifications: the Hilbert-transform option, debug output and flag parsing
// are dropped; candidates live in flat arrays instead of heap objects; input
// is MonoAudio (quantised to int16, as REAPER reads it) and output is
// YINPitchTracker.Frame values plus voiced epoch sample indices; tracking
// failures on silent input return unvoiced frames instead of an error.
// The algorithm, its parameters and its float/double arithmetic are REAPER's.

import Foundation

/// REAPER's epoch (glottal closure instant) and F0 tracker.
///
/// Stages, as in the C++: 80 Hz zero-phase high-pass; LPC inverse-filter
/// residual; local RMS normalisation; negative residual peaks graded by
/// amplitude, prominence and skew; an NCCF around every peak; a lattice of
/// period hypotheses (every following peak inside the F0 range, plus an
/// unvoiced hypothesis) scored with REAPER's cost terms; Viterbi search over
/// the lattice; backtrack to epochs and per-period F0, then resampling to a
/// fixed frame grid.
///
/// Deterministic: no randomness, and every reduction runs sequentially in
/// the reference's order, so a given input gives bit-identical output on
/// every run and platform with IEEE float.
public struct EpochTracker: Sendable {
    public struct Configuration: Sendable, Equatable {
        /// Lowest F0 searched (REAPER kMinF0Search).
        public var minimumFrequency: Float = 40
        /// Highest F0 searched (REAPER kMaxF0Search).
        public var maximumFrequency: Float = 500
        /// Cost of the unvoiced hypothesis (REAPER kUnvoicedCost). Higher
        /// values call more of the signal voiced.
        public var unvoicedCost: Float = 0.9
        /// Apply the 80 Hz rumble high-pass first (REAPER kDoHighpass).
        public var highpass: Bool = true
        /// Output frame interval (REAPER kExternalFrameInterval).
        public var hopSeconds: Float = 0.005

        public init() {}
    }

    public struct Result: Sendable, Equatable {
        /// F0 on a grid of `hopSeconds`. Frame i is at time i * hop, which is
        /// REAPER's framing: the value of the epoch nearest that time. The
        /// grid ends 10 ms after the last tracked epoch, as REAPER's does.
        /// `aperiodicity` is 1 - NCCF at the tracked period, clamped to
        /// 0...1: 0 is perfectly periodic.
        public var frames: [YINPitchTracker.Frame]
        /// Glottal closure instants as sample indices, voiced regions only,
        /// ascending. A pulse counts as voiced when it starts or ends a
        /// voiced period (REAPER's pitchmark rule).
        public var epochs: [Int]
    }

    public var configuration: Configuration

    public init(configuration: Configuration = .init()) {
        self.configuration = configuration
    }

    public func track(_ audio: MonoAudio) -> Result {
        // REAPER's Init() preconditions. Too short or nonsensical input has
        // no frames at all rather than made-up ones.
        guard var analysis = makeAnalysis(audio) else { return Result(frames: [], epochs: []) }
        guard analysis.computeFeatures(), analysis.trackEpochs() else {
            // No usable pulses (silence, or noise with no candidate peaks):
            // nothing is voiced. Report that, over the whole signal.
            let hop = Double(configuration.hopSeconds)
            let count = Int((audio.duration / hop).rounded())
            let frames = (0..<count).map { i in
                YINPitchTracker.Frame(time: Double(i) * hop, frequency: nil, aperiodicity: 1)
            }
            return Result(frames: frames, epochs: [])
        }
        return Result(frames: analysis.resampledFrames(), epochs: analysis.voicedEpochs())
    }

    /// Intermediate signals keyed by the extension REAPER gives each one in
    /// its `-d` debug output (pcm, resid, nresid, bprms, onsetp, offsetp,
    /// pvoiced, pvals, bestcorr, f0ap), laid out the same way. Tests use it
    /// to check the port against the C++ bit for bit, stage by stage.
    func diagnostics(_ audio: MonoAudio) -> [String: [Float]] {
        guard var a = makeAnalysis(audio), a.computeFeatures() else { return [:] }
        let tracked = a.trackEpochs()
        var pvals = [Float](repeating: 0, count: a.residual.count)
        var bestcorr: [Float] = []
        for peak in a.peaks {
            pvals[peak.residIndex] = peak.quality
            let row = peak.nccfRow
            bestcorr.append(Float(peak.residIndex) / a.sampleRate)
            bestcorr.append(a.nccf[row][a.nccfPeriods[row][0] - a.firstNCCFLag])
        }
        var result = [
            "pcm": a.signal, "resid": a.residual, "nresid": a.normResidual, "bprms": a.bandpassedRMS,
            "onsetp": a.onsetProbability, "offsetp": a.offsetProbability, "pvoiced": a.voicedProbability,
            "pvals": pvals, "bestcorr": bestcorr,
        ]
        if tracked, a.output.count > 2 {
            result["f0ap"] = a.output.reversed().flatMap { [Float($0.residIndex) / a.sampleRate, $0.f0, $0.nccfValue] }
        }
        return result
    }

    /// Quantise and condition the input as REAPER's main() and Init() do.
    fileprivate func makeAnalysis(_ audio: MonoAudio) -> Analysis? {
        let rate = Float(audio.sampleRate)
        let c = configuration
        guard rate > 6000, Float(audio.samples.count) > rate * 0.05,
              c.minimumFrequency > 0, c.minimumFrequency < c.maximumFrequency, c.hopSeconds > 0
        else { return nil }
        // REAPER reads 16-bit PCM. Quantising the same way keeps the dB
        // floors and the int16 high-pass output meaningful.
        var pcm = [Int16](repeating: 0, count: audio.samples.count)
        for (i, s) in audio.samples.enumerated() {
            let v = (Double(s) * 32768).rounded()
            pcm[i] = v.isNaN ? 0 : Int16(max(-32768, min(32767, v)))
        }
        if c.highpass {
            pcm = ReaperHighpass.apply(pcm, sampleRate: rate, corner: Tuning.cornerFrequency,
                                      duration: Tuning.filterDuration)
        }
        return Analysis(signal: pcm.map(Float.init), sampleRate: rate, configuration: c)
    }
}

/// REAPER's internal parameters (EpochTracker::SetParameters), by name.
enum Tuning {
    static let internalFrameInterval: Float = 0.002
    static let cornerFrequency: Float = 80
    static let filterDuration: Float = 0.05
    static let lpcFrameDuration: Float = 0.02
    static let lpcFrameInterval: Float = 0.01
    static let preemphasis: Float = 0.98
    static let noiseFloor: Float = 70
    static let peakDelay: Float = 0.0004
    static let skewDelay: Float = 0.00015
    static let peakValueWeight: Float = 0.1
    static let peakProminenceWeight: Float = 0.3
    static let peakSkewWeight: Float = 0.1
    static let peakQualityFloor: Float = 0.01
    static let timeSpan: Float = 0.020
    static let levelChangeDenominator: Float = 30
    static let minRMSdB: Float = 20
    static let referenceDuration: Float = 0.02
    static let minFrequencyForRMS: Float = 100
    static let maxFrequencyForRMS: Float = 1000
    static let rmsWindowDuration: Float = 0.025
    static let correlationDuration: Float = 0.0075
    static let correlationThreshold: Float = 0.2
    static let reward: Float = -1.5
    static let periodDeviationWeight: Float = 1.0
    static let peakQualityWeight: Float = 1.3
    static let nccfUnvoicedPeakWeight: Float = 0.9
    static let periodWeight: Float = 0.0002
    static let levelWeight: Float = 0.8
    static let frequencyTransitionWeight: Float = 1.8
    static let voiceTransitionFactor: Float = 1.4
    static let endpointPadding: Float = 0.01
    /// Minimum pulse spacing before a new NCCF is computed (kMinCorrelationStep).
    static let minCorrelationStep: Float = 0.001
    /// Share of residual in the signal the NCCF runs on (kResidFract).
    static let residualFraction: Float = 0.7
    /// Initial "huge" cost in REAPER's searches.
    static let hugeCost: Float = 1.0e30
}

/// |logf(a / b)| for integer periods a and b, memoised. The lattice and the
/// Viterbi search evaluate it millions of times on a few hundred distinct
/// periods. Each entry is computed by the same float division and logf as
/// the uncached path, so results are bit-identical.
private struct LogRatioTable {
    static let limit = 1024
    private var values: [Float]

    init() {
        values = [Float](repeating: .nan, count: Self.limit * Self.limit)
    }

    @inline(__always)
    mutating func absLog(_ a: Int, _ b: Int) -> Float {
        guard a > 0, b > 0, a < Self.limit, b < Self.limit else {
            return abs(log(Float(a) / Float(b)))
        }
        let key = a &* Self.limit &+ b
        let cached = values[key]
        if !cached.isNaN { return cached }
        let value = abs(log(Float(a) / Float(b)))
        values[key] = value
        return value
    }
}

/// One pass of the tracker over one signal: REAPER's EpochTracker state.
private struct Analysis {
    struct Peak {
        var residIndex: Int
        var frameIndex: Int
        var quality: Float
        /// Row in `nccf`/`nccfPeriods`; neighbours within 1 ms share a row,
        /// as the C++ copies the vectors.
        var nccfRow: Int = 0
    }

    struct Candidate {
        var period: Int32 = 0
        var localCost: Float = 0
        var costSum: Float = 0
        var startPeak: Int32 = 0
        var endPeak: Int32 = 0
        var bestPrevious: Int32 = -1
        var closestNCCFPeriod: Int32 = 0
        var voiced: Bool = false
    }

    struct Output {
        var voiced: Bool
        var f0: Float
        var residIndex: Int
        var nccfValue: Float
    }

    let sampleRate: Float
    let configuration: EpochTracker.Configuration
    var signal: [Float]
    var residual: [Float] = []
    var normResidual: [Float] = []
    var bandpassedRMS: [Float] = []
    var onsetProbability: [Float] = []
    var offsetProbability: [Float] = []
    var voicedProbability: [Float] = []
    var featureFrameCount = 0
    var firstNCCFLag = 0
    var nccfLagCount = 0
    var peaks: [Peak] = []
    var nccf: [[Float]] = []
    var nccfPeriods: [[Int]] = []
    var candidates: [Candidate] = []
    var future: [[Int32]] = []
    var past: [[Int32]] = []
    /// Backtracked results, reverse time order like REAPER's output_.
    var output: [Output] = []
    var logRatio = LogRatioTable()

    init(signal: [Float], sampleRate: Float, configuration: EpochTracker.Configuration) {
        self.signal = signal
        self.sampleRate = sampleRate
        self.configuration = configuration
    }

    // MARK: Features (ComputeFeatures)

    mutating func computeFeatures() -> Bool {
        guard let rms = bandpassedRMSSignal(), let resid = lpcResidual() else { return false }
        bandpassedRMS = rms
        residual = resid
        featureFrameCount = bandpassedRMS.count
        let (positive, negative) = symmetry(residual)
        // GCI pulses must be negative going: invert when the residual is
        // skewed positive.
        if positive > negative {
            for i in residual.indices {
                residual[i] = -residual[i]
                signal[i] = -signal[i]
            }
        }
        normResidual = normalizeAmplitude(residual)
        residualPulses()
        pulseCorrelations()
        voiceTransitionFeatures()
        rmsVoicingModulator()
        return true
    }

    /// Hann window of `size` points, REAPER's EpochTracker::Window flavour.
    static func hann(_ size: Int) -> [Float] {
        let arg = Float(2.0 * Double.pi / Double(size))
        return (0..<size).map { i in Float(0.5 - (0.5 * cos((Double(i) + 0.5) * Double(arg)))) }
    }

    func bandpassedRMSSignal() -> [Float]? {
        let step = reaperRoundUp(sampleRate * Tuning.internalFrameInterval)
        let size = reaperRoundUp(sampleRate * Tuning.rmsWindowDuration)
        guard signal.count >= size, step > 0 else { return nil }
        let frameCount = 1 + (signal.count - size) / step
        guard frameCount >= 2 else { return nil }
        var out = [Float](repeating: 0, count: frameCount)
        let fft = ReaperFFT(power: ReaperFFT.power(forWindowSize: size))
        let fftSize = fft.size
        let firstBin = reaperRoundUp(Float(fftSize) * Tuning.minFrequencyForRMS / sampleRate)
        let lastBin = reaperRoundUp(Float(fftSize) * Tuning.maxFrequencyForRMS / sampleRate)
        let window = Self.hann(size)
        var re = [Float](repeating: 0, count: fftSize)
        var im = [Float](repeating: 0, count: fftSize)
        var firstFrame = size / (2 * step)
        if firstFrame * 2 * step < size { firstFrame += 1 }
        guard firstFrame < frameCount else { return nil }
        re.withUnsafeMutableBufferPointer { rp in
            im.withUnsafeMutableBufferPointer { ip in
                guard let r = rp.baseAddress, let m = ip.baseAddress else { return }
                for frame in firstFrame..<frameCount {
                    let offset = (frame - firstFrame) * step
                    for i in 0..<size { r[i] = signal[offset + i] * window[i] }
                    for i in 0..<size { m[i] = 0 }
                    for i in size..<fftSize { r[i] = 0; m[i] = 0 }
                    fft.forward(r, m)
                    let band = ReaperFFT.bandRMS(r, m, first: firstBin, last: lastBin)
                    out[frame] = Float(20.0 * log10(1.0 + Double(band)))
                }
            }
        }
        for frame in 0..<firstFrame { out[frame] = out[firstFrame] }
        return out
    }

    /// LPC inverse-filter residual with coefficients and DC gain interpolated
    /// sample by sample between frames (GetLpcResidual).
    func lpcResidual() -> [Float]? {
        let n = signal.count
        let step = reaperRoundUp(sampleRate * Tuning.lpcFrameInterval)
        let size = reaperRoundUp(sampleRate * Tuning.lpcFrameDuration)
        guard n > size, step > 0 else { return nil }
        var frames = 1 + (n - size) / step
        // A frame needs size + 1 samples (preemphasis).
        if (frames - 1) * step + size <= n {
            frames -= 1
            guard frames > 0 else { return nil }
        }
        var lpc = ReaperLPC()
        let order = ReaperLPC.order(forSampleRate: sampleRate)
        var out = [Float](repeating: 0, count: n)
        var current = [Float](repeating: 0, count: order + 1)
        var next = [Float](repeating: 0, count: order + 1)
        var delta = [Float](repeating: 0, count: order + 1)
        let ok = signal.withUnsafeBufferPointer { sp -> Bool in
            guard let s = sp.baseAddress else { return false }
            guard current.withUnsafeMutableBufferPointer({ cp in
                guard let cb = cp.baseAddress else { return false }
                return lpc.compute(order: order, noiseFloor: Tuning.noiseFloor, size: size, data: s,
                                   preemphasis: Tuning.preemphasis, into: cb)
            }) else { return false }
            var oldGain = dcGain(current)
            var toFilter = size / 2 - order
            var inputAt = 0, outputAt = order, procAt = 0
            for _ in 0..<frames {
                guard next.withUnsafeMutableBufferPointer({ np in
                    guard let nb = np.baseAddress else { return false }
                    return lpc.compute(order: order, noiseFloor: Tuning.noiseFloor, size: size, data: s + inputAt,
                                       preemphasis: Tuning.preemphasis, into: nb)
                }) else { return false }
                let newGain = dcGain(next)
                let deltaGain = (newGain - oldGain) / Float(toFilter)
                for i in 0...order { delta[i] = (next[i] - current[i]) / Float(toFilter) }
                for _ in 0..<toFilter {
                    var sum: Float = 0
                    var mem = procAt
                    var k = order
                    while k > 0 {
                        sum += current[k] * s[mem]
                        current[k] += delta[k]
                        k -= 1
                        mem += 1
                    }
                    sum += s[mem]
                    out[outputAt] = sum / oldGain
                    oldGain += deltaGain
                    procAt += 1
                    outputAt += 1
                }
                inputAt += step
                toFilter = step
            }
            return true
        }
        return ok ? out : nil
    }

    private func dcGain(_ a: [Float]) -> Float {
        var sum: Float = 0
        for v in a { sum += v }
        return sum > 0 ? sum : 1
    }

    /// RMS of positive and of negative deviations from the mean (GetSymmetryStats).
    func symmetry(_ data: [Float]) -> (positive: Float, negative: Float) {
        var total = 0.0
        for v in data { total += Double(v) }
        let mean = Float(total / Double(data.count))
        var pSum = 0.0, nSum = 0.0
        var pCount = 0, nCount = 0
        for v in data {
            // float subtraction, then promotion, as in the C++.
            let d = Double(v - mean)
            if d > 0 { pSum += d * d; pCount += 1 } else if d < 0 { nSum += d * d; nCount += 1 }
        }
        return (Float((pSum / Double(pCount)).squareRoot()), Float((nSum / Double(nCount)).squareRoot()))
    }

    /// Scale by the inverse of a Hann-windowed local RMS, interpolated
    /// between 2 ms frames (NormalizeAmplitude).
    func normalizeAmplitude(_ input: [Float]) -> [Float] {
        let n = input.count
        let refSize = reaperRoundUp(sampleRate * Tuning.referenceDuration)
        let window = Self.hann(refSize)
        var out = [Float](repeating: 0, count: n)
        let step = reaperRoundUp(sampleRate * Tuning.internalFrameInterval)
        let limit = n - refSize
        var frameLimit = refSize / 2
        var dataAt = 0, frameAt = 0
        var oldInvRMS = 0.0
        while frameAt < limit {
            var energy = 1.0
            for i in 0..<refSize {
                let v = Double(window[i] * input[i + frameAt])
                energy += v * v
            }
            let invRMS = (Double(refSize) / energy).squareRoot()
            var deltaInvRMS = 0.0
            if frameAt > 0 {
                deltaInvRMS = (invRMS - oldInvRMS) / Double(step)
            } else {
                oldInvRMS = invRMS
            }
            for _ in 0..<frameLimit {
                out[dataAt] = Float(Double(input[dataAt]) * oldInvRMS)
                oldInvRMS += deltaInvRMS
                dataAt += 1
            }
            frameLimit = step
            frameAt += step
        }
        while dataAt < n {
            out[dataAt] = Float(Double(input[dataAt]) * oldInvRMS)
            dataAt += 1
        }
        return out
    }

    /// Prominent negative peaks of the normalised residual, graded
    /// (GetResidualPulses).
    mutating func residualPulses() {
        let peakOffset = reaperRoundUp(Tuning.peakDelay * sampleRate)
        let skewOffset = reaperRoundUp(Tuning.skewDelay * sampleRate)
        let minPeak: Float = -1
        let r = normResidual
        let limit = r.count - peakOffset
        peaks = []
        guard peakOffset < limit else { return }
        for i in peakOffset..<limit {
            let v = r[i]
            if v > minPeak { continue }
            guard r[i - 1] > v, v <= r[i + 1] else { continue }
            let vmPeak = r[i - peakOffset], vpPeak = r[i + peakOffset]
            if vmPeak < v || vpPeak < v { continue }
            let vmSkew = r[i - skewOffset], vpSkew = r[i + skewOffset]
            let sharp = Float((0.5 * Double(vpPeak + vmPeak)) - Double(v))
            let skew = -(vmSkew - vpSkew)
            let time = Float(i) / sampleRate
            var frame = reaperRoundUp(time / Tuning.internalFrameInterval)
            if frame >= featureFrameCount { frame = featureFrameCount - 1 }
            var quality = (-v * Tuning.peakValueWeight) + (skew * Tuning.peakSkewWeight)
                + (sharp * Tuning.peakProminenceWeight)
            if quality < Tuning.peakQualityFloor { quality = Tuning.peakQualityFloor }
            peaks.append(Peak(residIndex: i, frameIndex: frame, quality: quality))
        }
    }

    /// Local maxima above `threshold`, largest first (FindNccfPeaks). Lags
    /// are indices into `values`.
    static func nccfPeaks(_ values: [Float], threshold: Float) -> [Int] {
        var out: [Int] = []
        var maxValue: Float = 0
        var maxIndex = 1
        var maxOutIndex = 0
        if values.count > 2 {
            for i in 1..<(values.count - 1) {
                let v = values[i]
                if v > threshold, v > values[i - 1], v >= values[i + 1] {
                    if v > maxValue {
                        maxValue = v
                        maxOutIndex = out.count
                        maxIndex = i
                    }
                    out.append(i)
                }
            }
        }
        if out.count > 1, maxOutIndex > 0 {
            out.swapAt(0, maxOutIndex)
        } else if out.isEmpty {
            out.append(maxIndex)
        }
        return out
    }

    /// NCCF of `data` at lags firstLag..<firstLag + count over `size`
    /// samples from `start` (CrossCorrelation). Each lag's inner product is
    /// a sequential float sum, as in the C++; eight lags run side by side in
    /// SIMD lanes, which keeps every lane's operation order unchanged.
    static func crossCorrelation(
        _ data: UnsafePointer<Float>, start: Int, firstLag: Int, count: Int, size: Int
    ) -> [Float] {
        let x = data + start
        var energy: Float = 0
        for i in 0..<size { energy += x[i] * x[i] }
        guard energy != 0 else { return [Float](repeating: 0, count: count) }
        var sums = [Float](repeating: 0, count: count)
        sums.withUnsafeMutableBufferPointer { out in
            var o = 0
            while o + 8 <= count {
                var acc = SIMD8<Float>(repeating: 0)
                let lagBase = x + firstLag + o
                for i in 0..<size {
                    let shifted = UnsafeRawPointer(lagBase + i).loadUnaligned(as: SIMD8<Float>.self)
                    acc = acc + SIMD8<Float>(repeating: x[i]) * shifted
                }
                for l in 0..<8 { out[o + l] = acc[l] }
                o += 8
            }
            while o < count {
                var sum: Float = 0
                let lag = firstLag + o
                for i in 0..<size { sum += x[i] * x[lag + i] }
                out[o] = sum
                o += 1
            }
        }
        var lagEnergy = 0.0
        for i in firstLag..<(firstLag + size) { lagEnergy += Double(x[i] * x[i]) }
        var corr = [Float](repeating: 0, count: count)
        for o in 0..<count {
            let lag = firstLag + o
            if lagEnergy <= 0 { lagEnergy = 1 }
            corr[o] = Float(Double(sums[o]) / (Double(energy) * lagEnergy).squareRoot())
            lagEnergy -= Double(x[lag] * x[lag])
            lagEnergy += Double(x[lag + size] * x[lag + size])
        }
        return corr
    }

    /// NCCF of a residual/signal mixture centred on every pulse
    /// (GetPulseCorrelations).
    mutating func pulseCorrelations() {
        firstNCCFLag = reaperRoundUp(sampleRate / configuration.maximumFrequency)
        let maxLag = reaperRoundUp(sampleRate / configuration.minimumFrequency)
        nccfLagCount = maxLag - firstNCCFLag
        let windowSize = reaperRoundUp(Tuning.correlationDuration * sampleRate)
        let halfWindow = windowSize / 2
        let frameSize = windowSize + maxLag
        let pcmFraction = Float(1.0 - Double(Tuning.residualFraction))
        var mixture = [Float](repeating: 0, count: residual.count)
        for i in residual.indices {
            mixture[i] = (Tuning.residualFraction * residual[i]) + (pcmFraction * signal[i])
        }
        let minStep = reaperRoundUp(sampleRate * Tuning.minCorrelationStep)
        var oldStart = Int(-(2.0 * Double(minStep)))
        nccf = []
        nccfPeriods = []
        let firstLag = firstNCCFLag, lagCount = nccfLagCount
        mixture.withUnsafeBufferPointer { mp in
            guard let m = mp.baseAddress else { return }
            for p in peaks.indices {
                let start = max(0, peaks[p].residIndex - halfWindow)
                let end = start + frameSize
                if end >= mixture.count || start - oldStart < minStep {
                    if p > 0 {
                        peaks[p].nccfRow = peaks[p - 1].nccfRow
                        continue
                    }
                    // The C++ reads peak -1 here (undefined); use an empty NCCF.
                    nccf.append([Float](repeating: 0, count: lagCount))
                    nccfPeriods.append(Self.nccfPeaks(nccf[nccf.count - 1], threshold: Tuning.correlationThreshold)
                        .map { $0 + firstLag })
                    peaks[p].nccfRow = nccf.count - 1
                    continue
                }
                let corr = Self.crossCorrelation(m, start: start, firstLag: firstLag, count: lagCount, size: windowSize)
                nccf.append(corr)
                nccfPeriods.append(Self.nccfPeaks(corr, threshold: Tuning.correlationThreshold).map { $0 + firstLag })
                peaks[p].nccfRow = nccf.count - 1
                oldStart = start
            }
        }
    }

    /// Onset/offset pseudo-probabilities from the slope of the band RMS
    /// (GetVoiceTransitionFeatures).
    mutating func voiceTransitionFeatures() {
        var offset = reaperRoundUp(Float(0.5 * Double(Tuning.timeSpan) / Double(Tuning.internalFrameInterval)))
        if offset <= 0 { offset = 1 }
        let n = featureFrameCount
        onsetProbability = [Float](repeating: 0, count: n)
        offsetProbability = [Float](repeating: 0, count: n)
        if offset < n - offset {
            for frame in offset..<(n - offset) {
                var delta = (bandpassedRMS[frame + offset] - bandpassedRMS[frame - offset]) / Tuning.levelChangeDenominator
                delta = min(1, max(-1, delta))
                onsetProbability[frame] = min(1, max(0, delta))
                offsetProbability[frame] = min(1, max(0, -delta))
            }
        }
        for frame in 0..<min(offset, n) {
            let back = n - 1 - frame
            onsetProbability[frame] = 0; offsetProbability[frame] = 0
            onsetProbability[back] = 0; offsetProbability[back] = 0
        }
    }

    /// Voicing pseudo-probability: band RMS scaled into 0...1 over the
    /// utterance (GetRmsVoicingModulator).
    mutating func rmsVoicingModulator() {
        guard let first = bandpassedRMS.first else { voicedProbability = []; return }
        var minValue = first, maxValue = first
        for v in bandpassedRMS.dropFirst() {
            // The C++ only tests for a new maximum when the value is not a
            // new minimum; kept.
            if v < minValue { minValue = v } else if v > maxValue { maxValue = v }
        }
        if minValue < Tuning.minRMSdB { minValue = Tuning.minRMSdB }
        var range = maxValue - minValue
        if range < 1 { range = 1 }
        voicedProbability = bandpassedRMS.map { max(0, ($0 - minValue) / range) }
    }

    // MARK: Tracking (TrackEpochs)

    mutating func trackEpochs() -> Bool {
        guard !peaks.isEmpty else { return false }
        createPeriodLattice()
        dynamicProgramming()
        return backtrack()
    }

    /// NCCF value at `period` for the hypothesis starting on `peak`, or at
    /// the closest NCCF peak when the period is outside the search range.
    @inline(__always)
    func correlation(peak: Int, period: Int, closest: Int) -> Float {
        let row = nccf[peaks[peak].nccfRow]
        let index = period - firstNCCFLag
        if index >= 0, index < nccfLagCount { return row[index] }
        return row[closest - firstNCCFLag]
    }

    mutating func createPeriodLattice() {
        let lowPeriod = reaperRoundUp(sampleRate / configuration.maximumFrequency)
        let highPeriod = reaperRoundUp(sampleRate / configuration.minimumFrequency)
        let unvoicedCost = configuration.unvoicedCost
        future = Array(repeating: [], count: peaks.count)
        past = Array(repeating: [], count: peaks.count)
        candidates = []
        candidates.reserveCapacity(peaks.count * 8)

        for peak in peaks.indices {
            let frame = peaks[peak].frameIndex
            let residIndex = peaks[peak].residIndex
            let minPeriod = residIndex + lowPeriod
            let maxPeriod = residIndex + highPeriod
            var lowestCost = Tuning.hugeCost
            let periods = nccfPeriods[peaks[peak].nccfRow]
            let row = nccf[peaks[peak].nccfRow]
            let bestNCCFPeriod = periods[0]
            var unvoiced = Candidate()
            unvoiced.startPeak = Int32(peak)
            unvoiced.endPeak = Int32(min(peak + 1, peaks.count - 1))
            var created = 0
            var next = peak + 1
            while next < peaks.count {
                let iperiod = peaks[next].residIndex - residIndex
                if peaks[next].residIndex >= minPeriod {
                    let fperiod = Float(iperiod)
                    var ccPeak = 0
                    var minPeriodDiff = logRatio.absLog(iperiod, bestNCCFPeriod)
                    if periods.count > 1 {
                        for k in 1..<periods.count {
                            let diff = logRatio.absLog(iperiod, periods[k])
                            if diff < minPeriodDiff {
                                minPeriodDiff = diff
                                ccPeak = k
                            }
                        }
                    }
                    let ccIndex = iperiod - firstNCCFLag
                    let ccValue = (ccIndex >= 0 && ccIndex < nccfLagCount)
                        ? row[ccIndex] : row[periods[ccPeak] - firstNCCFLag]
                    let perDevCost = Tuning.periodDeviationWeight * minPeriodDiff
                    var levelCost = Float(Double(Tuning.levelWeight) * (1.0 - Double(voicedProbability[frame])))
                    let periodCost = fperiod * Tuning.periodWeight
                    let peakQualityCost = Tuning.peakQualityWeight / (peaks[next].quality + peaks[peak].quality)
                    // (1.0 - cc) is a double in the C++, so the whole sum is.
                    var sum = 1.0 - Double(ccValue)
                    sum += Double(perDevCost)
                    sum += Double(peakQualityCost)
                    sum += Double(levelCost)
                    sum += Double(periodCost)
                    sum += Double(Tuning.reward)
                    let localCost = Float(sum)
                    if localCost < lowestCost {
                        lowestCost = localCost
                        // The best voiced period, rescored as unvoiced.
                        unvoiced.period = Int32(iperiod)
                        levelCost = Tuning.levelWeight * voicedProbability[frame]
                        unvoiced.localCost = (Tuning.nccfUnvoicedPeakWeight * ccValue) + levelCost
                            + unvoicedCost + Tuning.reward
                        unvoiced.endPeak = Int32(next)
                        unvoiced.closestNCCFPeriod = Int32(periods[ccPeak])
                    }
                    var voiced = Candidate()
                    voiced.voiced = true
                    voiced.period = Int32(iperiod)
                    voiced.localCost = localCost
                    voiced.startPeak = Int32(peak)
                    voiced.endPeak = Int32(next)
                    voiced.closestNCCFPeriod = Int32(periods[ccPeak])
                    let id = Int32(candidates.count)
                    candidates.append(voiced)
                    future[peak].append(id)
                    past[next].append(id)
                    created += 1
                    // Stop only after at least one candidate, even past the
                    // nominal maximum period.
                    if peaks[next].residIndex >= maxPeriod { break }
                }
                next += 1
            }
            if created > 0 {
                let id = Int32(candidates.count)
                candidates.append(unvoiced)
                future[peak].append(id)
                past[Int(unvoiced.endPeak)].append(id)
            }

            if past[peak].isEmpty {
                // An origin: no period can end here.
                for id in future[peak] {
                    candidates[Int(id)].costSum = candidates[Int(id)].localCost
                    candidates[Int(id)].bestPrevious = -1
                }
            } else {
                // Guarantee an unvoiced hypothesis ends here: clone the best
                // voiced one and score it as unvoiced.
                var foundUnvoiced = false
                var lowest = candidates[Int(past[peak][0])].localCost
                var lowestIndex = 0
                for (k, id) in past[peak].enumerated() {
                    let cand = candidates[Int(id)]
                    if !cand.voiced {
                        foundUnvoiced = true
                    } else if cand.localCost < lowest {
                        lowestIndex = k
                        lowest = cand.localCost
                    }
                }
                if !foundUnvoiced {
                    let best = candidates[Int(past[peak][lowestIndex])]
                    let start = Int(best.startPeak)
                    var clone = Candidate()
                    clone.startPeak = best.startPeak
                    clone.endPeak = Int32(peak)
                    clone.period = best.period
                    clone.closestNCCFPeriod = best.closestNCCFPeriod
                    let levelCost = Tuning.levelWeight * voicedProbability[peaks[start].frameIndex]
                    let cc = correlation(peak: start, period: Int(clone.period), closest: Int(clone.closestNCCFPeriod))
                    clone.localCost = (Tuning.nccfUnvoicedPeakWeight * cc) + levelCost + unvoicedCost + Tuning.reward
                    let id = Int32(candidates.count)
                    candidates.append(clone)
                    future[start].append(id)
                    past[peak].append(id)
                }
            }
        }
    }

    mutating func dynamicProgramming() {
        var logRatio = self.logRatio
        defer { self.logRatio = logRatio }
        candidates.withUnsafeMutableBufferPointer { cands in
            for peak in peaks.indices {
                let pastIDs = past[peak]
                if pastIDs.isEmpty { continue }
                let frame = peaks[peak].frameIndex
                let onsetCost = Float(Double(Tuning.voiceTransitionFactor) * (1.0 - Double(onsetProbability[frame])))
                let offsetCost = Float(Double(Tuning.voiceTransitionFactor) * (1.0 - Double(offsetProbability[frame])))
                for fid in future[peak] {
                    let forward = cands[Int(fid)]
                    let forwardPeriod = Int(forward.period)
                    var minCost = Tuning.hugeCost
                    var minIndex = 0
                    for (k, pid) in pastIDs.enumerated() {
                        let previous = cands[Int(pid)]
                        let sumCost: Float
                        switch (forward.voiced, previous.voiced) {
                        case (true, true):
                            let transition = Tuning.frequencyTransitionWeight
                                * logRatio.absLog(forwardPeriod, Int(previous.period))
                            sumCost = transition + previous.costSum
                        case (true, false):
                            sumCost = previous.costSum + onsetCost
                        case (false, true):
                            sumCost = previous.costSum + offsetCost
                        case (false, false):
                            sumCost = previous.costSum
                        }
                        if sumCost < minCost {
                            minCost = sumCost
                            minIndex = k
                        }
                    }
                    cands[Int(fid)].costSum = forward.localCost + minCost
                    cands[Int(fid)].bestPrevious = Int32(minIndex)
                }
            }
        }
    }

    mutating func backtrack() -> Bool {
        var minCost = Tuning.hugeCost
        var minIndex = 0
        var end = 0
        var peak = peaks.count - 1
        while peak > 0 {
            if past[peak].count > 1 {
                for (k, id) in past[peak].enumerated() where candidates[Int(id)].costSum < minCost {
                    minCost = candidates[Int(id)].costSum
                    minIndex = k
                }
                end = peak
                break
            }
            peak -= 1
        }
        guard end > 0 else { return false }
        output = []
        while true {
            let cand = candidates[Int(past[end][minIndex])]
            let start = Int(cand.startPeak)
            let f0: Float = cand.voiced ? sampleRate / Float(cand.closestNCCFPeriod) : 0
            let value = correlation(peak: start, period: Int(cand.period), closest: Int(cand.closestNCCFPeriod))
            output.append(Output(voiced: cand.voiced, f0: f0, residIndex: peaks[start].residIndex, nccfValue: value))
            if cand.bestPrevious < 0 { break }
            minIndex = Int(cand.bestPrevious)
            end = start
        }
        return true
    }

    // MARK: Output

    /// Per-period results resampled to the frame grid, nearest epoch
    /// (ResampleAndReturnResults).
    func resampledFrames() -> [YINPitchTracker.Frame] {
        guard let lastOutput = output.first, let firstOutput = output.last else { return [] }
        let interval = configuration.hopSeconds
        let lastTime = (Float(lastOutput.residIndex) / sampleRate) + Tuning.endpointPadding
        let count = reaperRoundUp(lastTime / interval)
        guard count > 0 else { return [] }
        var f0 = [Float](repeating: 0, count: count)
        var corr = [Float](repeating: 0, count: count)
        var previousFrame = 0
        var previousF0 = firstOutput.f0
        var previousCorr = firstOutput.nccfValue
        for item in output.reversed() {
            let frame = min(count - 1, reaperRoundUp(Float(item.residIndex) / (sampleRate * interval)))
            f0[frame] = item.f0
            corr[frame] = item.nccfValue
            if frame - previousFrame > 1 {
                for fr in (previousFrame + 1)..<frame {
                    f0[fr] = previousF0
                    corr[fr] = previousCorr
                }
            }
            previousFrame = frame
            previousCorr = item.nccfValue
            previousF0 = item.f0
        }
        for frame in previousFrame..<count {
            f0[frame] = previousF0
            corr[frame] = previousCorr
        }
        return (0..<count).map { i in
            YINPitchTracker.Frame(
                time: Double(i) * Double(interval),
                frequency: f0[i] > 0 ? Double(f0[i]) : nil,
                aperiodicity: min(1, max(0, 1 - corr[i])))
        }
    }

    /// Voiced pulses in time order, as GetFilledEpochs marks them. Its
    /// comment says both ends of a voiced period count, but its unvoiced
    /// fill loop runs in the same iteration and swallows the pulse that
    /// closes each voiced run, so that pulse is not marked. The control flow
    /// is kept literally so the epochs match REAPER's pitchmark output.
    func voicedEpochs() -> [Int] {
        var epochs: [Int] = []
        let finalTime = Float(normResidual.count) / sampleRate
        let limit = output.count - 1
        var i = limit
        while i >= 0 {
            let start = i
            var time = Float(output[i].residIndex) / sampleRate
            if output[i].voiced || (i < limit && output[i + 1].voiced) {
                epochs.append(output[i].residIndex)
                i -= 1
            }
            if i == limit { time = 0 }
            if i > 0, !output[i].voiced, time < finalTime {
                // Skip the unvoiced run (REAPER fills it with 10 ms marks).
                while i > 0, !output[i].voiced { i -= 1 }
            }
            if i == start { i -= 1 }
        }
        return epochs
    }
}
