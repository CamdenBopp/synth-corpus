import Testing
@testable import SynthDSP

@Suite("WSOLA time stretch")
struct TimeStretchTests {
    let stretcher = TimeStretcher()
    let tracker = YINPitchTracker()

    @Test("Duration scales by 1/rate and pitch is unchanged", arguments: [0.75, 1.5, 2.0, 3.0])
    func rateKeepsPitch(rate: Double) throws {
        let source = Fixtures.resonantPulseTrain(frequency: 140, formant: 700, bandwidth: 90, seconds: 1.0)
        let out = stretcher.stretch(source, rate: rate)
        #expect(abs(out.duration - source.duration / rate) < 0.002)
        let f0 = try #require(Fixtures.median(tracker.track(out).compactMap(\.frequency)))
        #expect(abs(f0 - 140) / 140 < 0.01, "rate \(rate): F0 \(f0)")
    }

    @Test("Overlap-add of a steady tone keeps its amplitude", arguments: [1.3, 1.7])   // hops that are not whole periods
    func noAmplitudeRipple(rate: Double) {
        let source = Fixtures.sine(frequency: 200, seconds: 1.0)
        let out = stretcher.stretch(source, rate: rate).samples
        // RMS per 5 ms block in the interior stays near the source's 0.707.
        // A peak test misses phase cancellation: some sample in each block is
        // always dominated by one frame.
        let block = 110
        for start in stride(from: 4 * block, to: out.count - 6 * block, by: block) {
            let rms = (out[start..<(start + block)].reduce(0) { $0 + $1 * $1 } / Float(block)).squareRoot()
            #expect(rms > 0.65 && rms < 0.76, "block at \(start): rms \(rms)")
        }
    }

    @Test("Rate 1 is the identity")
    func identity() {
        let source = Fixtures.sine(frequency: 300, seconds: 0.2)
        #expect(stretcher.stretch(source, rate: 1) == source)
    }
}
