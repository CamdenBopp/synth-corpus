import Foundation
import Testing
@testable import SynthDSP

@Suite("LPC and join smoothing")
struct LPCTests {
    /// Deterministic white-ish noise in [-0.5, 0.5).
    static func noise(_ count: Int, seed: UInt64 = 12345) -> [Double] {
        var state = seed
        return (0..<count).map { _ in
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 11) / Double(1 << 53) - 0.5
        }
    }

    /// An all-pole process x[n] = e[n] - a1 x[n-1] - a2 x[n-2], switching
    /// from `first` to `second` at `switchAt`.
    static func process(_ count: Int, first: [Double], second: [Double], switchAt: Int) -> [Float] {
        let e = noise(count)
        var x = [Double](repeating: 0, count: count)
        for n in 0..<count {
            let a = n < switchAt ? first : second
            var v = e[n]
            for (i, ai) in a.enumerated() where n - 1 - i >= 0 { v -= ai * x[n - 1 - i] }
            x[n] = v
        }
        return x.map { Float($0 * 0.1) }
    }

    static let low = [-1.3, 0.6], high = [0.9, 0.5]

    @Test func recoversAnAllPoleProcess() throws {
        let x = Self.process(8000, first: Self.low, second: Self.low, switchAt: 0)
        let k = try #require(LPC.reflection(x, order: 2))
        let a = LPC.predictor(k)
        #expect(abs(a[0] - Self.low[0]) < 0.05 && abs(a[1] - Self.low[1]) < 0.05)
    }

    @Test func silenceHasNoEnvelope() {
        #expect(LPC.reflection([Float](repeating: 0, count: 100), order: 4) == nil)
        #expect(LPC.reflection([1, 2], order: 4) == nil)
    }

    @Test func filtersInvertAndLogAreaRatiosRoundTrip() {
        let x = Self.process(500, first: Self.high, second: Self.high, switchAt: 0)
        let a = [0.9, 0.5]
        let back = LPC.synthesisFilter(LPC.inverseFilter(x, a), a)
        #expect(zip(x, back).allSatisfy { abs(Double($0) - $1) < 1e-6 })
        let k = [0.5, -0.3, 0.8]
        #expect(zip(LPC.reflection(fromLogAreaRatios: LPC.logAreaRatios(k)), k).allSatisfy { abs($0 - $1) < 1e-9 })
        // Step-up on two reflection coefficients: a1 = k1 + k2 k1, a2 = k2.
        let p = LPC.predictor([0.5, -0.3])
        #expect(abs(p[0] - (0.5 + -0.3 * 0.5)) < 1e-12 && abs(p[1] - -0.3) < 1e-12)
    }

    /// LAR distance between the envelopes of frames centred at `a` and `b`.
    static func envelopeStep(_ x: [Float], _ a: Int, _ b: Int, order: Int = 2, length: Int = 256) -> Double {
        func lar(_ c: Int) -> [Double] {
            LPC.logAreaRatios(LPC.reflection(Array(x[(c - length / 2)..<(c + length / 2)]), order: order) ?? [])
        }
        return zip(lar(a), lar(b)).map { ($0 - $1) * ($0 - $1) }.reduce(0, +).squareRoot()
    }

    @Test func smoothsTheSpectralJumpAndLeavesTheRestAlone() {
        let join = 4000
        let original = Self.process(8000, first: Self.low, second: Self.high, switchAt: join)
        var smoothed = original
        let smoother = JoinSmoother(order: 2, frameLength: 256, hop: 64, halfWidth: 400)
        smoother.apply(&smoothed, at: [join])
        let before = Self.envelopeStep(original, join - 200, join + 200)
        let after = Self.envelopeStep(smoothed, join - 200, join + 200)
        #expect(after < 0.6 * before)
        // The envelope still meets each side's own near the span's edges.
        func larDistance(_ c: Int) -> Double {
            func lar(_ x: [Float]) -> [Double] { LPC.logAreaRatios(LPC.reflection(Array(x[(c - 128)..<(c + 128)]), order: 2) ?? []) }
            return zip(lar(original), lar(smoothed)).map { ($0 - $1) * ($0 - $1) }.reduce(0, +).squareRoot()
        }
        #expect(larDistance(join - 420) < 0.25 * before)
        #expect(larDistance(join + 420) < 0.25 * before)
        // Outside the span plus half a frame, untouched.
        let reach = 400 + 128
        #expect(original[..<(join - reach)] == smoothed[..<(join - reach)])
        #expect(original[(join + reach + 1)...] == smoothed[(join + reach + 1)...])
        // Just inside the rebuilt region, frames centred outside the span
        // dominate the overlap-add: close to the original (measured 2.9% of
        // the local peak; changing frames outside the span gives 36%).
        let rebuilt = (join - reach)..<(join - reach + 100)
        let deviation = zip(original[rebuilt], smoothed[rebuilt]).map { abs($0 - $1) }.max() ?? 0
        let level = original[rebuilt].map { abs($0) }.max() ?? 1
        #expect(deviation < 0.1 * level)
        // Inside, the level is kept.
        func rms(_ v: ArraySlice<Float>) -> Float { (v.map { $0 * $0 }.reduce(0, +) / Float(v.count)).squareRoot() }
        let span = (join - 400)..<(join + 400)
        #expect(abs(rms(smoothed[span]) / rms(original[span]) - 1) < 0.15)
    }

    @Test func aStationarySignalBarelyChanges() {
        let original = Self.process(8000, first: Self.low, second: Self.low, switchAt: 0)
        var smoothed = original
        JoinSmoother(order: 2, frameLength: 256, hop: 64, halfWidth: 400).apply(&smoothed, at: [4000])
        let error = zip(original, smoothed).map { Double($0 - $1) * Double($0 - $1) }.reduce(0, +)
        let energy = original.map { Double($0) * Double($0) }.reduce(0, +)
        #expect(error / energy < 0.05)
    }

    @Test func joinsTooNearAnEdgeAreSkipped() {
        let original = Self.process(1000, first: Self.low, second: Self.high, switchAt: 500)
        var smoothed = original
        JoinSmoother(order: 2, frameLength: 256, hop: 64, halfWidth: 400).apply(&smoothed, at: [500])
        #expect(smoothed == original)
    }
}
