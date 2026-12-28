import Testing
@testable import SynthText
@testable import SynthVoice

@Suite("Contextual acoustic targets")
struct AcousticTargetTests {
    private func fixture() -> UnitSelector {
        let phrases = (0..<60).map { n -> [(Phone, Int?, Int)] in
            [(.sil,nil,200), (n < 30 ? .S : .M,nil,100), (.UW,1,160), (.T,nil,100), (.sil,nil,200)]
        }
        var units = DurationFixture.units(phrases)
        for i in units.indices {
            let v: Float = units[i].utterance < 30 ? -3 : 3
            let edge = JoinFeatures(cepstrum: Array(repeating: v, count: 13), f0: 178)
            if units[i].left == .UW { units[i].startJoin = edge }
            if units[i].right == .UW { units[i].endJoin = edge }
        }
        return UnitSelector(database: UnitDatabase(sampleRate: 16000, units: units, pool: PCMPool(samples: [])))
    }

    @Test func spectralContextChangesPreferredToken() throws {
        var selector = fixture()
        selector.prepareAcousticTargets()
        let model = try #require(selector.acousticTargets)
        let unitA = selector.database.units[2], unitB = selector.database.units[122]
        for first in [Phone.S, .M] {
            let target = DiphoneTarget.sequence([TargetPhone(phone: first), TargetPhone(phone: .UW, stress: 1), TargetPhone(phone: .T)])[1]
            let pair = model.predict(target)
            #expect((pair.cost(unitA) < pair.cost(unitB)) == (first == .S))
        }
        #expect(model.seam(selector.database.units[1],unitB) > 0)
        #expect(model.seam(selector.database.units[1],unitA) == 0)
        #expect(model.predict(.ZH,nil,nil,nil).scale == .zero)
    }

    @Test func shortStressedVowelIsScoredEvenInARecordedRun() {
        var phrases = Array(repeating: DurationFixture.lengthening, count: 25)
        phrases[0][1].2 = 40
        let units = DurationFixture.units(phrases)
        var selector = UnitSelector(database: UnitDatabase(sampleRate: 16000, units: units, pool: PCMPool(samples: [])))
        #expect(selector.joinCost(0,1) == 0)
        selector.weights.shortNucleus = 10
        #expect(selector.joinCost(0,1,minimum: 80) > 0)
        #expect(selector.joinCost(4,5,minimum: 80) == 0)
    }

    @Test func disabledModelIsNeutralAndEnabledSelectionRepeats() {
        var selector = fixture()
        let targets = DiphoneTarget.sequence([Phone.sil,.S,.UW,.T,.sil].map { TargetPhone(phone: $0) })
        let old = selector.select(targets)
        selector.prepareAcousticTargets()
        #expect(selector.select(targets).units == old.units)
        #expect(selector.select(targets).cost == old.cost)
        selector.weights.spectralTarget = 2
        selector.weights.spectralJoin = 1
        let trial = selector.select(targets)
        #expect(trial.cost.isFinite)
        #expect(selector.select(targets).units == trial.units)
        #expect(selector.select(targets).cost == trial.cost)
    }
}

@Suite("Clarity timing")
struct ClarityTimingTests {
    @Test func rateRedistributionKeepsTotal() throws {
        let phones = [Phone.sil, .V, .AE, .T, .sil].map { TargetPhone(phone: $0) }
        let edges = [0, 2000, 2400, 4300, 4800, 8000]
        let anchors = try #require(Synthesizer.clarityAnchors(phones: phones, edges: edges, sampleRate: 10000, rate: 1.6, strength: 1))
        #expect(anchors.last?.output == 5000)
        #expect(anchors[2].output - anchors[1].output > 250)
        #expect(anchors[1].output < 1250)
        #expect(Synthesizer.clarityAnchors(phones: phones, edges: edges, sampleRate: 10000, rate: 1, strength: 1) == nil)
        #expect(Synthesizer.clarityAnchors(phones: phones, edges: [0,100], sampleRate: 10000, rate: 1.6, strength: 1) == nil)
    }

    @Test func keepsNonquietOnsetAfterMinorPause() {
        var x = [Float](repeating: 0, count: 1000)
        x[710] = 0.5
        var edges = [0, 100, 800, 1000], joins = [850]
        Synthesizer.trimQuietBreaks(&x, edges: &edges, joins: &joins, minor: [1], rate: 1000, allowPartial: true)
        #expect(x.count < 500)
        #expect(x[edges[2] - 90] == 0.5)
        #expect(joins[0] == edges[2] + 50)
        #expect(edges.last == x.count)
    }

