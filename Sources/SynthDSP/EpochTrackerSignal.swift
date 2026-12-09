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
// This file is a Swift port, with modifications, of epoch_tracker/fft.cc,
// epoch_tracker/fd_filter.cc and epoch_tracker/lpc_analyzer.cc from REAPER
// (https://github.com/google/REAPER) by David Talkin. Modifications: only the
// code paths EpochTracker uses are kept (no rate conversion, no EQ filters,
// no streaming I/O), and the streaming overlap-add filter is restated as one
// pass over globally aligned blocks, which performs the same float operations
// in the same order.
//
// Arithmetic note: the C++ mixes float and double, and the promotions decide
// the low bits of every result. Each expression below spells out the
// promotion the C++ performs, so the port tracks the reference bit for bit
// when the reference is built without floating-point contraction.

import Foundation

/// REAPER's radix-2 FFT (fft.cc). Kept instead of vDSP because its rounding
/// feeds the high-pass filter and the band-limited RMS, and matching the
/// reference means matching its butterflies.
struct ReaperFFT {
    let size: Int
    let power: Int
    private let sine: [Float]
    private let cosine: [Float]
    private let kbase: Int

    init(power: Int) {
        self.power = power
        size = 1 << power
        let half = size / 2
        let scale = Double.pi * 2.0 / Double(size)
        var s = [Float](repeating: 0, count: half)
        var c = [Float](repeating: 0, count: half)
        for m in 0..<half {
            let arg = scale * Double(m)
            s[m] = Float(sin(arg))
            c[m] = Float(cos(arg))
        }
        sine = s
        cosine = c
        kbase = (half * 2) / size
    }

    /// Smallest power of two (at least 2^1) holding `size` points.
    static func power(forWindowSize size: Int) -> Int {
        var p = 1
        while (1 << p) < size { p += 1 }
        return p
    }

    func forward(_ x: UnsafeMutablePointer<Float>, _ y: UnsafeMutablePointer<Float>) {
        transform(x, y, inverse: false)
    }

    /// Unscaled inverse, like the C++: the caller divides by `size`.
    func inverse(_ x: UnsafeMutablePointer<Float>, _ y: UnsafeMutablePointer<Float>) {
        transform(x, y, inverse: true)
    }

    private func transform(_ x: UnsafeMutablePointer<Float>, _ y: UnsafeMutablePointer<Float>, inverse: Bool) {
        sine.withUnsafeBufferPointer { sine in
            cosine.withUnsafeBufferPointer { cosine in
                var k = kbase
                var lmx = size
                for _ in 0..<power {
                    let lix = lmx
                    lmx /= 2
                    let lixnp = size - lix
                    var i = 0
                    for lm in 0..<lmx {
                        let c = cosine[i]
                        let s = inverse ? -sine[i] : sine[i]
                        let li = lixnp + lm
                        var j1 = lm, j2 = lm + lmx
                        while j1 <= li {
                            let t1 = x[j1] - x[j2]
                            let t2 = y[j1] - y[j2]
                            x[j1] += x[j2]
                            y[j1] += y[j2]
                            x[j2] = (c * t1) + (s * t2)
                            y[j2] = (c * t2) - (s * t1)
                            j1 += lix
                            j2 += lix
                        }
                        i += k
                    }
                    k *= 2
                }
                // Bit reversal.
                var j = 1
                let nv2 = size / 2
                for i in 1..<size {
                    if j < i {
                        let jm = j - 1, im = i - 1
                        let t1 = x[jm], t2 = y[jm]
                        x[jm] = x[im]; y[jm] = y[im]
                        x[im] = t1; y[im] = t2
                    }
                    var kk = nv2
                    while j > kk {
                        j -= kk
                        kk /= 2
                    }
                    j += kk
                }
            }
        }
    }

    /// RMS of the spectrum over bins first...last (fft.cc get_band_rms).
    static func bandRMS(_ x: UnsafePointer<Float>, _ y: UnsafePointer<Float>, first: Int, last: Int) -> Float {
        var sum = 0.0
        for i in first...last {
            sum += Double((x[i] * x[i]) + (y[i] * y[i]))
        }
        return Float((sum / Double(last - first + 1)).squareRoot())
    }
}

/// C++ `static_cast<int32_t>(val + 0.5)` on a float: round half up for the
/// non-negative values REAPER feeds it.
@inline(__always)
func reaperRoundUp(_ value: Float) -> Int {
    Int(value + 0.5)
}

