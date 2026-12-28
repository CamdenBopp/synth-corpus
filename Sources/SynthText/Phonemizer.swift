import Foundation

/// A word with its pronunciation and where the pronunciation came from.
public struct PhonemizedWord: Sendable, Equatable {
    public enum Source: Sendable, Equatable { case lexicon, possessive, morphology, letterToSound }
    public var text: String
    public var phones: [StressedPhone]
    public var source: Source
}

public struct PhonemizedPhrase: Sendable, Equatable {
    public var words: [PhonemizedWord]
    public var ending: PhraseBreak
    public init(words: [PhonemizedWord], ending: PhraseBreak) { self.words = words; self.ending = ending }
}

/// Text to phones: normalize, then look each word up in the lexicon, handle
/// possessive "'s", and fall back to letter-to-sound.
public struct Phonemizer: Sendable {
    public var lexicon: Lexicon
    public var letterToSound: LetterToSound
    /// "The" before a vowel sound becomes DH IY0 ("thee apple"), as
    /// readers say it; DH AH0 there runs into the next word's vowel.
    public var theBeforeVowel = false
    /// Before letter-to-sound, tries a known word plus an English suffix
    /// ("vended" = vend + ed) or two known words ("coldbath"). Letter-to-
    /// sound drops stress and vowels on such words.
    public var morphology = false
    /// Spell out an unknown word with no vowel letter ("mss", "pdf"), letter
    /// by letter, instead of guessing a pronunciation for it.
    public var spellVowelless = false
    /// Also tries two known words; off, only suffixes.
    public var compounds = false

    public init(lexicon: Lexicon, letterToSound: LetterToSound) {
        var lexicon = lexicon
        // Screen-reader words go ahead of CMUdict's readings.
        let extra = Lexicon(cmudict: ScreenReaderLexicon.text)
        assert(extra.issues.isEmpty, "bad screen-reader lexicon line: \(extra.issues)")
        for (word, pronunciations) in extra.entries {
            for phones in pronunciations.reversed() { lexicon.add(word, phones) }
        }
        self.lexicon = lexicon
        self.letterToSound = letterToSound
    }

    public func phonemize(_ text: String) -> [PhonemizedPhrase] {
        let lexicon = self.lexicon
        let normalizer = Normalizer(knownWord: { !lexicon.pronunciations(of: $0).isEmpty })
        let phrases = normalizer.normalize(text)
        // Homographs look across phrase breaks: "I read, slowly" still has
        // its subject before the comma.
        let all = phrases.flatMap(\.words)
        var index = 0
        let result = phrases.map { phrase in
            let words = phrase.words.compactMap { word -> PhonemizedWord? in
                defer { index += 1 }
                return pronounce(word, choosing: Homographs.choose(all, at: index))
            }
            return PhonemizedPhrase(words: words, ending: phrase.ending)
        }
        return theBeforeVowel ? Self.theBeforeVowels(result) : result
    }

    /// Post-lexical rule: "the" followed by a word starting with a vowel
    /// sound (in the same or the next phrase) is DH IY0.
    static func theBeforeVowels(_ phrases: [PhonemizedPhrase]) -> [PhonemizedPhrase] {
        var phrases = phrases
        let places = phrases.indices.flatMap { p in phrases[p].words.indices.map { (p, $0) } }
        for (k, (p, w)) in places.enumerated().dropLast() {
            let (np, nw) = places[k + 1]
            guard phrases[p].words[w].text.lowercased() == "the",
                  phrases[np].words[nw].phones.first?.phone.isVowel == true else { continue }
            phrases[p].words[w].phones = [StressedPhone(.DH), StressedPhone(.IY, stress: 0)]
        }
        return phrases
    }

    /// The word's pronunciation: the lexicon's variant written as `choosing`
    /// when it has one, else its first, else letter-to-sound.
    public func pronounce(_ word: String, choosing: String? = nil) -> PhonemizedWord? {
        let variants = lexicon.pronunciations(of: word)
        if let choosing, let chosen = variants.first(where: { $0.map(\.description).joined(separator: " ") == choosing }) {
            return PhonemizedWord(text: word, phones: chosen, source: .lexicon)
        }
        if let phones = variants.first {
            return PhonemizedWord(text: word, phones: phones, source: .lexicon)
        }
        if word.hasSuffix("'s"), let stem = lexicon.pronunciations(of: String(word.dropLast(2))).first,
           let last = stem.last?.phone {
            return PhonemizedWord(text: word, phones: stem + Self.possessive(after: last), source: .possessive)
        }
        if morphology, let phones = morphological(word, depth: Self.morphologyDepth) {
            return PhonemizedWord(text: word, phones: phones, source: .morphology)
        }
        if spellVowelless, let spelled = spelledOut(word) {
            return PhonemizedWord(text: word, phones: spelled, source: .letterToSound)
        }
        let phones = letterToSound.pronounce(word)
        return phones.isEmpty ? nil : PhonemizedWord(text: word, phones: phones, source: .letterToSound)
    }

