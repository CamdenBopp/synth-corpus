import Testing
@testable import SynthText
@testable import SynthVoice

@Suite("Recorded continuity")
struct ContinuityTests {
    func fixture(_ middlePitch: Float) -> (UnitSelector, [DiphoneTarget]) {
        let units = PitchFixture.units([
            [(.sil, nil), (.M, 200), (.AA, 200), (.sil, nil)],
            [(.M, middlePitch), (.AA, middlePitch)]
        ])
        var selector = UnitSelector(database: UnitDatabase(sampleRate: 16_000, units: units,
                                                           pool: PCMPool(samples: [])))
        selector.weights.phoneticContext = 0
        selector.weights.typicality = 0
        selector.unitPenalty = [0, 6, 0, 0]
        let targets = DiphoneTarget.sequence([.init(phone: .sil), .init(phone: .M, word: 0),
                                              .init(phone: .AA, word: 0), .init(phone: .sil)])
        return (selector, targets)
    }

    @Test("Two abrupt splices give way to a continuous recording at the original cost scale")
    func repair() {
        var (selector, targets) = fixture(260)
        let fixed = selector.select(targets)
        #expect(fixed.units == [0, 1, 2])
        selector.weights.continuity = false
        #expect(selector.select(targets).units == [0, 3, 2])
        selector.unitPenalty[1] = 0
        #expect(abs(fixed.cost - selector.select(targets).cost - 6) < 0.001)
    }

    @Test("Small pitch differences preserve the original selection")
    func stable() {
        var (selector, targets) = fixture(210)
        let result = selector.select(targets)
        selector.weights.continuity = false
        #expect(result.units == [0, 3, 2])
        #expect(result.units == selector.select(targets).units)
    }

    @Test("A shorter path cannot clip a phone or double a sustained vowel")
    func rhythm() {
        var units = PitchFixture.units([[(.sil, nil), (.AA, 200), (.sil, nil)]])
        units[0].end = 1600
        var short = units[0], long = units[0], similar = units[0]
        short.end = 720
        long.end = 2880
        similar.end = 1680
        units += [short, long, similar]
        let selector = UnitSelector(database: UnitDatabase(sampleRate: 16_000, units: units,
                                                            pool: PCMPool(samples: [])))
        let path: [Int32] = [1, 0, 1]
        #expect(!selector.preservesRhythm(path[1...], [2, 1]))
        #expect(!selector.preservesRhythm(path[1...], [3, 1]))
        #expect(selector.preservesRhythm(path[1...], [4, 1]))
    }
}
