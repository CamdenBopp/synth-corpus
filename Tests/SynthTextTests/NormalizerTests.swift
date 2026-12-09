import Testing
@testable import SynthText

@Suite("Normalizer")
struct NormalizerTests {
    let normalizer = Normalizer(knownWord: { ["nasa", "the"].contains($0) })

    func words(_ text: String) -> String {
        normalizer.normalize(text).flatMap(\.words).joined(separator: " ")
    }

    @Test("Cardinals, US style", arguments: [
        (0, "zero"), (13, "thirteen"), (40, "forty"), (99, "ninety nine"), (100, "one hundred"),
        (101, "one hundred one"), (1_234, "one thousand two hundred thirty four"),
        (2_000_000, "two million"),
    ])
    func cardinals(value: Int, expected: String) {
        #expect(NumberWords.cardinal(value).joined(separator: " ") == expected)
    }

    @Test("Years, ordinals, decades")
    func yearsAndOrdinals() {
        #expect(words("In 1963 and 1905 and 2007.") == "in nineteen sixty three and nineteen oh five and two thousand seven")
        #expect(words("the 21st and 2nd and 12th") == "the twenty first and second and twelfth")
        #expect(words("the 1960s") == "the nineteen sixties")
    }

    @Test("Money, percent, decimals, separators")
    func money() {
        #expect(words("$5.50") == "five dollars and fifty cents")
        #expect(words("$1") == "one dollar")
        #expect(words("12%") == "twelve percent")
        #expect(words("3.14") == "three point one four")
        #expect(words("1,500 men") == "one thousand five hundred men")
    }

    @Test("Abbreviations keep the phrase going; sentence periods end it")
    func abbreviations() {
        let phrases = normalizer.normalize("Mr. Oswald went to Dr. Smith. Then home?")
        #expect(phrases.map(\.words) == [["mister", "oswald", "went", "to", "doctor", "smith"], ["then", "home"]])
        #expect(phrases.map(\.ending) == [.major, .question])
        #expect(words("T. Briggs, Esq., Robarts") == "t briggs esquire robarts")
    }

    @Test("Commas are minor breaks; hyphens split words")
    func breaks() {
        let phrases = normalizer.normalize("well-known, ready")
        #expect(phrases.map(\.words) == [["well", "known"], ["ready"]])
        #expect(phrases.map(\.ending) == [.minor, .major])
    }

    @Test("Unknown all-caps tokens are spelled; known ones are read")
    func acronyms() {
        #expect(words("FBI and NASA") == "ef bee eye and nasa")
    }

    @Test("Curly apostrophes and possessives stay in the word")
    func apostrophes() {
        #expect(words("Oswald\u{2019}s rifle") == "oswald's rifle")
    }
}

@Suite("Normalizer: written forms")
struct WrittenFormTests {
    let normalizer = Normalizer(knownWord: { ["nasa", "the", "apple", "com", "mac", "us", "bob"].contains($0) })

    func words(_ text: String) -> String {
        normalizer.normalize(text).flatMap(\.words).joined(separator: " ")
    }

    @Test("Street, saint, drive, doctor, number by context", arguments: [
        ("Dr. Smith lives on Baker St.", "doctor smith lives on baker street"),
        ("St. Louis is big", "saint louis is big"),
        ("He lives at 5th St.", "he lives at fifth street"),
        ("Turn onto Elm Dr. now", "turn onto elm drive now"),
        ("Ask Dr. Jones", "ask doctor jones"),
        ("No. 5 won", "number five won"),
        ("No. I won't", "no i won't"),
    ])
    func contextAbbreviations(text: String, expected: String) {
        #expect(words(text) == expected)
    }

    @Test("A street name at a sentence end still breaks the phrase")
    func streetEndsSentence() {
        let phrases = normalizer.normalize("He lives on Baker St. Then he left.")
        #expect(phrases.map(\.words) == [["he", "lives", "on", "baker", "street"], ["then", "he", "left"]])
        #expect(phrases.map(\.ending) == [.major, .major])
    }

    @Test("Dates", arguments: [
        ("12/25/2024", "december twenty fifth twenty twenty four"),
        ("2024-07-04", "july fourth twenty twenty four"),
        ("on Dec. 3 we met", "on december third we met"),
        ("March 1, 1990", "march first nineteen ninety"),
        ("13/45/2020", "thirteen forty five twenty twenty"),   // not a date: left as numbers
    ])
    func dates(text: String, expected: String) {
        #expect(words(text) == expected)
    }

