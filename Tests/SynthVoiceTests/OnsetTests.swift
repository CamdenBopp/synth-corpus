import Testing
@testable import SynthText
@testable import SynthVoice

@Suite("Word onsets")
struct OnsetTests {
    @Test func protectMismatchedVowelsAtFricativeJoins() {
        let original = JoinContextTests.twoRecordings()
        var units = Array(original.units)
        units[0].context.wordBoundary = true
        let db = UnitDatabase(sampleRate: original.sampleRate, units: units, pool: original.pool)
        var c = Concatenator(database: db)
        c.boundaryJoinPhones = [.S]
        #expect(c.renderDetailed([0, 3]).joinAtBoundary == [true])
        let continuous = c.renderDetailed([0, 1]).samples
        c.protectFricativeOnsets = true
        let r = c.renderDetailed([0, 3])
        #expect(r.joinAtBoundary == [false])
        #expect(r.samples[1_100..<1_500].allSatisfy { $0 == -0.25 })
        #expect(c.renderDetailed([0, 1]).samples == continuous)
        // With the same following vowel we can still keep the entire S.
        units[3].right = .AA
        var matched = Concatenator(database: UnitDatabase(sampleRate: original.sampleRate, units: units, pool: original.pool))
        matched.boundaryJoinPhones = [.S]
        matched.protectFricativeOnsets = true
        #expect(matched.renderDetailed([0, 3]).joinAtBoundary == [true])
    }

    @Test func preferRecordedClusterOverFollowingVowel() {
        func penalty(_ next: Phone, word: Int = 1) -> Float {
            let t = DiphoneTarget.sequence([TargetPhone(phone: .AA, word: 0), TargetPhone(phone: .S, word: word),
                                            TargetPhone(phone: next, word: word)])[0]
            var selector = UnitSelector(database: JoinContextTests.twoRecordings())
            let base = selector.targetCost(0, t)
            selector.weights.onsetContext = 5
            return selector.targetCost(0, t) - base
        }
        #expect(abs(penalty(.T) - 5) < 0.001)
        #expect(abs(penalty(.IY) - 3) < 0.001)
        #expect(penalty(.AA) == 0)
        #expect(penalty(.T, word: 0) == 0)
    }

    @Test func avoidProlongedLiquidOnlyOnStressedWordOnset() {
        func penalty(_ length: Int, stress: Int = 1, word: Int = 1) -> Float {
            let units = DurationFixture.units([[(.AH, 0, 1000), (.L, nil, length), (.EY, stress, 1600)]])
            var selector = UnitSelector(database: UnitDatabase(sampleRate: 16_000, units: units, pool: PCMPool(samples: [])))
            let t = DiphoneTarget.sequence([TargetPhone(phone: .AH, stress: 0, word: 0), TargetPhone(phone: .L, word: word),
                                            TargetPhone(phone: .EY, stress: stress, word: word)])[1]
            let base = selector.targetCost(1, t)
            selector.weights.liquidTiming = 28
            return selector.targetCost(1, t) - base
        }
        #expect(penalty(2400) > 0)
        #expect(penalty(1600) == 0)
        #expect(penalty(2400, stress: 0) == 0)
        #expect(penalty(2400, word: 0) == 0)
    }
}
