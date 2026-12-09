import Foundation

/// A complementary two-band split: a zero-phase windowed-sinc low pass,
/// and the remainder as the high band, so the bands sum back to the input
/// exactly.
public struct BandSplit: Sendable {
    public var cutoffHz: Double
    /// Odd, so the filter has a centre tap and no delay.
    public var taps: Int

    public init(cutoffHz: Double = 4000, taps: Int = 101) {
        self.cutoffHz = cutoffHz
        self.taps = taps | 1
    }

    /// Blackman-windowed sinc, unity gain at DC.
    public func kernel(sampleRate: Double) -> [Float] {
        let half = taps / 2
        let fc = cutoffHz / sampleRate
        var h = (0..<taps).map { n -> Double in
            let m = Double(n - half)
            let sinc = m == 0 ? 2 * fc : sin(2 * Double.pi * fc * m) / (Double.pi * m)
            let w = 0.42 - 0.5 * cos(2 * Double.pi * Double(n) / Double(taps - 1)) + 0.08 * cos(4 * Double.pi * Double(n) / Double(taps - 1))
            return sinc * w
        }
        let sum = h.reduce(0, +)
        h = h.map { $0 / sum }
        return h.map(Float.init)
    }

    /// (low, high) with low + high == x.
    public func split(_ x: [Float], sampleRate: Double) -> (low: [Float], high: [Float]) {
        let h = kernel(sampleRate: sampleRate)
        let half = taps / 2
        var low = [Float](repeating: 0, count: x.count)
        for n in x.indices {
            var acc: Float = 0
            for k in 0..<taps {
                let i = n + half - k
                if i >= 0 && i < x.count { acc += h[k] * x[i] }
            }
            low[n] = acc
        }
        return (low, zip(x, low).map { $0 - $1 })
    }
}
