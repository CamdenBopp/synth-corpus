import Foundation
import Testing
@testable import SynthText
@testable import SynthVoice

@Suite("Refined hybrid")
struct VoiceBalanceTests {
    let n = 2205

    @Test func localLevels() {
        let phones = [Phone.AA, .EH, .OW, .IY, .AE].map { TargetPhone(phone: $0, stress: 1) }
        let levels: [Float] = [0.1, 0.1, 0.4, 0.1, 0.1]
        var x = levels.flatMap { Array(repeating: $0, count: n) }
        let edges = (0...5).map { $0*n }
        Synthesizer.balanceVoice(&x, phones: phones, edges: edges, rate: 22050)
        #expect(x.count == 5*n)
        #expect(x[2*n+n/2] < 0.3 && x[2*n+n/2] > 0.2)
        #expect(x[n/2] == 0.1 && x[4*n+n/2] == 0.1)
        #expect(abs(x[2*n-1]/0.1 - x[2*n]/0.4) < 0.0001)
    }

    @Test func noiseAndSilence() {
        let sharp: [Float] = (0..<n).map { $0.isMultiple(of: 2) ? 0.1 : -0.1 }
        let quiet = Array(repeating: Float(0), count: n)
        var x = sharp + quiet + Array(repeating: Float(0.1), count: n)
        let phones = [Phone.S, .sil, .IY].map { TargetPhone(phone: $0) }
        Synthesizer.balanceVoice(&x, phones: phones, edges: [0,n,2*n,3*n], rate: 22050)
        #expect(abs(x[n/2]) < 0.08)
        #expect(x[0] == sharp[0] && x[n-1] == sharp[n-1])
        #expect(x[n..<2*n].allSatisfy { $0 == 0 })
        #expect(x.last == 0.1)
    }

    @Test func preserveOtherPronunciations() {
        var phrases = Phonemizer(lexicon: Lexicon(cmudict: "unread AH0 N R EH1 D"),
                                 letterToSound: LetterToSound.train(lexicon: Lexicon())).phonemize("Unread.")
        Synthesizer.clarifyPrefix(&phrases)
        #expect(phrases.first?.words.first?.phones.first?.stress == 2)
        phrases[0].words[0].phones[0].stress = 1
        Synthesizer.clarifyPrefix(&phrases)
        #expect(phrases[0].words[0].phones[0].stress == 1)
    }
}

extension VoiceBalanceTests {
    @Test func voicedCodaBeforeStop() {
        let source = PitchFixture.units([[(.V, nil), (.B, nil)], [(.V, 175), (.B, nil)]])
        var selector = UnitSelector(database: UnitDatabase(sampleRate: 22050, units: source, pool: PCMPool(samples: [])))
        let target = DiphoneTarget.sequence([TargetPhone(phone: .V, word: 0), TargetPhone(phone: .B, word: 1)])[0]
        var voiceless = target
        voiceless.right = .T
        let unmodified = selector.targetCost(0, voiceless)
        let old = [selector.targetCost(0,target), selector.targetCost(1,target)]
        selector.weights.codaVoicing = 6
        #expect(selector.targetCost(0,target) == old[0] + 6)
        #expect(selector.targetCost(1,target) == old[1])
        #expect(selector.targetCost(0, voiceless) == unmodified)
    }
}
