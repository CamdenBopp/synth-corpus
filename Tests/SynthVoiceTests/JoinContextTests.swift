import Foundation
import Testing
@testable import SynthDSP
@testable import SynthText
@testable import SynthVoice

@Suite("Join context")
struct JoinContextTests {
    static let rate = 16_000.0

    static func unit(_ left: Phone, _ right: Phone, start: Int, end: Int, utterance: Int32, cepstrum: [Float] = Array(repeating: 0, count: 13)) -> DiphoneUnit {
        let join = JoinFeatures(cepstrum: cepstrum, f0: nil)
        return DiphoneUnit(left: left, right: right,
                           context: UnitContext(leftStress: nil, rightStress: nil, wordBoundary: false, pauseBefore: false, pauseAfter: false),
                           start: start, end: end, boundary: (start + end) / 2, startJoin: join, endJoin: join,
                           utterance: utterance, position: 0)
    }

    @Test func framesComeFromEitherSideOfEachCut() throws {
        // A low tone up to sample 8000, then a high one. Unit 0 ends at the
        // change, unit 1 starts there.
        let samples = (0..<16_000).map { i in Int16(12_000 * sin(2 * Double.pi * (i < 8_000 ? 300 : 2_500) * Double(i) / Self.rate)) }
        let database = UnitDatabase(sampleRate: Self.rate, units: [Self.unit(.AA, .S, start: 2_000, end: 8_000, utterance: 0),
                                                                   Self.unit(.S, .AA, start: 8_000, end: 14_000, utterance: 1)],
                                    pool: PCMPool(samples: samples))
        let context = try #require(JoinContext.compute(database))
        let extractor = try #require(MFCCExtractor(configuration: .init(sampleRate: Self.rate)))
        let floats = database.pool.floats(0..<16_000)
        let low = extractor.staticCepstrum(floats, centredOn: 4_000), high = extractor.staticCepstrum(floats, centredOn: 12_000)
        func nearer(_ frame: ArraySlice<Float>) -> String {
            let dl = zip(frame, low).map { ($0 - $1) * ($0 - $1) }.reduce(0, +)
            let dh = zip(frame, high).map { ($0 - $1) * ($0 - $1) }.reduce(0, +)
            return dl < dh ? "low" : "high"
        }
        #expect([JoinContext.Frame.startBefore, .startAfter, .endBefore, .endAfter].map { nearer(context.frame(0, $0)) } == ["low", "low", "low", "high"])
        #expect([JoinContext.Frame.startBefore, .startAfter, .endBefore, .endAfter].map { nearer(context.frame(1, $0)) } == ["low", "high", "high", "high"])
    }

    /// Units joined in `phone`: a, then b1 whose surroundings match a's,
    /// then b2 whose surroundings do not. Edge cepstra are all equal.
    static func selector(_ phone: Phone, spread: Float) -> UnitSelector {
        // Spread edge cepstra of `phone` (and AA, wide) so per-phone scales differ.
        var units: [DiphoneUnit] = []
        for k in 0..<20 {
            let v = Float(k % 2 == 0 ? 1 : -1)
            units.append(Self.unit(.AA, phone, start: 0, end: 1, utterance: Int32(10 + k), cepstrum: (0..<13).map { _ in v * spread }))
            units.append(Self.unit(.AA, .AA, start: 0, end: 1, utterance: Int32(40 + k), cepstrum: (0..<13).map { _ in v * 4 }))
        }
        units[0] = Self.unit(.AA, phone, start: 0, end: 1, utterance: 0, cepstrum: Array(repeating: spread, count: 13))
        units[2] = Self.unit(phone, .AA, start: 0, end: 1, utterance: 1, cepstrum: Array(repeating: spread, count: 13))
        units[4] = Self.unit(phone, .AA, start: 0, end: 1, utterance: 2, cepstrum: Array(repeating: spread, count: 13))
        var selector = UnitSelector(database: UnitDatabase(sampleRate: Self.rate, units: units, pool: PCMPool(samples: [])))
        var frames = [Float](repeating: 0, count: units.count * 4 * JoinContext.width)
        // b2's frame after its start differs from a's frame after its end by 1 in every dimension.
        for k in 0..<JoinContext.width { frames[(4 * 4 + JoinContext.Frame.startAfter.rawValue) * JoinContext.width + k] = 1 }
        selector.joinContext = JoinContext(cepstra: frames)
        return selector
    }

