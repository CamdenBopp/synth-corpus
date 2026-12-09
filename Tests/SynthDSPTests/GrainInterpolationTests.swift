import Testing
@testable import SynthDSP

@Suite("PSOLA grain interpolation")
struct GrainInterpolationTests {
    /// Marks every 100 samples, with an impulse of height k + 1 at mark k
    /// and silence between, so each grain is one sample.
    static let marks = (0..<10).map { PSOLA.Mark(sample: $0 * 100, voiced: true) }
    static let signal: [Float] = (0..<1000).map { $0 % 100 == 0 ? Float($0 / 100 + 1) : 0 }

    static func impulses(interpolate: Bool, factor: Double) -> [(at: Int, height: Float)] {
        var psola = PSOLA()
        psola.interpolateGrains = interpolate
        let out = psola.render(signal, marks: marks, warp: .identity(1000)) { _ in factor }
        return out.enumerated().filter { $0.element != 0 }.map { ($0.offset, $0.element) }
    }

    @Test func blendsTheTwoPeriodsAroundTheSourceTime() {
        // Raised by 1.25: output periods every 80 samples, sources 0, 80, 160...
        let blended = Self.impulses(interpolate: true, factor: 1.25).prefix(4)
        #expect(blended.map(\.at) == [0, 80, 160, 240])
        let expected: [Float] = [1, 1.8, 2.6, 3.4]
        #expect(zip(blended.map(\.height), expected).allSatisfy { abs($0 - $1) < 1e-5 })
        // The nearest-period rule repeats period 1 (heights 1, 2, 3, 3).
        #expect(Self.impulses(interpolate: false, factor: 1.25).prefix(4).map(\.height) == [1, 2, 3, 3])
    }

    @Test func unchangedPitchIsUnchanged() {
        #expect(Self.impulses(interpolate: true, factor: 1).map(\.height) == Self.impulses(interpolate: false, factor: 1).map(\.height))
    }

    @Test func unvoicedMarksAreNotBlended() {
        var psola = PSOLA()
        psola.interpolateGrains = true
        let marks = Self.marks.enumerated().map { PSOLA.Mark(sample: $0.element.sample, voiced: $0.offset >= 2) }
        let out = psola.render(Self.signal, marks: marks, warp: .identity(1000)) { _ in 1.25 }
        // Marks 0 and 1 are unvoiced: they keep their own spacing and height.
        #expect(out[0] == 1 && out[100] == 2)
        // Voiced up to mark 3, then unvoiced: the source at 320 lies between
        // a voiced and an unvoiced mark, so the voiced one is copied whole.
        let edge = Self.marks.enumerated().map { PSOLA.Mark(sample: $0.element.sample, voiced: $0.offset <= 3) }
        let atEdge = psola.render(Self.signal, marks: edge, warp: .identity(1000)) { _ in 1.25 }
        #expect(atEdge[320] == 4)
    }

    @Test func bracketsASourceTime() throws {
        let p: [Double] = [0, 100, 300]
        let a = try #require(PSOLA.bracket(50, p)), b = try #require(PSOLA.bracket(250, p))
        #expect(a == (0, 0.5) && b == (1, 0.75))
        #expect(PSOLA.bracket(300, p) == nil && PSOLA.bracket(-1, p) == nil)
    }
}
