import Foundation

/// Waveform-similarity overlap-add (WSOLA): changes speaking rate without
/// changing pitch.
///
/// Verhelst & Roelands, ICASSP 1993. Output frames are laid down every
/// `synthesisHop` samples. Each input frame is taken near `rate` times that
/// position, shifted by up to `tolerance` samples to best match the natural
/// continuation of the previous frame, then Hann-windowed and overlap-added.
public struct TimeStretcher: Sendable {
    /// Window length. 20 ms holds at least one period of any speaking voice.
    public var windowSeconds = 0.020
    /// Search tolerance either side of the nominal position, about one long
    /// pitch period.
    public var toleranceSeconds = 0.010

    public init() {}

    /// `rate` > 1 is faster (shorter output), < 1 slower. Rate 1 returns the
    /// input unchanged.
    public func stretch(_ audio: MonoAudio, rate: Double) -> MonoAudio {
        guard rate > 0, rate != 1, audio.samples.count > 0 else { return audio }
        let x = audio.samples
        let n = max(4, Int(windowSeconds * audio.sampleRate) & ~1)
        let hop = n / 2
        let tolerance = Int(toleranceSeconds * audio.sampleRate)
        let outputLength = Int((Double(x.count) / rate).rounded())
        let window = (0..<n).map { Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(n))) }
        var y = [Float](repeating: 0, count: outputLength + n)
        var norm = [Float](repeating: 0, count: outputLength + n)

        func sample(_ i: Int) -> Float { i >= 0 && i < x.count ? x[i] : 0 }

        var previousStart = 0   // input position of the last frame used
        var outPosition = 0
        while outPosition < outputLength {
            let nominal = Int((Double(outPosition) * rate).rounded())
            var start = nominal
            if outPosition > 0 {
                // The natural continuation of the previous frame starts one hop
                // after it; pick the candidate that best matches it.
                let natural = previousStart + hop
                var best = -Float.infinity
                for delta in -tolerance...tolerance {
                    let candidate = nominal + delta
                    var dot: Float = 0, energy: Float = 0
                    var k = 0
                    while k < n {   // every other sample is plenty for matching
                        let c = sample(candidate + k)
                        dot += c * sample(natural + k)
                        energy += c * c
                        k += 2
                    }
                    let score = dot / max(energy.squareRoot(), 1e-9)
                    if score > best { best = score; start = candidate }
                }
            }
            for k in 0..<n {
                y[outPosition + k] += sample(start + k) * window[k]
                norm[outPosition + k] += window[k]
            }
            previousStart = start
            outPosition += hop
        }
        var out = [Float](repeating: 0, count: outputLength)
        for i in 0..<outputLength { out[i] = norm[i] > 1e-3 ? y[i] / norm[i] : y[i] }
        return MonoAudio(samples: out, sampleRate: audio.sampleRate)
    }
}
