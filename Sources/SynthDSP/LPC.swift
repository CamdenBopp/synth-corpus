import Foundation

/// Linear prediction: all-pole spectral envelopes by the autocorrelation
/// method, and conversions between predictor and reflection coefficients.
/// A(z) = 1 + a1 z^-1 + ... + ap z^-p.
public enum LPC {
    /// Ridge added to the zero-lag autocorrelation so a near-silent or
    /// perfectly periodic frame still gives a stable, finite filter.
    static let whiteNoiseCorrection = 1e-4

    /// Reflection coefficients (PARCOR, |k| < 1) of `frame` at `order`,
    /// or nil when the frame has no energy.
    public static func reflection(_ frame: [Float], order: Int) -> [Double]? {
        guard order > 0, frame.count > order else { return nil }
        var r = [Double](repeating: 0, count: order + 1)
        for lag in 0...order {
            var sum = 0.0
            for n in lag..<frame.count { sum += Double(frame[n]) * Double(frame[n - lag]) }
            r[lag] = sum
        }
        guard r[0] > 1e-12 else { return nil }
        r[0] *= 1 + whiteNoiseCorrection
        var a = [Double](repeating: 0, count: order + 1)
        a[0] = 1
        var error = r[0]
        var k = [Double](repeating: 0, count: order)
        for i in 1...order {
            var acc = r[i]
            for j in 1..<i { acc += a[j] * r[i - j] }
            let ki = -acc / error
            k[i - 1] = ki
            let previous = a
            for j in 1..<i { a[j] = previous[j] + ki * previous[i - j] }
            a[i] = ki
            error *= 1 - ki * ki
            guard error > 0 else { return nil }
        }
        return k
    }

    /// Predictor coefficients a1...ap from reflection coefficients (step-up).
    public static func predictor(_ k: [Double]) -> [Double] {
        var a: [Double] = []
        for (i, ki) in k.enumerated() {
            var next = a
            for j in 0..<i { next[j] = a[j] + ki * a[i - 1 - j] }
            next.append(ki)
            a = next
        }
        return a
    }

    /// Log-area ratios, which interpolate without leaving the stable region.
    public static func logAreaRatios(_ k: [Double]) -> [Double] {
        k.map { log((1 + min(max($0, -0.9999), 0.9999)) / (1 - min(max($0, -0.9999), 0.9999))) }
    }

    public static func reflection(fromLogAreaRatios g: [Double]) -> [Double] { g.map { tanh($0 / 2) } }

    /// e = A(z) x, from rest.
    public static func inverseFilter(_ x: [Float], _ a: [Double]) -> [Double] {
        var e = [Double](repeating: 0, count: x.count)
        for n in x.indices {
            var v = Double(x[n])
            for (i, ai) in a.enumerated() where n - 1 - i >= 0 { v += ai * Double(x[n - 1 - i]) }
            e[n] = v
        }
        return e
    }

    /// y = e / B(z), from rest.
    public static func synthesisFilter(_ e: [Double], _ b: [Double]) -> [Double] {
        var y = [Double](repeating: 0, count: e.count)
        for n in e.indices {
            var v = e[n]
            for (i, bi) in b.enumerated() where n - 1 - i >= 0 { v -= bi * y[n - 1 - i] }
            y[n] = v
        }
        return y
    }
}

/// Spectral smoothing across concatenation points (Chappell and Hansen,
/// "A comparison of spectral smoothing methods for segment concatenation
/// based speech synthesis", 2002): frames within `halfWidth` of a join
/// keep their own LPC residual but are re-synthesized through an envelope
/// that moves in log-area ratios from the spectrum `halfWidth` before the
/// join to the one `halfWidth` after it. Frames outside pass unchanged.
public struct JoinSmoother: Sendable {
    public var order = 18
    public var frameLength = 512
    public var hop = 128
    public var halfWidth = 441

    public init(order: Int = 18, frameLength: Int = 512, hop: Int = 128, halfWidth: Int = 441) {
        self.order = order; self.frameLength = frameLength; self.hop = hop; self.halfWidth = halfWidth
    }

    /// Square-root Hann, so analysis times synthesis window is Hann, which
    /// sums to a constant at a quarter-frame hop.
    var window: [Float] {
        (0..<frameLength).map { n in Float(sin(Double.pi * (Double(n) + 0.5) / Double(frameLength))) }
    }

    func frame(_ x: [Float], centredOn c: Int, _ w: [Float]) -> [Float] {
        let start = c - frameLength / 2
        return (0..<frameLength).map { n in
            let i = start + n
            return x.indices.contains(i) ? x[i] * w[n] : 0
        }
    }

    /// Smooths `samples` at each position in `joins`, in order.
    public func apply(_ samples: inout [Float], at joins: [Int]) {
        let w = window
        for join in joins.sorted() { smooth(&samples, at: join, w) }
    }

    func smooth(_ x: inout [Float], at join: Int, _ w: [Float]) {
        let left = join - halfWidth, right = join + halfWidth
        guard halfWidth > 0, left - frameLength >= 0, right + frameLength < x.count,
              let kl = LPC.reflection(frame(x, centredOn: left, w), order: order),
              let kr = LPC.reflection(frame(x, centredOn: right, w), order: order) else { return }
        let gl = LPC.logAreaRatios(kl), gr = LPC.logAreaRatios(kr)
        // Frames from well before `left` to well after `right`; only those
        // centred strictly inside are changed, the rest rebuild x exactly.
        let firstCentre = left - frameLength, lastCentre = right + frameLength
        var numerator = [Double](repeating: 0, count: lastCentre - firstCentre + frameLength)
        var denominator = numerator
        let origin = firstCentre - frameLength / 2
        var c = firstCentre
        while c <= lastCentre {
            let f = frame(x, centredOn: c, w)
            var y = f.map(Double.init)
            if c > left, c < right, let k = LPC.reflection(f, order: order) {
                let alpha = Double(c - left) / Double(right - left)
                let target = LPC.reflection(fromLogAreaRatios: zip(gl, gr).map { $0 + alpha * ($1 - $0) })
                let e = LPC.inverseFilter(f, LPC.predictor(k))
                var out = LPC.synthesisFilter(e, LPC.predictor(target))
                // Keep the frame's energy: the envelope moves, not the level.
                let before = f.reduce(0.0) { $0 + Double($1) * Double($1) }
                let after = out.reduce(0.0) { $0 + $1 * $1 }
                if after > 0 { let g = (before / after).squareRoot(); out = out.map { $0 * g } }
                y = out
            }
            for n in 0..<frameLength {
                let i = c - frameLength / 2 + n - origin
                numerator[i] += y[n] * Double(w[n])
                denominator[i] += Double(w[n]) * Double(w[n])
            }
            c += hop
        }
        // Replace only where every overlapping frame was summed.
        for i in (left - frameLength / 2)...(right + frameLength / 2) {
            let d = denominator[i - origin]
            if d > 1e-9 { x[i] = Float(numerator[i - origin] / d) }
        }
    }
}
