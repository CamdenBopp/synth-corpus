import Testing
@testable import SynthVoice

@Suite("Coherent fades")
struct CoherentFadeTests {
    @Test func driftingPitchFadesOverOnePeriodWithoutMovingPhones() {
        var database = ToyVoice.make()
        database.pool = PCMPool(samples: ToyVoice.tone(8_000, frequency: 200)
            + ToyVoice.tone(8_000, frequency: 230, phase: 1.3))
        var renderer = Concatenator(database: database)
        let path: [Int32] = [0, 1, 6, 7], period = 80
        let baseline = renderer.renderDetailed(path)
        renderer.phonemeFades = true
        let result = renderer.renderDetailed(path)
        #expect(result.samples.count == baseline.samples.count)
        #expect(result.unitBoundaries == baseline.unitBoundaries)

        // One period after the fade starts, only the incoming voice remains.
        let start = result.unitStarts[2], incoming = database.units[6]
        let begin = incoming.boundary - (result.unitBoundaries[2] - start)
        let expected = database.pool.floats((begin + period)..<database.units[7].end)
        #expect(result.samples[(start + period)...].elementsEqual(expected))
    }

    @Test func onlyShortenWhenOnePeriodMatchesBetter() {
        let x: [Float] = [1, -1, 1, -1, 1, -1, 1, -1]
        let drift: [Float] = [-1, 1, -1, 1, 1, -1, 1, -1]
        #expect(Concatenator.coherentInset(x, drift, width: 4) == 4)
        #expect(Concatenator.coherentInset(x, x, width: 4) == nil)
        #expect(Concatenator.coherentInset(x, x.map { -$0 }, width: 4) == nil)
        #expect(Concatenator.coherentInset(x, x.map { _ in 0 }, width: 4) == nil)
        #expect(Concatenator.coherentInset(x, drift, width: 8) == nil)
    }
}