    /// Letter names from the lexicon for a 2-to-5-letter word with no vowel letter.
    func spelledOut(_ word: String) -> [StressedPhone]? {
        let letters = word.lowercased().filter(\.isLetter)
        guard (2...5).contains(letters.count), letters.count == word.filter({ $0 != "'" }).count,
              !letters.contains(where: { "aeiouy".contains($0) }) else { return nil }
        var phones: [StressedPhone] = []
        for letter in letters {
            guard let name = lexicon.pronunciations(of: String(letter)).first else { return nil }
            phones += name
        }
        return phones
    }

    /// Suffixes, then compounds, nested at most this deep ("smashers").
    public static let morphologyDepth = 2
    /// Neither a stem nor a compound part may be shorter than this.
    static let minimumPart = 3

    enum Suffix: String, CaseIterable {
        case s, es, ed, ing, er, ness, less, ly, ment, ful
        static let longestFirst = allCases.sorted { $0.rawValue.count > $1.rawValue.count }

        /// The suffix's phones after a stem ending in `last`.
        func phones(after last: Phone) -> [StressedPhone] {
            switch self {
            case .s, .es: Phonemizer.possessive(after: last)
            case .ed:
                switch last {
                case .T, .D: [StressedPhone(.IH, stress: 0), StressedPhone(.D)]
                case .P, .K, .F, .TH, .S, .SH, .CH: [StressedPhone(.T)]
                default: [StressedPhone(.D)]
                }
            case .ing: [StressedPhone(.IH, stress: 0), StressedPhone(.NG)]
            case .er: [StressedPhone(.ER, stress: 0)]
            case .ness: [StressedPhone(.N), StressedPhone(.AH, stress: 0), StressedPhone(.S)]
            case .less: [StressedPhone(.L), StressedPhone(.AH, stress: 0), StressedPhone(.S)]
            case .ly: last == .L ? [StressedPhone(.IY, stress: 0)] : [StressedPhone(.L), StressedPhone(.IY, stress: 0)]
            case .ment: [StressedPhone(.M), StressedPhone(.AH, stress: 0), StressedPhone(.N), StressedPhone(.T)]
            case .ful: [StressedPhone(.F), StressedPhone(.AH, stress: 0), StressedPhone(.L)]
            }
        }
    }

    /// `word` as a known word, a known stem plus a suffix (trying a
    /// dropped "e" and an undoubled consonant), or a known word followed
    /// by a known (or suffixed) word, the second part's stress demoted.
    public func morphological(_ word: String, depth: Int, hiding hidden: String? = nil) -> [StressedPhone]? {
        func known(_ w: String) -> [StressedPhone]? { w == hidden ? nil : lexicon.pronunciations(of: w).first }
        if let phones = known(word) { return phones }
        guard depth > 0 else { return nil }
        for suffix in Suffix.longestFirst where word.hasSuffix(suffix.rawValue) {
            let base = String(word.dropLast(suffix.rawValue.count))
            guard base.count >= Self.minimumPart else { continue }
            if suffix == .es, !["s", "x", "z", "ch", "sh"].contains(where: { base.hasSuffix($0) }) { continue }
            if suffix == .s, base.hasSuffix("s") || base.hasSuffix("'") { continue }
            var stems = [base]
            if [.ed, .ing, .er].contains(suffix) {
                // A vowel and one consonant before the suffix: the silent-e
                // stem first ("boned" is bone; "bonned" would be bon).
                if Self.endsInVowelConsonant(base) { stems.insert(base + "e", at: 0) } else { stems.append(base + "e") }
                if let last = base.last, base.dropLast().last == last, base.count > Self.minimumPart { stems.append(String(base.dropLast())) }
            }
            for stem in stems {
                if let phones = morphological(stem, depth: depth - 1, hiding: hidden), let last = phones.last?.phone {
                    return phones + suffix.phones(after: last)
                }
            }
        }
        let letters = Array(word)
        guard compounds, letters.count >= 2 * Self.minimumPart + 1 else { return nil }
        for cut in stride(from: letters.count - Self.minimumPart, through: Self.minimumPart, by: -1) {
            let a = String(letters[..<cut]), b = String(letters[cut...])
            guard max(a.count, b.count) >= Self.minimumPart + 1, Self.hasVowelLetter(a), Self.hasVowelLetter(b),
                  let first = known(a), let second = morphological(b, depth: depth - 1, hiding: hidden) else { continue }
            return first + second.map { $0.stress == 1 ? StressedPhone($0.phone, stress: 2) : $0 }
        }
        return nil
    }

    static func endsInVowelConsonant(_ s: String) -> Bool {
        let tail = Array(s.suffix(3))
        guard tail.count == 3 else { return false }
        let vowels = "aeiou"
        return !vowels.contains(tail[2]) && !"wxy".contains(tail[2]) && vowels.contains(tail[1]) && !vowels.contains(tail[0])
    }

    /// Spelled-out acronyms ("sms") are not compound parts.
    static func hasVowelLetter(_ s: String) -> Bool { s.contains { "aeiouy".contains($0) } }

    /// English plural/possessive allomorphy: IH0 Z after sibilants, S after
    /// other voiceless sounds, Z elsewhere.
    static func possessive(after phone: Phone) -> [StressedPhone] {
        switch phone {
        case .S, .Z, .SH, .ZH, .CH, .JH: [StressedPhone(.IH, stress: 0), StressedPhone(.Z)]
        case .P, .T, .K, .F, .TH: [StressedPhone(.S)]
        default: [StressedPhone(.Z)]
        }
    }
}
