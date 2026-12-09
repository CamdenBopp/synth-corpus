import Foundation
import Testing
@testable import SynthText

@Suite("Lexicon")
struct LexiconTests {
    let sample = """
    'bout B AW1 T
    read R EH1 D
    read(2) R IY1 D
    aalborg AO1 L B AO0 R G # place, danish
    broken X1 Y
    """

    @Test("Parses variants in order and strips comments")
    func parse() {
        let lexicon = Lexicon(cmudict: sample)
        #expect(lexicon.pronunciations(of: "read").map { $0.map(\.description) } == [["R", "EH1", "D"], ["R", "IY1", "D"]])
        #expect(lexicon.pronunciations(of: "Aalborg").count == 1)
        #expect(lexicon.pronunciations(of: "'bout").first?.first == StressedPhone(.B))
    }

    @Test("Bad lines are reported, not silently dropped")
    func issues() {
        let lexicon = Lexicon(cmudict: sample)
        #expect(lexicon.issues.map(\.line) == [5])
        #expect(lexicon.pronunciations(of: "broken").isEmpty)
    }

    @Test("Stress must match vowel-ness")
    func stressRules() {
        #expect(StressedPhone(arpabet: "AH") == nil)
        #expect(StressedPhone(arpabet: "K1") == nil)
        #expect(StressedPhone(arpabet: "AH3") == nil)
        #expect(StressedPhone(arpabet: "ER0") == StressedPhone(.ER, stress: 0))
    }
}

@Suite("Letter to sound")
struct LetterToSoundTests {
    // A toy dictionary with a regular rule: "c" is K before a/o/u, S before e/i.
    let toy = Lexicon(cmudict: """
    cat K AE1 T
    cot K AA1 T
    cut K AH1 T
    cell S EH1 L
    cite S AY1 T
    city S IH1 T IY0
    cent S EH1 N T
    cod K AA1 D
    cop K AA1 P
    cap K AE1 P
    tax T AE1 K S
    box B AA1 K S
    fox F AA1 K S
    """)

    @Test("Reproduces its training words exactly")
    func memorises() {
        let model = LetterToSound.train(lexicon: toy)
        for word in toy.entries.keys {
            #expect(toy.pronunciations(of: word).contains(model.pronounce(word)), "\(word) -> \(model.pronounce(word))")
        }
    }

    @Test("Generalises a context rule to an unseen word")
    func generalises() {
        let model = LetterToSound.train(lexicon: toy, holdOut: { $0 == "cod" || $0 == "cent" })
        #expect(model.pronounce("cod").first == StressedPhone(.K))
        #expect(model.pronounce("cent").first == StressedPhone(.S))
    }

    @Test("A letter can emit two phones")
    func pairs() {
        let model = LetterToSound.train(lexicon: toy)
        #expect(model.pronounce("tax").map(\.description) == ["T", "AE1", "K", "S"])
    }
}

@Suite("Lexicon byte parser")
struct LexiconByteParserTests {
    static let edgeCases = """
    'bout B AW1 T
    read R EH1 D
    read(2) R IY1 D
    aalborg AO1 L B AO0 R G # place, danish
    broken X1 Y
    nophones
      leading  AH0  double  spaces
    # whole-line comment
    stressbad K1
    vowelbad AH
    digit3 AH3
    sil sil
    Upper AH1 P ER0

    trailing S IY1 \n
    """

    @Test("Matches the Character-based parser on edge cases")
    func matchesReference() {
        let fast = Lexicon(cmudict: Self.edgeCases)
        let reference = Lexicon.referenceEntries(cmudict: Self.edgeCases)
        #expect(fast.entries == reference.entries)
        #expect(fast.issues == reference.issues)
        for (word, prons) in reference.entries { #expect(fast.pronunciations(of: word) == prons, "\(word)") }
        #expect(fast.pronunciations(of: "READ") == reference.entries["read"])
        #expect(fast.pronunciations(of: "read(2)").isEmpty && fast.pronunciations(of: "rea").isEmpty && fast.pronunciations(of: "reads").isEmpty)
        #expect(fast.count == reference.entries.count)
    }

    @Test("Matches the Character-based parser on the full CMUdict, when present")
    func matchesReferenceOnCMUdict() throws {
        let url = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../corpora/cmudict/cmudict.dict").standardized
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        let fast = Lexicon(cmudict: text)
        let reference = Lexicon.referenceEntries(cmudict: text)
        #expect(fast.entries.count == reference.entries.count)
        #expect(fast.entries == reference.entries)
        #expect(fast.issues == reference.issues)
        var mismatches = 0
        for (word, prons) in reference.entries where fast.pronunciations(of: word) != prons { mismatches += 1 }
        #expect(mismatches == 0)
    }
}

@Suite("Screen-reader words")
struct ScreenReaderWordTests {
    static let phonemizer = Phonemizer(lexicon: Lexicon(cmudict: "ios IY1 OW0 S\nupdate AH0 P D EY1 T\n"),
                                       letterToSound: LetterToSound.train(lexicon: Lexicon()))

    func phones(_ text: String) -> [String] {
        Self.phonemizer.phonemize(text).flatMap(\.words).map { $0.phones.map { "\($0.phone)\($0.stress.map(String.init) ?? "")" }.joined(separator: " ") }
    }

    /// CMUdict's "ios" is the Greek island; on a phone it is Apple's system.
    @Test func platformNamesBeatTheDictionary() {
        #expect(phones("Update iOS") == ["AH0 P D EY1 T", "AY1 OW1 EH1 S"])
        #expect(phones("macOS") == ["M AE1 K OW1 EH1 S"])
        #expect(phones("Wi-Fi").first == "W AY1")
    }

    @Test func screenReaderListParsesCleanly() {
        let extra = Lexicon(cmudict: ScreenReaderLexicon.text)
        #expect(extra.issues.isEmpty, "\(extra.issues)")
        #expect(extra.count > 40)
    }

    /// From the app-name audit (2026-12-08): letter-to-sound read these wrong.
    @Test func appNamesComeFromTheList() {
        #expect(phones("Venmo Lyft Waze") == ["V EH1 N M OW0", "L IH1 F T", "W EY1 Z"])
    }

    @Test func techWordsComeFromTheList() {
        #expect(phones("metadata keychain touchscreen") == ["M EH1 T AH0 D EY2 T AH0", "K IY1 CH EY2 N", "T AH1 CH S K R IY2 N"])
    }

    @Test func spelledLettersHaveFixedNames() {
        #expect(phones("ef aitch") == ["EH1 F", "EY1 CH"])
    }
}
