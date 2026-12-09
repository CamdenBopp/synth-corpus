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
        #expect(s.codaStopGainDB == Synthesizer.approvedCodaStopGainDB && s.codaStopGainDB > 0)
        #expect(s.selector.weights.joinLocationNucleusOnly)
        #expect(!s.modification.enabled)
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
