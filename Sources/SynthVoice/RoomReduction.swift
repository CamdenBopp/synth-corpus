import Accelerate
import Foundation

extension Synthesizer {
    /// Preset 9 requires a matching preprocessed pool. Keep the original
    /// available so switching back to an earlier preset is lossless.
    @discardableResult
    public mutating func useDrySettings() -> Bool {
        guard let dryPool, dryPool.count == selector.database.pool.count,
              selector.database.sampleRate == 22050, useRefinedSettings() else { return false }
        dryEnabled = true
        return true
    }

    /// Preset 10 adds a selective low-mid pass to the same dry voice.
    @discardableResult
    public mutating func useFocusedSettings() -> Bool {
        guard useDrySettings() else { return false }
        focusDecay = true
        return true
    }
}

/// Suppress spectral energy predicted by the preceding speech. This runs
/// on the joined waveform, before any speaking-rate change.
enum RoomReduction {
    private static let size = 512, hop = 96, bins = 257
    private static let window = (0..<size).map {
        Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(size)))
    }

    // Half-sample symmetric extension, including both endpoints.
    private static func reflect(_ i: Int, _ count: Int) -> Int {
        if i >= 0 && i < count { return i }
        let n = (i % (2 * count) + 2 * count) % (2 * count)
        return n < count ? n : 2 * count - 1 - n
    }

    private static func kernel(_ sigma: Double) -> [Float] {
        let radius = Int((4 * sigma).rounded())
        let weights = (-radius...radius).map { exp(-0.5 * pow(Double($0) / sigma, 2)) }
        let sum = weights.reduce(0, +)
        return weights.map { Float($0 / sum) }
    }

    private static func smooth(_ grid: inout [Float], frequency: Double, time: Double) {
        let rows = grid.count / bins
        let f = kernel(frequency), t = kernel(time)
        var temp = [Float](repeating: 0, count: grid.count)
        for k in f.indices {
            let shift = k - f.count / 2
            for b in 0..<bins {
                let source = reflect(b + shift, bins)
                for row in 0..<rows {
                    temp[row*bins+b] += f[k] * grid[row*bins+source]
                }
            }
        }
        for row in 0..<rows {
            for k in t.indices {
                let start = reflect(row + k - t.count/2, rows) * bins
                for b in 0..<bins {
                    let value = t[k] * temp[start+b]
                    if k == 0 { grid[row*bins+b] = value }
                    else { grid[row*bins+b] += value }
                }
            }
        }
    }

    // Give extra weight to a fading band only when both the short and
    // longer histories support it. Current spectral peaks and attacks
    // get less attenuation. Neither estimate measures a room directly.
    private static func smoothStep(_ x: Float) -> Float {
        let t = min(1, max(0, x))
        return t*t*(3-2*t)
    }

    // This preset only accepts 22.05 kHz bundles. Taper around a
    // 350–1300 Hz plateau and leave bass and upper consonants alone.
    private static let extraBands: [Float] = (0..<bins).map { b in
        let hz = Float(b) * 22050 / Float(size)
        return smoothStep((hz-145)/205) * smoothStep((2400-hz)/1100)
    }

    private static func refine(_ mask: inout [Float], power: [Float]) {
        let frames = mask.count / bins
        guard frames > 10 else {
            for i in mask.indices { mask[i] = 1 - 0.76 * mask[i] }
            return
        }
        var extra = [Float](repeating: 0, count: mask.count)
        var history = [Float](repeating: 0, count: bins)
        for t in 10..<frames {
            for b in 2..<(bins-2) where extraBands[b] > 0 {
                let i = t*bins+b
                history[b] = 0.135*power[i-10*bins] + 0.865*history[b]
                guard mask[i] > 0.16 else { continue }
                let p = power[i]
                let ratio = history[b] / (history[b]+p+1e-12)
                guard ratio > 0.55 else { continue }
                let evidence = smoothStep((mask[i]-0.16)/0.53) * smoothStep((ratio-0.55)/0.38)
                let peak = max(p, power[i-1], power[i-2], power[i+1], power[i+2])
                let ridge = smoothStep((p/(peak+1e-12)-0.4)/0.6)
                let ahead = power[min(t+2, frames-1)*bins+b]
                let attack = smoothStep((ahead/(p+1e-11)-1.15)/1.6)
                extra[i] = evidence * (1-0.68*ridge) * (1-attack)
            }
        }
        smooth(&extra, frequency: 0.94, time: 1.25)
        for i in mask.indices {
            let gain = 1 - 0.76*mask[i]
            mask[i] = gain * (1 - 0.21*extraBands[i % bins]*extra[i])
        }
    }

    static func apply(_ x: inout [Float], focused: Bool = false) {
        guard x.count >= size, let setup = vDSP_create_fftsetup(9, FFTRadix(kFFTRadix2)) else { return }
        defer { vDSP_destroy_fftsetup(setup) }
        let frames = 1 + (x.count + hop - 1) / hop
        var out = [Float](repeating: 0, count: x.count)
        var norm = out
        var real = [Float](repeating: 0, count: size)
        var imag = real
        func transform(_ direction: FFTDirection) {
            real.withUnsafeMutableBufferPointer { re in
                imag.withUnsafeMutableBufferPointer { im in
                    var split = DSPSplitComplex(realp: re.baseAddress!, imagp: im.baseAddress!)
                    vDSP_fft_zip(setup, &split, 1, 9, direction)
                }
            }
        }
        func analyze(_ frame: Int) {
            let start = frame * hop - size / 2
            for k in 0..<size {
                real[k] = x.indices.contains(start+k) ? x[start+k] * window[k] : 0
                imag[k] = 0
            }
            transform(FFTDirection(FFT_FORWARD))
        }
        // Bound spectral scratch memory on long requests. Recompute the
        // preceding 96 frames so the exponential history settles at each block.
        for first in stride(from: 0, to: frames, by: 256) {
            let last = min(frames, first+256)
            let lo = max(0, first-96), hi = min(frames, last+12)
            var grid = [Float](repeating: 0, count: (hi-lo)*bins)
            for frame in lo..<hi {
                analyze(frame)
                for b in 0..<bins {
                    grid[(frame-lo)*bins+b] = (real[b]*real[b] + imag[b]*imag[b]) / 65536
                }
            }
            smooth(&grid, frequency: 1.1, time: 0.9)
            let power = focused ? grid : []
            var history = [Float](repeating: 0, count: bins * 6)
            for t in 0..<(hi-lo) {
                for b in 0..<bins {
                    let p = grid[t*bins+b]
                    let late = 0.16 * history[((t+1)%6)*bins+b]
                    history[(t%6)*bins+b] = 0.26*p + 0.74*history[((t+5)%6)*bins+b]
                    grid[t*bins+b] = late / (p + late + 1e-12)
                }
            }
            smooth(&grid, frequency: 1.25, time: 1.2)
            if focused {
                refine(&grid, power: power)
            } else {
                for i in grid.indices { grid[i] = 1 - 0.76 * grid[i] }
            }
            for frame in first..<last {
                analyze(frame)
                for k in 0..<size {
                    let gain = grid[(frame-lo)*bins + min(k, size-k)]
                    real[k] *= gain
                    imag[k] *= gain
                }
                transform(FFTDirection(FFT_INVERSE))
                let start = frame*hop - size/2
                for k in 0..<size where out.indices.contains(start+k) {
                    out[start+k] += real[k] * window[k] / Float(size)
                    norm[start+k] += window[k] * window[k]
                }
            }
        }
        var before = 0.0, after = 0.0, peak: Float = 0
        for i in out.indices {
            out[i] /= norm[i]
            peak = max(peak, abs(out[i]))
            before += Double(x[i]) * Double(x[i])
            after += Double(out[i]) * Double(out[i])
        }
        guard after > 0, after.isFinite, peak > 0 else { return }
        let gain = min(1 / peak, Float(sqrt(before / after)))
        for i in out.indices { x[i] = out[i] * gain }
    }
}