    @Test func pitchAcrossConsonantsRespectsPausesAndNaturalRuns() {
        func cost(_ phone: Phone, after: Float?, contiguous: Bool = false) -> Float {
            var a = Self.unit(.AA, phone, start: 0, end: 200, utterance: 0)
            var b = Self.unit(phone, .AA, start: 200, end: 400, utterance: contiguous ? 0 : 1)
            b.position = 1
            a.startJoin.f0 = 150
            b.endJoin.f0 = after
            var selector = UnitSelector(database: UnitDatabase(sampleRate: Self.rate, units: [a, b], pool: PCMPool(samples: [])))
            selector.weights.splice = 1
            selector.weights.bridgePitch = 6
            return selector.joinCost(0, 1)
        }
        #expect(cost(.T, after: 160) == 1)
        #expect(cost(.T, after: nil) == 1)
        #expect(abs(cost(.T, after: 300) - 6) < 0.0001)
        #expect(cost(.T, after: 300, contiguous: true) == 0)
        #expect(cost(.sil, after: 300) == 0)
    }

    @Test func longVowelsAreScoredEvenWithinOneRecording() {
        let a = Self.unit(.T, .UW, start: 0, end: 400, utterance: 0)
        var b = Self.unit(.UW, .AH, start: 400, end: 640, utterance: 0)
        b.position = 1
        var selector = UnitSelector(database: UnitDatabase(sampleRate: Self.rate, units: [a, b], pool: PCMPool(samples: [])))
        selector.weights.longVowel = 12
        selector.weights.unvoicedVowelJoin = 4
        // The two halves contribute 200 and 120 samples.
        #expect(selector.joinCost(0, 1) == 0)
        #expect(selector.joinCost(0, 1, expectedVowel: 200) == 0)
        #expect(selector.joinCost(0, 1, expectedVowel: 100) == 12)
    }

    @Test func unvoicedCutPenaltyIsSpecificToVowels() {
        for phone in [Phone.AH, .S, .sil] {
            var selector = Self.selector(phone, spread: 1)
            let base = selector.joinCost(0, 2)
            selector.weights.unvoicedVowelJoin = 4
            #expect(selector.joinCost(0, 2) == base + (phone == .AH ? 4 : 0))
        }
    }

    @Test func mismatchedSurroundingsCostMore() {
        var selector = Self.selector(.S, spread: 1)
        #expect(selector.joinCost(0, 2) == selector.joinCost(0, 4))
        selector.weights.joinContext = 1
        #expect(selector.joinCost(0, 2) < selector.joinCost(0, 4))
    }

    @Test func phoneScaledJoinsWeighANarrowPhoneMore() {
        // S tokens spread 0.25 around zero, AA 4 and over all phones more:
        // the same mismatch costs more in S on S's own scale.
        var narrow = Self.selector(.S, spread: 0.25)
        narrow.weights.joinContext = 1
        let global = narrow.joinCost(0, 4) - narrow.joinCost(0, 2)
        narrow.weights.phoneScaledJoin = true
        let own = narrow.joinCost(0, 4) - narrow.joinCost(0, 2)
        #expect(own > 2 * global, "\(own) vs \(global)")
    }

    @Test func joinsFollowTheirPhoneWhenItIsStretched() {
        #expect(Synthesizer.remap(15, from: (10, 20), to: (100, 140)) == 120)
        #expect(Synthesizer.remap(15, from: (10, 10), to: (100, 140)) == 100)
    }

