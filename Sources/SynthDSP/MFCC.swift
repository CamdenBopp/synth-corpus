import Accelerate
import Foundation

/// Mel-frequency cepstral coefficients with deltas: the spectral features the
/// aligner models and the join cost compares.
///
/// Standard HTK-style recipe: pre-emphasis, Hamming window, power spectrum,
/// triangular mel filterbank, log, DCT-II, then first and second differences.
public final class MFCCExtractor: @unchecked Sendable {
    public struct Configuration: Sendable, Equatable {
        public var sampleRate: Double
        /// 25 ms analysis window and 10 ms hop: the usual ASR framing.
        public var windowSeconds: Double = 0.025
        public var hopSeconds: Double = 0.010
        public var preEmphasis: Float = 0.97
        public var melBands = 26
        public var cepstra = 13
        public var lowFrequency: Double = 20
        /// Mel filters stop below Nyquist to skip the MP3 cutoff region.
        public var highFrequency: Double = 7_600
        /// Regression half-width for deltas (HTK's DELTAWINDOW).
        public var deltaWindow = 2
        /// Floor on filterbank energy before the log, so silence stays finite.
        public var energyFloor: Float = 1e-10

        public init(sampleRate: Double) { self.sampleRate = sampleRate }

        public var windowLength: Int { Int((windowSeconds * sampleRate).rounded()) }
        public var hop: Int { Int((hopSeconds * sampleRate).rounded()) }
        public var featureCount: Int { cepstra * 3 }
    }

    public let configuration: Configuration
    let fftLength: Int
    let log2n: vDSP_Length
    let setup: FFTSetup
    let window: [Float]
    /// melBands x (fftLength/2 + 1), row-major.
    let filterbank: [Float]
    /// cepstra x melBands, row-major, orthonormal DCT-II.
    let dct: [Float]

    public init?(configuration: Configuration) {
        self.configuration = configuration
        var length = 1
        while length < configuration.windowLength { length <<= 1 }
        fftLength = length
        log2n = vDSP_Length(length.trailingZeroBitCount)
        guard let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else { return nil }
        self.setup = setup
        window = vDSP.window(ofType: Float.self, usingSequence: .hamming, count: configuration.windowLength, isHalfWindow: false)
        filterbank = Self.makeFilterbank(configuration, fftLength: length)
        dct = Self.makeDCT(bands: configuration.melBands, cepstra: configuration.cepstra)
    }

    deinit { vDSP_destroy_fftsetup(setup) }

    static func hzToMel(_ f: Double) -> Double { 2595 * log10(1 + f / 700) }
    static func melToHz(_ m: Double) -> Double { 700 * (pow(10, m / 2595) - 1) }

    static func makeFilterbank(_ c: Configuration, fftLength: Int) -> [Float] {
        let bins = fftLength / 2 + 1
        let lowMel = hzToMel(c.lowFrequency), highMel = hzToMel(min(c.highFrequency, c.sampleRate / 2))
        let edges = (0...(c.melBands + 1)).map { melToHz(lowMel + (highMel - lowMel) * Double($0) / Double(c.melBands + 1)) }
        var bank = [Float](repeating: 0, count: c.melBands * bins)
        for band in 0..<c.melBands {
            let left = edges[band], center = edges[band + 1], right = edges[band + 2]
            for bin in 0..<bins {
                let f = Double(bin) * c.sampleRate / Double(fftLength)
                let weight = f < left || f > right ? 0 : (f <= center ? (f - left) / (center - left) : (right - f) / (right - center))
                bank[band * bins + bin] = Float(max(0, weight))
            }
        }
        return bank
    }

    static func makeDCT(bands: Int, cepstra: Int) -> [Float] {
        var matrix = [Float](repeating: 0, count: cepstra * bands)
        for k in 0..<cepstra {
            let scale = k == 0 ? sqrt(1 / Double(bands)) : sqrt(2 / Double(bands))
            for n in 0..<bands {
                matrix[k * bands + n] = Float(scale * cos(Double.pi * Double(k) * (Double(n) + 0.5) / Double(bands)))
            }
        }
        return matrix
    }

    /// Power spectrum |X[k]|^2 for k in 0...N/2 of one windowed frame,
    /// zero-padded to the FFT length.
    func powerSpectrum(_ frame: [Float]) -> [Float] {
        let half = fftLength / 2
        var padded = frame + [Float](repeating: 0, count: fftLength - frame.count)
        var real = [Float](repeating: 0, count: half), imag = [Float](repeating: 0, count: half)
        var power = [Float](repeating: 0, count: half + 1)
        real.withUnsafeMutableBufferPointer { r in
            imag.withUnsafeMutableBufferPointer { i in
                var split = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                padded.withUnsafeMutableBytes { raw in
                    vDSP_ctoz(raw.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(half))
                }
                vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                // zrip output is 2x the DFT; DC and Nyquist share element 0.
                power[0] = (r[0] / 2) * (r[0] / 2)
                power[half] = (i[0] / 2) * (i[0] / 2)
                for k in 1..<half {
                    let re = r[k] / 2, im = i[k] / 2
                    power[k] = re * re + im * im
                }
            }
        }
        return power
    }

