import Testing
@testable import SynthText

@Suite("Letter-to-sound nucleus guard")
struct NucleusGuardTests {
    /// "o" is AA everywhere except between two x's, where the toy dictionary
    /// makes it silent; "axoxa" then loses its middle syllable unless the
    /// guard backs off to a context that gives the "o" a vowel.
    @Test func aVowelGroupLeftSilentBacksOffToAVowel() {
        let lexicon = Lexicon(cmudict: """
        xox K S
        xoxx K S K S
        bo B AA1
        lo L AA1
        so S AA1
        bob B AA1 B
        """)
        var lts = LetterToSound.train(lexicon: lexicon)
        #expect(!lts.pronounce("xoxb").contains { $0.phone.isVowel })
        lts.nucleusGuard = true
        #expect(lts.pronounce("xoxb").map(\.phone).contains(.AA))
        // A silent final e stays silent.
        #expect(LetterToSound.vowelGroups(LetterToSound.codes("bake")).count == 1)
        #expect(LetterToSound.vowelGroups(LetterToSound.codes("baked")).count == 1)
        #expect(LetterToSound.vowelGroups(LetterToSound.codes("weybridge")).count == 2)
    }

    @Test func finalSmGetsASchwa() {
        let z = StressedPhone(.Z), m = StressedPhone(.M), s = StressedPhone(.S)
        #expect(LetterToSound.syllabicM("prism", [StressedPhone(.P), z, m]) == 2)
        #expect(LetterToSound.syllabicM("spasms", [s, z, m, z]) == 2)
        #expect(LetterToSound.syllabicM("storm", [s, StressedPhone(.R), m]) == nil)
    }

    @Test func vowellessWordsAreSpelled() {
        let lexicon = Lexicon(cmudict: "m EH1 M\ns EH1 S\na EY1\n")
        var p = Phonemizer(lexicon: lexicon, letterToSound: LetterToSound.train(lexicon: Lexicon()))
        #expect(p.pronounce("mss")?.phones.isEmpty ?? true)
        p.spellVowelless = true
        #expect(p.pronounce("mss")?.phones.map(\.phone) == [.EH, .M, .EH, .S, .EH, .S])
        #expect(p.spelledOut("mass") == nil)
    }
}
