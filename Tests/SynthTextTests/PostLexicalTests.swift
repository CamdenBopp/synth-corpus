import Testing
@testable import SynthText

@Suite("Post-lexical rules")
struct PostLexicalTests {
    static func word(_ text: String, _ phones: String) -> PhonemizedWord {
        PhonemizedWord(text: text, phones: phones.split(separator: " ").compactMap { StressedPhone(arpabet: $0) }, source: .lexicon)
    }
    static let the = word("the", "DH AH0")

    static func pron(_ phrases: [PhonemizedPhrase]) -> [String] {
        phrases.flatMap(\.words).map { $0.phones.map(\.description).joined(separator: " ") }
    }

    @Test func theBeforeAVowelIsThee() {
        let out = Phonemizer.theBeforeVowels([PhonemizedPhrase(words: [Self.the, Self.word("apple", "AE1 P AH0 L"),
                                                                        Self.word("The", "DH AH0"), Self.word("time", "T AY1 M")],
                                                               ending: .major)])
        #expect(Self.pron(out) == ["DH IY0", "AE1 P AH0 L", "DH AH0", "T AY1 M"])
    }

    @Test func looksIntoTheNextPhraseAndLeavesTheLastWord() {
        let out = Phonemizer.theBeforeVowels([PhonemizedPhrase(words: [Self.word("of", "AH1 V"), Self.the], ending: .minor),
                                              PhonemizedPhrase(words: [Self.word("eleventh", "IH0 L EH1 V AH0 N TH"), Self.the], ending: .major)])
        #expect(Self.pron(out) == ["AH1 V", "DH IY0", "IH0 L EH1 V AH0 N TH", "DH AH0"])
    }

    @Test func onlyTheWordThe() {
        let out = Phonemizer.theBeforeVowels([PhonemizedPhrase(words: [Self.word("a", "AH0"), Self.word("apple", "AE1 P AH0 L"),
                                                                        Self.word("then", "DH EH1 N"), Self.word("eat", "IY1 T")],
                                                               ending: .major)])
        #expect(Self.pron(out) == ["AH0", "AE1 P AH0 L", "DH EH1 N", "IY1 T"])
    }

    @Test func capitalizedAndAtTheEnd() {
        let out = Phonemizer.theBeforeVowels([PhonemizedPhrase(words: [Self.word("The", "DH AH0"), Self.word("end", "EH1 N D"),
                                                                        Self.word("of", "AH1 V"), Self.the, Self.word("hour", "AW1 ER0")],
                                                               ending: .major)])
        #expect(Self.pron(out) == ["DH IY0", "EH1 N D", "AH1 V", "DH IY0", "AW1 ER0"])
    }

    @Test func aWordWithNoPhonesIsNotAVowel() {
        let out = Phonemizer.theBeforeVowels([PhonemizedPhrase(words: [Self.the, Self.word("x", "")], ending: .major)])
        #expect(Self.pron(out) == ["DH AH0", ""])
    }
}
