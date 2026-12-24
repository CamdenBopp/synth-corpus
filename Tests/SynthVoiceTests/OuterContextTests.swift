import Testing
@testable import SynthText
@testable import SynthVoice

@Suite("Outer phonetic context")
struct OuterContextTests {
    /// Two recordings of S T R, one after AA ("a str..."), one after F
    /// ("f str..."). The T-R units match a target "AA S T R" on the near
    /// context alike; only the phone two before tells them apart.
    @Test func thePhoneTwoAwayIsCharged() {
        let edge = JoinFeatures(cepstrum: [Float](repeating: 0, count: JoinFeatures.cepstrumCount), f0: nil)
        let context = UnitContext(leftStress: nil, rightStress: nil, wordBoundary: false, pauseBefore: false, pauseAfter: false)
        var units: [DiphoneUnit] = []
        for (u, first) in [Phone.AA, .F].enumerated() {
            for (k, pair) in [(first, Phone.S), (.S, .T), (.T, .R)].enumerated() {
                let start = (u * 3 + k) * 200
                units.append(DiphoneUnit(left: pair.0, right: pair.1, context: context, start: start, end: start + 200,
                                         boundary: start + 100, startJoin: edge, endJoin: edge,
                                         utterance: Int32(u), position: Int32(k)))
            }
        }
        let database = UnitDatabase(sampleRate: 16_000, units: units, pool: PCMPool(samples: [Int16](repeating: 0, count: 1200)))
        var selector = UnitSelector(database: database)
        let target = DiphoneTarget.sequence([Phone.AA, .S, .T, .R].map { TargetPhone(phone: $0) })[2]
        #expect(target.previous == Phone.S && target.previous2 == Phone.AA)
        #expect(selector.targetCost(2, target) == selector.targetCost(5, target))
        selector.weights.outerContext = 2
        // F and AA differ in manner, so the full weight.
        #expect(selector.targetCost(5, target) - selector.targetCost(2, target) == 2)
    }
}
