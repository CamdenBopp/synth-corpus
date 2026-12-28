import Testing
@testable import SynthText
@testable import SynthVoice

@Suite("Suspect units")
struct SuspectUnitTests {
    /// Two recordings of "sil AA T sil". The AA in the second scored badly
    /// against its own alignment, so both units touching it are suspect and
    /// cost the weight; the first recording's units cost nothing.
    @Test func unitsTouchingABadlyScoredPhoneArePenalised() {
        let edge = JoinFeatures(cepstrum: [Float](repeating: 0, count: JoinFeatures.cepstrumCount), f0: nil)
        let context = UnitContext(leftStress: nil, rightStress: nil, wordBoundary: false, pauseBefore: false, pauseAfter: false)
        var units: [DiphoneUnit] = []
        for u in 0..<2 {
            for (k, pair) in [(Phone.sil, Phone.AA), (.AA, .T), (.T, .sil)].enumerated() {
                let start = (u * 3 + k) * 200
                units.append(DiphoneUnit(left: pair.0, right: pair.1, context: context, start: start, end: start + 200,
                                         boundary: start + 100, startJoin: edge, endJoin: edge,
                                         utterance: Int32(u), position: Int32(k)))
            }
        }
        let database = UnitDatabase(sampleRate: 16_000, units: units, pool: PCMPool(samples: [Int16](repeating: 0, count: 1200)))
        let alignments = "# header\nLJ-A\t0\tx\tsil\nLJ-A\t0\tx\tAA1\nLJ-B\t0\ty\tsil\n"
        let gop = "id\tposition\tphone\tword\tscore\nLJ-A\t1\tAA\t0\t-1\nLJ-A\t2\tT\t0\t-1\nLJ-B\t1\tAA\t0\t-9\nLJ-B\t2\tT\t0\t-1\n"
        let penalty = SuspectUnits.penalties(database: database, gopPhones: gop, alignments: alignments, percentile: 0.5, weight: 2)
        #expect(penalty == [0, 0, 0, 2, 2, 0])

        var selector = UnitSelector(database: database)
        let target = DiphoneTarget.sequence([Phone.sil, .AA, .T, .sil].map { TargetPhone(phone: $0) })[1]
        let clean = selector.targetCost(1, target), suspect = selector.targetCost(4, target)
        #expect(clean == suspect)
        selector.unitPenalty = penalty
        #expect(selector.targetCost(4, target) - selector.targetCost(1, target) == 2)
    }
}
