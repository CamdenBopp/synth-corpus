import Foundation
import Testing
@testable import SynthText
@testable import SynthVoice

@Suite("Approved settings (clip M)")
struct ApprovedSettingsTests {
    func synthesizer() -> Synthesizer {
        let units = PitchFixture.units([PitchFixture.falling])
        let phonemizer = Phonemizer(lexicon: Lexicon(), letterToSound: LetterToSound.train(lexicon: Lexicon()))
        return Synthesizer(database: UnitDatabase(sampleRate: 16_000, units: units, pool: PCMPool(samples: [])), phonemizer: phonemizer)
    }

    @Test("Sets clip M's selection and front-end settings, with no signal modification")
    func settings() {
        var s = synthesizer()
        s.modification.enabled = true
        s.useApprovedSettings()
        #expect(s.intonationSpread == 2)
        #expect(s.selector.weights.modelPitch)
        #expect(s.selector.weights.pitchTolerance == 2)
        #expect(s.selector.weights.joinLocation == 0.5)
        #expect(s.concatenator.boundaryJoinPhones == [.S, .SH, .F, .TH])
        #expect(s.padTrailingSilence)
        #expect(s.silenceEdges)
        #expect(s.selector.weights.fricativeVoicing == Synthesizer.approvedFricativeVoicing)
        #expect(s.selector.weights.vVoiceBarTarget == Synthesizer.approvedVVoiceBarTarget)
        #expect(s.phonemizer.theBeforeVowel)
        #expect(s.phonemizer.morphology)
        #expect(s.selector.weights.otherWord == Synthesizer.approvedOtherWord && s.selector.weights.otherWord > 0)
        #expect(s.selector.weights.outerContext == Synthesizer.approvedOuterContext && s.selector.weights.outerContext > 0)
        #expect(s.codaStopGainDB == Synthesizer.approvedCodaStopGainDB && s.codaStopGainDB > 0)
        #expect(s.selector.weights.joinLocationNucleusOnly)
        #expect(!s.modification.enabled)
    }

    @Test func fluentSettingsPreserveRecordedAudioAndLegacyPreset() {
        var s = synthesizer()
        s.useApprovedSettings()
        #expect(s.selector.weights.splice == 0 && s.selector.weights.bridgePitch == 0)
        s.useFluentSettings()
        #expect(s.selector.weights.splice > 0 && s.selector.weights.bridgePitch > 0)
        #expect(s.intonationSpread == 1.5)
        #expect(!s.modification.enabled && !s.silenceInnerPauses)
        s.useApprovedSettings()
        #expect(s.selector.weights.splice == 0 && s.selector.weights.bridgePitch == 0)
        #expect(s.selector.weights.joinPitch == UnitSelector.Weights().joinPitch)
        #expect(s.intonationSpread == Synthesizer.approvedIntonationSpread)
    }

    @Test func smoothSplicesAreSpecificToTheSmoothPreset() {
        var s = synthesizer()
        s.useSmoothSettings()
        #expect(s.concatenator.adaptiveFade && s.concatenator.levelMatch > 0)
        s.useFluentSettings()
        #expect(!s.concatenator.adaptiveFade && s.concatenator.levelMatch == 0)
    }

    @Test("Models the voice lacks stay off")
    func missingModels() {
        var s = synthesizer()
        s.useApprovedSettings()
        #expect(!s.useIntonationModel && !s.useDurationPredictor && !s.usePhraseBreaks)
    }

    @Test("Models the voice has are switched on")
    func presentModels() {
        var s = synthesizer()
        let leaf = RegressionTree(nodes: [.init(feature: -1, threshold: 0, left: -1, right: -1, value: 0)])
        s.phraseBreaks = PhraseBreakModel(tree: leaf, threshold: 0.2, pauseSeconds: 0.3)
        s.durationPredictor = DurationPredictor(tree: leaf, sampleRate: 16_000)
        s.intonation = IntonationModel(referenceHz: 200, tree: leaf)
        s.useApprovedSettings()
        #expect(s.usePhraseBreaks && s.useDurationPredictor && s.useIntonationModel)
    }
}

@Suite("Balanced speech")
struct BalancedSpeechTests {
    @Test func onlyQuietBreaksShrinkAndLaterOffsetsFollow() {
        var samples = [Float](repeating: 0, count: 800)
        samples[570] = 0.1
        var edges = [0, 100, 400, 500, 700, 800]
        var joins = [50, 250, 415, 570]
        Synthesizer.trimQuietBreaks(&samples, edges: &edges, joins: &joins, minor: [1, 3], rate: 1000)
        #expect(edges == [0, 100, 210, 310, 510, 610])
        #expect(joins == [50, 155, 225, 380])
        #expect(samples.count == 610 && samples[380] == 0.1)
    }

    @Test func strongSibilantAndLongFinalKAreReduced() {
        let phones = [Phone.AA, .S, .UW, .K, .sil].map { TargetPhone(phone: $0) }
        var samples = [Float](repeating: 0.08, count: 700)
        for i in 100..<300 { samples[i] = 0.2 }
        Synthesizer.balanceConsonants(&samples, phones: phones, edges: [0, 100, 300, 400, 550, 700], rate: 1000)
        #expect(samples[200] < 0.15 && samples[470] < 0.06)
        #expect(samples[50] == 0.08 && samples[350] == 0.08)
        #expect(samples[100] == 0.2 && samples[549] == 0.08)
    }

    @Test func onlySilentPartOfLongClosureIsTrimmed() {
        let phones = [Phone.ER, .K, .sil].map { TargetPhone(phone: $0) }
        var samples = [Float](repeating: 0.1, count: 400)
        for k in 100..<190 { samples[k] = 0 }
        var edges = [0, 160, 310, 400], joins = [60, 170, 210]
        Synthesizer.trimStopClosures(&samples, edges: &edges, joins: &joins, phones: phones, rate: 1000)
        #expect(edges == [0, 125, 260, 350])
        #expect(joins == [60, 125, 160])
        #expect(samples[139] == 0 && samples[140] == 0.1)
    }

    @Test func softInteriorWordGainsAtMostThreeDecibels() {
        let phones = (0..<3).map { TargetPhone(phone: .AA, word: $0) }
        var samples = [Float](repeating: 0.04, count: 600)
        Synthesizer.balanceConsonants(&samples, phones: phones, edges: [0, 200, 400, 600], rate: 1000)
        #expect(samples[100] == 0.04 && samples[500] == 0.04)
        #expect(abs(samples[300] - 0.0565) < 0.0001)
    }

    @Test func missingPitchCostsMoreOnlyOnRisingVowels() {
        var s = ApprovedSettingsTests().synthesizer()
        s.useSmoothSettings()
        let q = PhrasePosition(fromStart: 4, fromEnd: 0, utteranceFinal: true, question: true, stressed: false)
        var statement = q
        statement.question = false
        let before = s.selector
        s.useBalancedSettings()
        #expect(s.selector.pitchMismatch(nil, q, .OW) > before.pitchMismatch(nil, q, .OW))
        #expect(s.selector.pitchMismatch(nil, q, .N) == before.pitchMismatch(nil, q, .N))
        #expect(s.selector.pitchMismatch(nil, statement, .OW) == before.pitchMismatch(nil, statement, .OW))
    }
}