    @Test func distinguishesWeakAndStressedTargets() {
        let units = DurationFixture.units(Array(repeating: DurationFixture.lengthening, count: 25))
        var selector = UnitSelector(database: UnitDatabase(sampleRate: 16000, units: units, pool: PCMPool(samples: [])))
        selector.weights.shortNucleus = 12
        var target = DiphoneTarget.sequence([TargetPhone(phone: .AA, stress: 1), TargetPhone(phone: .M)])[0]
        #expect(selector.nucleus(target).minimum > 0)
        target.leftWord = WordKeyFile.key("to")
        #expect(selector.nucleus(target).minimum == 0)
    }
}

extension AcousticTargetTests {
    @Test func aPitchEstimateAloneDoesNotGuaranteeAnAudibleFricative() throws {
        let sentence: [(Phone,Int?,Int)] = [(.sil,nil,100),(.EY,1,100),(.V,nil,100),(.B,nil,100),(.sil,nil,100)]
        let units = DurationFixture.units(Array(repeating: sentence,count: 24))
        var samples = [Int16](repeating: 0,count: 24*500)
        for i in units.indices where units[i].left == .V && i != 2 {
            samples[units[i].start + 10] = 1200
        }
        let db = UnitDatabase(sampleRate: 16000, units: units, pool: PCMPool(samples: samples))
        var selector = UnitSelector(database: db)
        selector.prepareAcousticTargets()
        let model = try #require(selector.acousticTargets)
        #expect(model.weakCoda[2] == 1)
        #expect(model.weakCoda[6] == nil)
    }
}

extension AcousticTargetTests {
    @Test func extraRiseCostOnlyAffectsYesNoEndings() {
        var selector = fixture()
        selector.weights.modelPitch = true
        var p = PhrasePosition(fromStart: 20, fromEnd: 0, utteranceFinal: true, stressed: true)
        p.modelHz = 240
        let base = selector.pitchMismatch(160, p, .OW)
        #expect(base > 0)
        selector.weights.questionRiseWeight = 2
        #expect(selector.pitchMismatch(160, p, .OW) == base)
        p.question = true
        let raised = selector.pitchMismatch(160, p, .OW)
        selector.weights.questionRiseWeight = 1
        #expect(raised == 2 * selector.pitchMismatch(160, p, .OW))
    }
}

extension AcousticTargetTests {
    @Test func softFloorProtectsHiatusButNotEveryFunctionWord() {
        var selector = fixture()
        selector.weights.articulation = 1
        selector.weights.shortNucleus = 16
        var p = TargetPhone(phone: .UW, stress: 1, word: 0)
        p.wordKey = WordKeyFile.key("to")
        let start = [TargetPhone(phone: .T, word: 0), p]
        let hiatus = DiphoneTarget.sequence(start + [TargetPhone(phone: .OW, word: 1)])[1]
        let consonant = DiphoneTarget.sequence(start + [TargetPhone(phone: .M, word: 1)])[1]
        #expect(selector.nucleus(hiatus).minimum >= 900)
        #expect(selector.nucleus(consonant).minimum == 0)
        selector.weights.articulation = 0
        #expect(selector.nucleus(hiatus).minimum == 0)
    }

    @Test func recognizesStopPlacementAcrossWords() {
        let phones = [TargetPhone(phone: .EH, word: 0), TargetPhone(phone: .D, word: 0),
                      TargetPhone(phone: .IY, word: 1), TargetPhone(phone: .M, word: 1)]
        let t = DiphoneTarget.sequence(phones)
        #expect(t[0].endsWord && t[2].beginsWord)
        #expect(!t[1].endsWord && !t[1].beginsWord && t[1].context.wordBoundary)
        let tokens: [(Phone, Int?, Int)] = [(.sil,nil,200),(.EH,1,120),(.D,nil,60),(.IY,1,100),(.sil,nil,200)]
        var units = DurationFixture.units([tokens])
        units[2].context.wordBoundary = false
        var selector = UnitSelector(database: UnitDatabase(sampleRate: 16000, units: units, pool: PCMPool(samples: [])))
        let before = selector.targetCost(2,t[1])
        selector.weights.wordEdges = 3
        #expect(selector.targetCost(2,t[1]) > before)
    }

    @Test func compactOnlySilenceAndPreserveAlignment() {
        var x = [Float](repeating: 0, count: 16000)
        var edges = [0,3000,4000,11000,12000,16000], joins = [3500,11500]
        let phones = [Phone.sil,.S,.sil,.T,.sil].map { TargetPhone(phone: $0) }
        for i in [2850,3500,4450,10200,11500,12150] { x[i] = 0.3 }
        Synthesizer.compactQuietPauses(&x, edges: &edges, joins: &joins, phones: phones, rate: 10000)
        #expect(edges == [0,550,1550,5450,6450,9450])
        #expect(joins == [1050,5950])
        #expect(x.count == edges.last)
        #expect(joins.allSatisfy { x[$0] == 0.3 })
        #expect(x.filter { $0 != 0 }.count == 6)
    }

