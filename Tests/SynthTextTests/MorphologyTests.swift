import Testing
@testable import SynthText

@Suite("Morphological fallback")
struct MorphologyTests {
    static let lexicon = Lexicon(cmudict: """
    vend V EH1 N D
    impute IH0 M P Y UW1 T
    bone B OW1 N
    bon B AA1 N
    plan P L AE1 N
    smash S M AE1 SH
    number N AH1 M B ER0
    beautiful B Y UW1 T AH0 F AH0 L
    paroxysm P EH1 R AH0 K S IH2 Z AH0 M
    box B AA1 K S
    wait W EY1 T
    cold K OW1 L D
    bath B AE1 TH
    pass P AE1 S
    passe P AE0 S EY1
    ed EH1 D
    """)

    static func pron(_ word: String, compounds: Bool = false) -> String? {
        var p = Phonemizer(lexicon: lexicon, letterToSound: LetterToSound.train(lexicon: Lexicon()))
        p.compounds = compounds
        return p.morphological(word, depth: Phonemizer.morphologyDepth)?.map(\.description).joined(separator: " ")
    }

    @Test func pastTenseAllomorphs() {
        #expect(Self.pron("vended") == "V EH1 N D IH0 D")
        #expect(Self.pron("waited") == "W EY1 T IH0 D")
        #expect(Self.pron("smashed") == "S M AE1 SH T")
        #expect(Self.pron("boned") == "B OW1 N D")        // silent-e stem before "bon"
        #expect(Self.pron("planned") == "P L AE1 N D")    // undoubled
    }

    @Test func otherSuffixes() {
        #expect(Self.pron("imputing") == "IH0 M P Y UW1 T IH0 NG")
        #expect(Self.pron("smashers") == "S M AE1 SH ER0 Z")
        #expect(Self.pron("numberless") == "N AH1 M B ER0 L AH0 S")
        #expect(Self.pron("beautifully") == "B Y UW1 T AH0 F AH0 L IY0")
        #expect(Self.pron("paroxysms") == "P EH1 R AH0 K S IH2 Z AH0 M Z")
        #expect(Self.pron("boxes") == "B AA1 K S IH0 Z")
        #expect(Self.pron("passes") == "P AE1 S IH0 Z")   // "es" before "s" (not passe + s)
    }

    @Test func refusesWhatItCannotBuild() {
        #expect(Self.pron("passs") == nil)        // no plural "s" after "s"
        #expect(Self.pron("vendes") == nil)       // "es" only after a sibilant
        #expect(Self.pron("eded") == nil)         // stem too short
        #expect(Self.pron("coldbath") == nil)     // compounds are off by default
        #expect(Self.pron("coldbath", compounds: true) == "K OW1 L D B AE2 TH")
    }
}