    @Test func joinsCostMoreWhereTheyAreHeard() {
        var selector = Self.selector(.S, spread: 1)
        let base = selector.joinCost(0, 2)
        selector.weights.joinLocation = 1
        // A join inside S: 0.3 on top.
        #expect(abs(selector.joinCost(0, 2) - base - 0.3) < 1e-5)
        #expect(UnitSelector.joinAudibility(.T, stress: nil) < UnitSelector.joinAudibility(.S, stress: nil))
        #expect(UnitSelector.joinAudibility(.AH, stress: 0) < UnitSelector.joinAudibility(.AH, stress: 1))
        #expect(UnitSelector.joinAudibility(.IY, stress: 1) < UnitSelector.joinAudibility(.AY, stress: 1))
        // Corpus neighbours still join for free.
        var units = Array(selector.database.units)
        units[2].utterance = units[0].utterance; units[2].position = units[0].position + 1
        var contiguous = UnitSelector(database: UnitDatabase(sampleRate: Self.rate, units: units, pool: PCMPool(samples: [])))
        contiguous.weights.joinLocation = 1
        #expect(contiguous.joinCost(0, 2) == 0)
    }

    @Test func nucleusOnlyJoinsAreFreeInConsonants() {
        var selector = Self.selector(.S, spread: 1)
        let base = selector.joinCost(0, 2)
        selector.weights.joinLocation = 1
        selector.weights.joinLocationNucleusOnly = true
        // A join inside S costs nothing extra in this mode.
        #expect(abs(selector.joinCost(0, 2) - base) < 1e-5)
        #expect(UnitSelector.nucleusAudibility(.T, stress: nil) == 0)
        #expect(UnitSelector.nucleusAudibility(.L, stress: nil) == 0)
        #expect(UnitSelector.nucleusAudibility(.AH, stress: 0) == 0)
        #expect(UnitSelector.nucleusAudibility(.AH, stress: 1) == UnitSelector.joinAudibility(.AH, stress: 1))
        #expect(UnitSelector.nucleusAudibility(.AY, stress: 0) == UnitSelector.joinAudibility(.AY, stress: 0))
    }

    /// Two recordings of AA S + vowel, each region a constant level so the
    /// output shows where every sample came from: utterance 0 at 0..<3000
    /// (S at 1000..<2000 is 0.25, then AA 0.5), utterance 1 at 3000..<6000
    /// (S -0.25, then IY -0.5). Units cut mid-phone.
    static func twoRecordings() -> UnitDatabase {
        var samples = [Int16](repeating: 0, count: 6_000)
        for i in 1_000..<2_000 { samples[i] = 8_192 }
        for i in 2_000..<3_000 { samples[i] = 16_384 }
        for i in 4_000..<5_000 { samples[i] = -8_192 }
        for i in 5_000..<6_000 { samples[i] = -16_384 }
        func unit(_ l: Phone, _ r: Phone, _ start: Int, _ u: Int32, _ p: Int32) -> DiphoneUnit {
            var x = Self.unit(l, r, start: start, end: start + 1_000, utterance: u)
            x.boundary = start + 500; x.position = p
            return x
        }
        return UnitDatabase(sampleRate: Self.rate, units: [unit(.AA, .S, 500, 0, 0), unit(.S, .AA, 1_500, 0, 1),
                                                           unit(.AA, .S, 3_500, 1, 0), unit(.S, .IY, 4_500, 1, 1)],
                            pool: PCMPool(samples: samples))
    }