    @Test("Times", arguments: [
        ("at 3:30pm", "at three thirty pee em"),
        ("at 3:00", "at three o'clock"),
        ("at 7 a.m. sharp", "at seven ay em sharp"),
        ("by 9:05 AM", "by nine oh five ay em"),
    ])
    func times(text: String, expected: String) {
        #expect(words(text) == expected)
    }

    @Test("A time at a sentence end keeps the sentence break")
    func timeEndsSentence() {
        #expect(normalizer.normalize("Come at 5 p.m. Then eat.").map(\.words) == [["come", "at", "five", "pee", "em"], ["then", "eat"]])
    }

    @Test("Phone numbers are read digit by digit in groups", arguments: [
        ("call 555-1234", "call five five five one two three four"),
        ("(740) 555-0199", "seven four zero five five five zero one nine nine"),
        ("1-800-555-1234", "one eight zero zero five five five one two three four"),
    ])
    func phones(text: String, expected: String) {
        #expect(words(text) == expected)
    }

    @Test("Phone number groups are separated by pauses")
    func phoneGroups() {
        #expect(normalizer.normalize("555-1234").map(\.ending) == [.minor, .major])
        #expect(normalizer.normalize("(740) 555-0199").map(\.ending) == [.minor, .minor, .major])
    }

    @Test("Addresses", arguments: [
        ("see https://www.apple.com/mac.", "see double you double you double you dot apple dot com slash mac"),
        ("visit apple.com today", "visit apple dot com today"),
        ("mail bob@nasa.gov now", "mail bob at nasa dot gee oh vee now"),
    ])
    func addresses(text: String, expected: String) {
        #expect(words(text) == expected)
    }

    @Test("Units, scales, fractions, ranges, multiples, negatives", arguments: [
        ("5 km away", "five kilometers away"),
        ("1 lb of it", "one pound of it"),
        ("a 2GB file", "a two gigabytes file"),
        ("$1.5 million", "one point five million dollars"),
        ("1/2 cup", "one half cup"),
        ("pages 10-20", "pages ten to twenty"),
        ("2x faster", "two times faster"),
        ("a 4x4 truck", "a four by four truck"),
        ("it was -5 out", "it was minus five out"),
        ("72°F", "seventy two degrees fahrenheit"),
    ])
    func numberForms(text: String, expected: String) {
        #expect(words(text) == expected)
    }

    @Test("Initialisms are spelled; e.g. and i.e. are read out", arguments: [
        ("the U.S. army", "the you es army"),
        ("fruit, e.g., apples", "fruit for example apples"),
    ])
    func initialisms(text: String, expected: String) {
        #expect(words(text) == expected)
    }

    @Test("An initialism at a sentence end keeps the sentence break")
    func initialismEndsSentence() {
        #expect(normalizer.normalize("Back in the U.S. Then home.").map(\.words).count == 2)
    }
}

@Suite("Mixed-case names")
struct MixedCaseTests {
    let normalizer = Normalizer(knownWord: { ["chat", "mac", "iphone", "youtube", "open", "parser", "now", "face", "id", "ai", "touch"].contains($0) })

    func words(_ text: String) -> String {
        normalizer.normalize(text).flatMap(\.words).joined(separator: " ")
    }

    /// Camden, 2026-12-08: VoiceOver read the ChatGPT app icon as "chapped".
    @Test func chatGPTIsChatAndSpelledGPT() {
        #expect(words("ChatGPT") == "chat gee pee tee")
        #expect(words("Open ChatGPT now.") == "open chat gee pee tee now")
    }

    /// "id" and "ai" are CMUdict words; on a screen they are initialisms.
    @Test func screenAcronymsAreSpelledEvenWhenTheyAreWords() {
        #expect(words("FaceID") == "face eye dee")
        #expect(words("Touch ID and AI") == "touch eye dee and ay eye")
    }

    @Test func namesTheLexiconKnowsStayWhole() {
        #expect(words("iPhone YouTube") == "iphone youtube")
    }

    @Test func capitalRunsSplitBeforeTheNextWord() {
        #expect(Normalizer.caseParts("HTMLParser") == ["HTML", "Parser"])
        #expect(Normalizer.caseParts("macOS") == ["mac", "OS"])
        #expect(Normalizer.caseParts("Hello") == ["Hello"])
        #expect(Normalizer.caseParts("NASA") == ["NASA"])
        #expect(words("macOS") == "mac oh es")
        #expect(words("McTavish DeLuca") == "mctavish deluca")
    }
}