/// REAPER's zero-phase linear FIR high-pass (fd_filter.cc), int16 in and out.
enum ReaperHighpass {
    static func apply(_ input: [Int16], sampleRate: Float, corner: Float, duration: Float) -> [Int16] {
        let n = input.count
        guard n > 0 else { return [] }
        let beta = corner / sampleRate
        var coefficientCount = Int(sampleRate * duration) | 1
        var half = [Float](repeating: 0, count: 1 + coefficientCount / 2)
        makeLinearFIR(cutoff: beta, count: &coefficientCount, into: &half)
        let taps = mirrorInverted(half, count: coefficientCount)
        let halfTaps = coefficientCount / 2

        var fftSize = 128, power = 7
        while coefficientCount << 1 > fftSize {
            fftSize *= 2
            power += 1
        }
        let fft = ReaperFFT(power: power)
        let halfFFT = fftSize / 2

        // Filter spectrum. The C++ zeroing loop starts at halfTaps, so it
        // clears the outermost positive tap it has just written: kept.
        let ftscale = Float(1.0 / Double(fftSize))
        var xf = [Float](repeating: 0, count: fftSize)
        var yf = [Float](repeating: 0, count: fftSize)
        for i in 0...halfTaps { xf[i] = ftscale * taps[i + halfTaps] }
        for i in (halfTaps + 1)..<coefficientCount {
            xf[fftSize - coefficientCount + i] = ftscale * taps[i - halfTaps - 1]
        }
        for i in halfTaps..<(fftSize - halfTaps) { xf[i] = 0; yf[i] = 0 }
        xf.withUnsafeMutableBufferPointer { xp in
            yf.withUnsafeMutableBufferPointer { yp in
                guard let xb = xp.baseAddress, let yb = yp.baseAddress else { return }
                fft.forward(xb, yb)
            }
        }

        // Overlap-add over blocks of fftSize input samples aligned to the
        // signal start. Each block's halves go through one complex FFT as the
        // real and imaginary parts, exactly as FilterBuffer pairs them.
        let blocks = (n + fftSize - 1) / fftSize
        var delayed = [Float](repeating: 0, count: blocks * fftSize + halfFFT + fftSize)
        var x = [Float](repeating: 0, count: fftSize)
        var y = [Float](repeating: 0, count: fftSize)
        input.withUnsafeBufferPointer { src in
            xf.withUnsafeBufferPointer { xf in
                delayed.withUnsafeMutableBufferPointer { d in
                    x.withUnsafeMutableBufferPointer { xp in
                        y.withUnsafeMutableBufferPointer { yp in
                            guard let xb = xp.baseAddress, let yb = yp.baseAddress else { return }
                            for block in 0..<blocks {
                                let base = block * fftSize
                                for j in 0..<halfFFT {
                                    let a = base + j, b = base + halfFFT + j
                                    xb[j] = a < n ? Float(src[a]) : 0
                                    yb[j] = b < n ? Float(src[b]) : 0
                                }
                                for j in halfFFT..<fftSize { xb[j] = 0; yb[j] = 0 }
                                fft.forward(xb, yb)
                                for j in 0..<fftSize {
                                    let r = xf[j]
                                    xb[j] = xb[j] * r
                                    yb[j] = r * yb[j]
                                }
                                fft.inverse(xb, yb)
                                overlapAdd(xb, into: d, at: base, fftSize: fftSize, halfTaps: halfTaps)
                                overlapAdd(yb, into: d, at: base + halfFFT, fftSize: fftSize, halfTaps: halfTaps)
                            }
                        }
                    }
                }
            }
        }

        var output = [Int16](repeating: 0, count: n)
        for t in 0..<n {
            var v = delayed[t + halfTaps]
            if v > 32767 { v = 32767 }
            if v < -32768 { v = -32768 }
            output[t] = Int16(v > 0 ? 0.5 + v : v - 0.5)
        }
        return output
    }

    @inline(__always)
    private static func overlapAdd(
        _ v: UnsafeMutablePointer<Float>, into d: UnsafeMutableBufferPointer<Float>,
        at q: Int, fftSize: Int, halfTaps: Int
    ) {
        var o = q
        for j in (fftSize - halfTaps)..<fftSize { d[o] += v[j]; o += 1 }
        for j in 0..<halfTaps { d[o] += v[j]; o += 1 }
        for j in halfTaps..<(fftSize - halfTaps) { d[o] = v[j]; o += 1 }
    }

