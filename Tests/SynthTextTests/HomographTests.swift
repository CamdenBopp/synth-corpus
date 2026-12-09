import Foundation
import Testing
@testable import SynthText

@Suite("Homographs")
struct HomographTests {
    func choice(_ sentence: String, _ word: String) -> String? {
        let words = sentence.split(separator: " ").map(String.init)
        guard let index = words.firstIndex(of: word) else { return nil }
        return Homographs.choose(words, at: index)
    }

    @Test("read: present after to and modals, past after have, he, or with a past-time word", arguments: [
        ("i read books", "R IY1 D"),
        ("i want to read it", "R IY1 D"),
        ("i read the book yesterday", "R EH1 D"),
        ("he read the paper", "R EH1 D"),
        ("she has read it", "R EH1 D"),
        ("did you read it", "R IY1 D"),
    ])
    func read(sentence: String, expected: String) {
        #expect(choice(sentence, "read") == expected)
    }

    @Test("Noun after an article, verb after a subject or to", arguments: [
        ("we keep a record of calls", "record", "R EH1 K ER0 D"),
        ("they record every call", "record", "R IH0 K AO1 R D"),
        ("the present was wrapped", "present", "P R EH1 Z AH0 N T"),
        ("i will present the results", "present", "P R IY0 Z EH1 N T"),
        ("the use of force", "use", "Y UW1 S"),
        ("you use it daily", "use", "Y UW1 Z"),
        ("an increase in rates", "increase", "IH1 N K R IY2 S"),
        ("prices increase daily", "increase", "IH2 N K R IY1 S"),
        ("two separate rooms", "separate", "S EH1 P ER0 IH0 T"),
        ("we separate them", "separate", "S EH1 P ER0 EY2 T"),
    ])
    func nounVerb(sentence: String, word: String, expected: String) {
        #expect(choice(sentence, word) == expected)
    }

    @Test("Collocations", arguments: [
        ("lead the team", "lead", "L IY1 D"),
        ("old lead pipes", "lead", "L EH1 D"),
        ("where i live now", "live", "L IH1 V"),
        ("live music tonight", "live", "L AY1 V"),
        ("the wind blew", "wind", "W IH1 N D"),
        ("wind up the clock", "wind", "W AY1 N D"),
        ("close the door", "close", "K L OW1 Z"),
        ("a close call", "close", "K L OW1 S"),
        ("we are close to home", "close", "K L OW1 S"),
    ])
    func collocations(sentence: String, word: String, expected: String) {
        #expect(choice(sentence, word) == expected)
    }

    @Test("Other words are not homographs")
    func others() {
        #expect(choice("the dog ran", "dog") == nil)
    }

    @Test("The phonemizer says the chosen variant, and keeps its first when the lexicon lacks it")
    func phonemizer() {
        let lexicon = Lexicon(cmudict: """
        read R EH1 D
        read(2) R IY1 D
        i AY1
        to T UW1
        want W AA1 N T
        record R AH0 K AO1 R D
        a AH0
        """)
        let lts = LetterToSound.train(lexicon: lexicon)
        let phonemizer = Phonemizer(lexicon: lexicon, letterToSound: lts)
        func said(_ text: String, _ word: String) -> String? {
            phonemizer.phonemize(text).flatMap(\.words).first { $0.text == word }?.phones.map(\.description).joined(separator: " ")
        }
        #expect(said("I want to read, a", "read") == "R IY1 D")
        #expect(said("I read.", "read") == "R IY1 D")
        // Only the verb variant is in this lexicon: keep it rather than fail.
        #expect(said("A record.", "record") == "R AH0 K AO1 R D")
    }

    @Test("Every variant in the table is in CMUdict, when present")
    func variantsExist() throws {
        let url = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../corpora/cmudict/cmudict.dict").standardized
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        let lexicon = Lexicon(cmudict: text)
        for (word, entry) in Homographs.table {
            let variants = lexicon.pronunciations(of: word).map { $0.map(\.description).joined(separator: " ") }
            #expect(variants.contains(entry.first), "\(word): \(entry.first)")
            #expect(variants.contains(entry.second), "\(word): \(entry.second)")
        }
    }
}