    @Test func fricativeJoinMovesToThePhoneEdge() throws {
        var concatenator = Concatenator(database: Self.twoRecordings())
        concatenator.boundaryJoinPhones = [.S]
        let r = concatenator.renderDetailed([0, 3])
        let fade = Int(concatenator.unvoicedCrossfadeSeconds * Self.rate)
        // AA-S from utterance 0, the rest of its S, the fade, then IY from utterance 1.
        try #require(r.samples.count == 1_000 + 500 + 500)
        #expect(r.samples[1_000..<1_500].allSatisfy { $0 == 0.25 })
        // The fade runs from utterance 0's AA into utterance 1's IY.
        #expect(abs(r.samples[1_500] - 0.5) < 0.01 && abs(r.samples[1_500 + fade - 1] + 0.5) < 0.01)
        #expect(r.samples[(1_500 + fade)...].allSatisfy { $0 == -0.5 })
        #expect(r.joinAtBoundary == [true] && r.unitBoundaries == [500, 1_500] && r.joins == [1_500 + fade / 2])
    }

    @Test func otherJoinsStayMidPhone() throws {
        let r = Concatenator(database: Self.twoRecordings()).renderDetailed([0, 3])
        // The second S half comes from utterance 1.
        try #require(r.samples.count == 2_000)
        #expect(r.samples[1_100..<1_500].allSatisfy { $0 == -0.25 })
        #expect(r.joinAtBoundary == [false])
    }

    @Test func laxVowelJoinsCostMoreAtAnyStress() {
        #expect(UnitSelector.nucleusAudibility(.EH, stress: 0) == 0)
        #expect(UnitSelector.nucleusAudibility(.EH, stress: 0, laxVowelJoin: 3) == 6)
        #expect(UnitSelector.nucleusAudibility(.AE, stress: 1, laxVowelJoin: 3) == 6)
        #expect(UnitSelector.nucleusAudibility(.IH, stress: 0, laxVowelJoin: 3) == 0)
    }

    @Test func measuredDamageReplacesTheJoinLocationRule() {
        for (phone, damage) in [(Phone.S, Float(0)), (.R, 0.11)] {
            var selector = Self.selector(phone, spread: 1)
            let base = selector.joinCost(0, 2)
            selector.weights.joinLocation = 1   // ignored once measured costs are on
            selector.weights.measuredJoinLocation = 2
            #expect(abs(selector.joinCost(0, 2) - base - 2 * damage) < 1e-5)
        }
    }
}

@Suite("Contextual crossfades")
struct ContextualCrossfadeTests {
    @Test func considersBothHalvesAndKeepsTiesAtTheOriginalCut() {
        let reference = [Float](repeating: 0.2, count: 32)
        func shift(_ candidate: [Float]) -> Int {
            Concatenator.continuationOffset(reference, candidate, centre: 16, radius: 8, width: 8, step: 1)
        }
        #expect(shift(reference) == 0)
        var early = reference
        early[8..<16] = ArraySlice(repeating: -0.2, count: 8)
        #expect(shift(early) == 8)
        #expect(shift(Array(early.reversed())) == -8)
    }

    @Test func stopsKeepTheirAttackAndVowelsGetMoreOverlap() {
        func length(_ phone: Phone) -> Int {
            Concatenator.overlap(phone, period: 80, rate: 16_000)
        }
        #expect(length(.K) < length(.S))
        #expect(length(.S) < length(.M))
        #expect(length(.M) < length(.AA))
        #expect(length(.sil) == 80)
    }

    @Test func contextualSplicesPreserveDurationAndEpochOrder() {
        var database = ToyVoice.make()
        database.epochs = Array(stride(from: 0, to: database.pool.count, by: 80)).map(UInt32.init)
        var renderer = Concatenator(database: database)
        let path: [Int32] = [0, 1, 6, 7]
        let baseline = renderer.renderDetailed(path)
        let natural = renderer.render([0, 1, 2, 3])
        renderer.bidirectionalSearch = true
        renderer.phonemeFades = true
        let result = renderer.renderDetailed(path)
        #expect(renderer.render([0, 1, 2, 3]) == natural)
        #expect(result.samples.count == baseline.samples.count)
        #expect(result.unitBoundaries == baseline.unitBoundaries)
        #expect(result.joins.count == 1)
        #expect(result.epochs == result.epochs.sorted())
        #expect(Set(result.epochs).count == result.epochs.count)
        #expect(result.epochs.allSatisfy { result.samples.indices.contains($0) })
        #expect(renderer.render(path) == result.samples)
    }