    @Test func pauseCompactionSkipsContinuousAudioAndBadSpans() {
        var x = [Float](repeating: 0.02, count: 16000)
        var edges = [0,4000,12000,16000], joins = [4500]
        let phones = [Phone.sil,.K,.sil].map { TargetPhone(phone: $0) }
        Synthesizer.compactQuietPauses(&x, edges: &edges, joins: &joins, phones: phones, rate: 10000)
        #expect(edges == [0,4000,12000,16000])
        edges = [0,8000,2000,16000]
        Synthesizer.compactQuietPauses(&x, edges: &edges, joins: &joins, phones: phones, rate: 10000)
        #expect(x.count == 16000 && joins == [4500])
    }

    @Test func flowIsOptInAndResetsCleanly() {
        let lexicon = Lexicon()
        let front = Phonemizer(lexicon: lexicon, letterToSound: LetterToSound.train(lexicon: lexicon))
        var s = Synthesizer(selector: fixture(), phonemizer: front)
        s.useClaritySettings()
        let original = s.selector.weights.questionRiseWeight
        s.useFlowSettings()
        #expect(s.flowEnabled && s.selector.weights.articulation > 0)
        #expect(s.selector.weights.questionRiseWeight == original)
        s.useClaritySettings()
        #expect(!s.flowEnabled && s.selector.weights.wordEdges == 0 && s.selector.weights.articulation == 0)
    }
}

extension AcousticTargetTests {
    @Test func contrastDetectsAConsonantResemblingAnotherClass() throws {
        let s: [(Phone, Int?, Int)] = [(.sil,nil,100), (.S,nil,100), (.M,nil,100), (.sil,nil,100)]
        var units = DurationFixture.units(Array(repeating: s, count: 50))
        for i in units.indices {
            var coefficients = Array(repeating: Float(0), count: 13)
            coefficients[1] = units[i].left == .M || i == 1 ? 2 : -2
            coefficients[0] = i == 4 ? 100 : 0
            units[i].startJoin = JoinFeatures(cepstrum: coefficients, f0: nil)
        }
        var selector = UnitSelector(database: UnitDatabase(sampleRate: 16000, units: units, pool: PCMPool(samples: [])))
        selector.prepareContrast()
        let a = try #require(selector.acousticTargets?.ambiguity)
        #expect(a.count == units.count)
        #expect(a[1].x > a[4].x)
        #expect(a[4].x == 0)
        selector.prepareContrast()
        #expect(a == selector.acousticTargets?.ambiguity)
    }

    @Test func compoundStressPreservesOtherReadings() {
        let lexicon = Lexicon(cmudict: "emails IY0 M EY1 L Z\n")
        let front = Phonemizer(lexicon: lexicon, letterToSound: LetterToSound.train(lexicon: Lexicon()))
        var phrases = front.phonemize("Emails.")
        Synthesizer.compoundStress(&phrases)
        #expect(phrases.first?.words.first?.phones == [StressedPhone(.IY, stress: 1), StressedPhone(.M),
            StressedPhone(.EY, stress: 2), StressedPhone(.L), StressedPhone(.Z)])
        guard !phrases.isEmpty && !phrases[0].words.isEmpty else { return }
        phrases[0].words[0].phones = [StressedPhone(.AH, stress: 1)]
        let original = phrases
        Synthesizer.compoundStress(&phrases)
        #expect(phrases == original)
    }
}

extension AcousticTargetTests {
    @Test func releaseProtectionIsContextual() {
        let selector = fixture()
        func target(_ right: Phone, _ stress: Int) -> DiphoneTarget {
            DiphoneTarget.sequence([TargetPhone(phone: .EH, stress: 1, word: 0), TargetPhone(phone: .D, word: 0),
                                    TargetPhone(phone: right, stress: stress, word: 1)])[1]
        }
        #expect(selector.articulationFloor(target(.IY,1)) > 0)
        #expect(selector.articulationFloor(target(.IY,0)) == 0)
        #expect(selector.articulationFloor(target(.AY,1)) == 0)
    }

    @Test func reducedSyllablesProtectTheArticleWithoutSlowingCommonLinks() {
        let selector = fixture()
        func target(_ vowel: Phone) -> DiphoneTarget {
            DiphoneTarget.sequence([TargetPhone(phone: vowel, word: 0), TargetPhone(phone: .N, word: 0),
                                    TargetPhone(phone: .DH, word: 1), TargetPhone(phone: .AH, word: 1),
                                    TargetPhone(phone: .S, word: 2)])[3]
        }
        #expect(selector.articulationFloor(target(.AH)) > 0)
        #expect(selector.articulationFloor(target(.IH)) == 0)
    }
}
