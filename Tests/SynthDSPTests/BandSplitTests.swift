import Foundation
import Testing
@testable import SynthDSP

@Suite("Band split")
struct BandSplitTests {
    static let rate = 22_050.0
    static func sine(_ hz: Double, count: Int = 4410) -> [Float] {
        (0..<count).map { Float(sin(2 * Double.pi * hz * Double($0) / rate)) }
    }
    static func rms(_ x: ArraySlice<Float>) -> Float { (x.map { $0 * $0 }.reduce(0, +) / Float(x.count)).squareRoot() }

    @Test func bandsSumToTheInput() {
        let x = Self.sine(300).enumerated().map { $0.element + 0.3 * Float(sin(Double($0.offset) * 2.1)) }
        let (low, high) = BandSplit().split(x, sampleRate: Self.rate)
        #expect(zip(x, zip(low, high)).allSatisfy { abs($0 - ($1.0 + $1.1)) < 1e-6 })
    }

    @Test func separatesAtTheCutoff() {
        let split = BandSplit(cutoffHz: 4000)
        let interior = 200..<4210   // away from the edges, where the filter runs out of input
        let (lowOf1k, _) = split.split(Self.sine(1000), sampleRate: Self.rate)
        let (lowOf8k, highOf8k) = split.split(Self.sine(8000), sampleRate: Self.rate)
        #expect(abs(Self.rms(lowOf1k[interior]) - Self.rms(Self.sine(1000)[interior])) < 0.01)
        #expect(Self.rms(lowOf8k[interior]) < 0.01)
        #expect(Self.rms(highOf8k[interior]) > 0.69)
        // Passband reaches 3 kHz; the Blackman window keeps 5.5 kHz under
        // -60 dB (measured 4e-5; a mis-signed window leaks 3e-3).
        let (lowOf3k, _) = split.split(Self.sine(3000), sampleRate: Self.rate)
        let (lowOf5k5, _) = split.split(Self.sine(5500), sampleRate: Self.rate)
        #expect(Self.rms(lowOf3k[interior]) / Self.rms(Self.sine(3000)[interior]) > 0.99)
        #expect(Self.rms(lowOf5k5[interior]) / Self.rms(Self.sine(5500)[interior]) < 0.001)
    }

    @Test func hasNoDelay() {
        var impulse = [Float](repeating: 0, count: 301)
        impulse[150] = 1
        let (low, _) = BandSplit().split(impulse, sampleRate: Self.rate)
        #expect(low.indices.max { abs(low[$0]) < abs(low[$1]) } == 150)
        #expect(abs(low[149] - low[151]) < 1e-7)   // symmetric
    }

    @Test func tapCountIsOdd() {
        #expect(BandSplit(taps: 100).taps == 101)
        // Unity DC gain exactly (the raw windowed sinc sums to 1 + 5.5e-6).
        #expect(abs(BandSplit().kernel(sampleRate: Self.rate).reduce(0, +) - 1) < 1e-6)
    }
}