    @Test func switchingBackRestoresTheBalancedPreset() {
        var s = ApprovedSettingsTests().synthesizer()
        s.useContextualSettings()
        #expect(s.concatenator.bidirectionalSearch && s.concatenator.phonemeFades)
        s.useBalancedSettings()
        #expect(!s.concatenator.bidirectionalSearch && !s.concatenator.phonemeFades)
    }
}

@Suite("Pitch across words")
struct WordPitchTests {
    let rate = 16_000.0
    func signal(_ endHz: Double) -> [Float] {
        (0..<3200).map { i in
            let hz = i < 1600 ? 200.0 : endHz
            return Float(0.25 * sin(2 * Double.pi * hz * Double(i - 1600) / rate))
        }
    }

    func smooth(_ input: [Float], question: Bool = false, sameWord: Bool = false) -> [Float] {
        var audio = input
        var phones = [TargetPhone(phone: .AA, word: 0), TargetPhone(phone: .L, word: sameWord ? 0 : 1),
                      TargetPhone(phone: .IY, word: sameWord ? 0 : 1)]
        Synthesizer.assignPhrasePositions(&phones, endings: Array(repeating: question ? .question : .major, count: 3))
        Synthesizer.smoothWordPitch(&audio, phones: phones, edges: [0, 1200, 2000, 3200],
                                    joinUnits: [1], centres: [1600], rate: rate, strength: 1)
        return audio
    }

    @Test func switchingBackKeepsContextualJoinsButRestoresRecordedPitch() {
        var s = ApprovedSettingsTests().synthesizer()
        s.useConnectedSettings()
        #expect(s.wordPitchSmoothing > 0)
        s.useContextualSettings()
        #expect(s.wordPitchSmoothing == 0)
        #expect(s.concatenator.bidirectionalSearch && s.concatenator.phonemeFades)
    }

    @Test func longFinalQuestionWordIsProtectedBeforeTheRise() {
        var phones = [TargetPhone(phone: .AA, word: 0), TargetPhone(phone: .L, word: 1)]
        phones += Array(repeating: TargetPhone(phone: .IY, word: 1), count: 6)
        Synthesizer.assignPhrasePositions(&phones, endings: Array(repeating: .question, count: phones.count))
        let original = signal(230)
        var samples = original
        Synthesizer.smoothWordPitch(&samples, phones: phones, edges: [0, 1200, 2000, 2500, 2600, 2700, 2800, 3000, 3200],
                                    joinUnits: [1], centres: [1600], rate: rate, strength: 1)
        #expect(samples == original)
    }

    @Test func leavesNaturalAndUnreliablePitchAlone() {
        for hz in [0.0, 200, 205, 310] {
            let input = signal(hz)
            #expect(smooth(input) == input)
        }
        let input = signal(230)
        #expect(smooth(input, question: true) == input)
        #expect(smooth(input, sameWord: true) == input)
    }

    @Test func reducesBothRisingAndFallingStepsLocally() throws {
        func jump(_ audio: [Float]) throws -> Double {
            var c = YINPitchTracker.Configuration()
            c.minimumFrequency = 100
            func hz(_ index: Int) throws -> Double {
                let window = MonoAudio(samples: Array(audio[index..<(index + 330)]), sampleRate: rate)
                return try #require(YINPitchTracker(configuration: c).track(window).first?.frequency)
            }
            return try abs(log2(hz(1664) / hz(1206)))
        }
        for hz in [170.0, 230] {
            let input = signal(hz), output = smooth(input)
            #expect(output.count == input.count)
            #expect(output.prefix(880) == input.prefix(880))
            #expect(output.suffix(880) == input.suffix(880))
            let before = try jump(input), after = try jump(output)
            #expect(after < before && after > 0)
        }
    }
}