    /// Frame count for a signal of `sampleCount` samples. Frames start at
    /// multiples of the hop; the last frame is zero-padded.
    public func frameCount(sampleCount: Int) -> Int {
        sampleCount <= 0 ? 0 : (sampleCount - 1) / configuration.hop + 1
    }

    /// Features, frame-major: `frameCount * featureCount` values
    /// (static cepstra, then deltas, then delta-deltas).
    public func features(_ audio: MonoAudio) -> [Float] {
        let c = configuration
        let frames = frameCount(sampleCount: audio.samples.count)
        let bins = fftLength / 2 + 1
        var statics = [Float](repeating: 0, count: frames * c.cepstra)
        var emphasized = audio.samples
        for i in stride(from: emphasized.count - 1, to: 0, by: -1) {
            emphasized[i] -= c.preEmphasis * audio.samples[i - 1]
        }
        let halfWindow = c.windowLength / 2
        var frame = [Float](repeating: 0, count: c.windowLength)
        var mel = [Float](repeating: 0, count: c.melBands)
        for f in 0..<frames {
            // Frames are centred on f * hop so frame times line up with sample times.
            let start = f * c.hop - halfWindow
            for i in 0..<c.windowLength {
                let index = start + i
                frame[i] = (index >= 0 && index < emphasized.count ? emphasized[index] : 0) * window[i]
            }
            cepstrum(ofWindowed: frame, mel: &mel, into: &statics, at: f * c.cepstra)
        }
        let deltas = Self.deltas(statics, frames: frames, width: c.cepstra, window: c.deltaWindow)
        let accelerations = Self.deltas(deltas, frames: frames, width: c.cepstra, window: c.deltaWindow)
        var out = [Float](repeating: 0, count: frames * c.featureCount)
        for f in 0..<frames {
            for k in 0..<c.cepstra {
                out[f * c.featureCount + k] = statics[f * c.cepstra + k]
                out[f * c.featureCount + c.cepstra + k] = deltas[f * c.cepstra + k]
                out[f * c.featureCount + 2 * c.cepstra + k] = accelerations[f * c.cepstra + k]
            }
        }
        return out
    }

    /// Static cepstra of one frame centred on `sample` of `samples`, the
    /// same values `features` gives for a frame centred there.
    public func staticCepstrum(_ samples: [Float], centredOn sample: Int) -> [Float] {
        let c = configuration
        let start = sample - c.windowLength / 2
        var frame = [Float](repeating: 0, count: c.windowLength)
        for i in 0..<c.windowLength {
            let index = start + i
            guard index >= 0 && index < samples.count else { continue }
            let previous = index > 0 ? samples[index - 1] : 0
            frame[i] = (samples[index] - c.preEmphasis * previous) * window[i]
        }
        var mel = [Float](repeating: 0, count: c.melBands)
        var out = [Float](repeating: 0, count: c.cepstra)
        cepstrum(ofWindowed: frame, mel: &mel, into: &out, at: 0)
        return out
    }

    func cepstrum(ofWindowed frame: [Float], mel: inout [Float], into out: inout [Float], at offset: Int) {
        let c = configuration
        let bins = fftLength / 2 + 1
        let power = powerSpectrum(frame)
        for band in 0..<c.melBands {
            var sum: Float = 0
            vDSP_dotpr(filterbank.withUnsafeBufferPointer { $0.baseAddress! + band * bins }, 1, power, 1, &sum, vDSP_Length(bins))
            mel[band] = log(max(sum, c.energyFloor))
        }
        for k in 0..<c.cepstra {
            var sum: Float = 0
            vDSP_dotpr(dct.withUnsafeBufferPointer { $0.baseAddress! + k * c.melBands }, 1, mel, 1, &sum, vDSP_Length(c.melBands))
            out[offset + k] = sum
        }
    }

    /// HTK regression deltas, edges clamped.
    static func deltas(_ x: [Float], frames: Int, width: Int, window: Int) -> [Float] {
        var out = [Float](repeating: 0, count: x.count)
        let denominator = Float(2 * (1...window).reduce(0) { $0 + $1 * $1 })
        for f in 0..<frames {
            for k in 0..<width {
                var sum: Float = 0
                for t in 1...window {
                    let ahead = min(frames - 1, f + t), behind = max(0, f - t)
                    sum += Float(t) * (x[ahead * width + k] - x[behind * width + k])
                }
                out[f * width + k] = sum / denominator
            }
        }
        return out
    }
}