    /// Hann-windowed sinc, one side (fd_filter.cc MakeLinearFir).
    private static func makeLinearFIR(cutoff fc: Float, count nf: inout Int, into coef: inout [Float]) {
        if nf % 2 != 1 { nf += 1 }
        let n = (nf + 1) / 2
        let twopi = Double.pi * 2.0
        coef[0] = Float(2.0 * Double(fc))
        let c = Double.pi
        var fn = twopi * Double(fc)
        for i in 1..<n {
            coef[i] = Float(sin(Double(i) * fn) / (c * Double(i)))
        }
        fn = twopi / Double(nf)
        for i in 0..<n {
            coef[n - i - 1] = Float(Double(coef[n - i - 1]) * (0.5 - (0.5 * cos(fn * (Double(i) + 0.5)))))
        }
    }

    /// Full symmetric high-pass taps from the low-pass half (MirrorFilter
    /// with invert = true): negate, and set the centre so the taps sum to 0.
    private static func mirrorInverted(_ fc: [Float], count: Int) -> [Float] {
        var taps = [Float](repeating: 0, count: count)
        let half = count / 2
        var integral: Float = 0
        var front = 0, back = count - 1
        var source = half
        for _ in 0..<half {
            let sum = fc[source]
            source -= 1
            integral += sum
            taps[front] = -sum
            taps[back] = -sum
            front += 1
            back -= 1
        }
        integral *= 2
        integral += fc[0]
        taps[back] = integral - fc[0]
        return taps
    }
}

/// The parts of REAPER's LpcAnalyzer (lpc_analyzer.cc) that ComputeLpc uses.
struct ReaperLPC {
    static let maxOrder = 100
    private var window: [Float] = []

    static func order(forSampleRate rate: Float) -> Int {
        Int(2.5 + (Double(rate) / 1000.0))
    }

    /// Predictor coefficients a[0...order] (a[0] = 1) for `size` samples at
    /// `data`, which must hold size + 1 samples when preemphasis is non-zero.
    /// Returns nil only for an invalid order or size.
    mutating func compute(
        order: Int, noiseFloor: Float, size: Int, data: UnsafePointer<Float>,
        preemphasis: Float, into a: UnsafeMutablePointer<Float>
    ) -> Bool {
        guard size > 0, order <= Self.maxOrder else { return false }
        if window.count != size {
            let arg = Double.pi * 2.0 / Double(size)
            window = (0..<size).map { i in Float(0.5 - 0.5 * cos((0.5 + Double(i)) * arg)) }
        }
        var windowed = [Float](repeating: 0, count: size)
        if preemphasis != 0 {
            for i in 0..<size { windowed[i] = window[i] * (data[i + 1] - (preemphasis * data[i])) }
        } else {
            for i in 0..<size { windowed[i] = window[i] * data[i] }
        }
        var r = [Float](repeating: 0, count: order + 1)
        // Autoc.
        var sum0: Float = 0
        for v in windowed { sum0 += v * v }
        r[0] = 1
        if sum0 != 0 {
            sum0 = 1.0 / sum0
            for i in 1...order {
                var sum: Float = 0
                for j in 0..<(size - i) { sum += windowed[j] * windowed[j + i] }
                r[i] = sum * sum0
            }
        }
        if noiseFloor > 1.0 {
            let factor = Float(1.0 / (1.0 + exp((-Double(noiseFloor) / 20.0) * log(10.0))))
            for i in 1...order { r[i] = factor * r[i] }
        }
        durbin(r, order: order, into: a + 1)
        a[0] = 1
        return true
    }

    /// Durbin's recursion; the predictor goes to a[0..<order].
    private func durbin(_ r: [Float], order p: Int, into a: UnsafeMutablePointer<Float>) {
        var k = [Float](repeating: 0, count: p)
        var b = [Float](repeating: 0, count: p)
        var e = r[0]
        k[0] = -r[1] / e
        a[0] = k[0]
        e = Float(Double(e) * (1.0 - Double(k[0] * k[0])))
        if p < 2 { return }
        for i in 1..<p {
            var s: Float = 0
            for j in 0..<i { s -= a[j] * r[i - j] }
            k[i] = (s - r[i + 1]) / e
            a[i] = k[i]
            for j in 0...i { b[j] = a[j] }
            for j in 0..<i { a[j] += k[i] * b[i - j - 1] }
            e = Float(Double(e) * (1.0 - Double(k[i] * k[i])))
        }
    }
}
