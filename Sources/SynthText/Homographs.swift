import Foundation

/// Words spelled alike but said differently ("read" now or before, "record"
/// the noun or the verb), resolved from the neighbouring words. There is no
/// part-of-speech tagger: each word has two CMUdict variants and a rule that
/// picks one from the word before, the word after, or the sentence.
///
/// The variants are CMUdict's own, written out here; when the lexicon in use
/// lacks one, the phonemizer keeps its first pronunciation.
public enum Homographs {
    enum Rule: Sendable {
        /// The second variant is the verb, said after a subject, modal or
        /// "to"; the first after an article or possessive. With neither cue,
        /// `verbByDefault` decides.
        case nounVerb(verbByDefault: Bool)
        /// "read": the past form after have/was/he/she, or with a past-time
        /// word anywhere in the sentence.
        case past
        /// The second variant when the next word is in `next` or the previous
        /// one is in `previous`.
        case collocation(next: Set<String>, previous: Set<String>)
    }

    struct Entry: Sendable {
        var first: String
        var second: String
        var rule: Rule
    }

    /// Cues that the next word is a verb.
    static let verbCues: Set<String> = [
        "to", "i", "you", "we", "they", "will", "would", "can", "could", "shall", "should", "may",
        "might", "must", "don't", "doesn't", "didn't", "won't", "can't", "cannot", "not", "never",
        "please", "let's", "also", "i'll", "you'll", "we'll", "they'll", "who",
    ]
    /// Cues that the next word is a noun or adjective.
    static let nounCues: Set<String> = [
        "a", "an", "the", "this", "these", "those", "my", "your", "his", "her", "its", "our", "their",
        "no", "any", "each", "every", "some", "of", "for", "in", "on", "with", "by", "from", "new",
        "first", "last", "world", "public", "very", "more", "most",
    ]
    static let pastCues: Set<String> = [
        "have", "has", "had", "was", "were", "been", "be", "being", "already", "i've", "you've",
        "we've", "they've", "having", "he", "she", "it", "who", "never", "just",
    ]
    /// Words after which "read" is the bare present form.
    static let presentCues: Set<String> = [
        "to", "will", "would", "can", "could", "shall", "should", "may", "might", "must", "don't",
        "doesn't", "didn't", "won't", "can't", "cannot", "please", "let's", "i'll", "you'll", "we'll",
        "they'll", "do", "does", "did",
    ]
    static let pastTime: Set<String> = ["yesterday", "ago", "earlier", "last", "once", "before", "previously"]

    static let table: [String: Entry] = {
        var t: [String: Entry] = [
            "read": Entry(first: "R IY1 D", second: "R EH1 D", rule: .past),
            "lead": Entry(first: "L IY1 D", second: "L EH1 D", rule: .collocation(
                next: ["pipe", "pipes", "paint", "poisoning", "pencil", "pencils", "levels", "level", "exposure",
                       "bullet", "bullets", "shot", "weight", "weights", "acid", "oxide", "content"],
                previous: ["of", "unleaded", "with"])),
            "live": Entry(first: "L IH1 V", second: "L AY1 V", rule: .collocation(
                next: ["music", "broadcast", "broadcasts", "show", "shows", "audio", "video", "stream", "streaming",
                       "event", "events", "performance", "coverage", "wire", "wires", "ammunition", "round",
                       "rounds", "bait", "oak", "television", "recording", "album", "concert", "action", "feed"],
                previous: ["go", "goes", "went", "going", "gone", "now", "is", "are", "was", "were", "be", "been"])),
            "wind": Entry(first: "W IH1 N D", second: "W AY1 N D", rule: .collocation(
                next: ["up", "down", "around", "through", "back"],
                previous: ["to", "will", "would", "can", "could", "should", "must", "might", "i", "you", "we", "they"])),
            "wound": Entry(first: "W UW1 N D", second: "W AW1 N D", rule: .collocation(
                next: ["up", "down", "around", "round", "through", "back", "tightly", "its", "his", "her", "their"],
                previous: [])),
            "close": Entry(first: "K L OW1 Z", second: "K L OW1 S", rule: .collocation(
                next: ["to", "by", "call", "calls", "friend", "friends", "relative", "relatives", "range", "up",
                       "attention", "contact", "enough", "together", "behind", "second"],
                previous: ["very", "so", "too", "quite", "pretty", "get", "got", "getting", "stay", "stayed", "come",
                           "came", "a", "is", "are", "was", "were", "be", "been", "fairly", "really", "as"])),
            "bass": Entry(first: "B EY1 S", second: "B AE1 S", rule: .collocation(
                next: ["fishing", "boat", "boats"],
                previous: ["sea", "striped", "largemouth", "smallmouth", "caught", "catch", "fish"])),
        ]
        // Noun first, verb second; true where the verb is the commoner reading.
        let nounVerb: [(String, String, String, Bool)] = [
            ("record", "R EH1 K ER0 D", "R IH0 K AO1 R D", false),
            ("present", "P R EH1 Z AH0 N T", "P R IY0 Z EH1 N T", false),
            ("object", "AA1 B JH EH0 K T", "AH0 B JH EH1 K T", false),
            ("project", "P R AA1 JH EH0 K T", "P R AH0 JH EH1 K T", false),
            ("produce", "P R OW1 D UW0 S", "P R AH0 D UW1 S", true),
            ("permit", "P ER1 M IH2 T", "P ER0 M IH1 T", false),
            ("contest", "K AA1 N T EH0 S T", "K AH0 N T EH1 S T", false),
            ("conduct", "K AA1 N D AH0 K T", "K AA0 N D AH1 K T", false),
            ("conflict", "K AA1 N F L IH0 K T", "K AH0 N F L IH1 K T", false),
            ("contract", "K AA1 N T R AE2 K T", "K AH0 N T R AE1 K T", false),
            ("convict", "K AA1 N V IH0 K T", "K AH0 N V IH1 K T", false),
            ("desert", "D EH1 Z ER0 T", "D IH0 Z ER1 T", false),
            ("increase", "IH1 N K R IY2 S", "IH2 N K R IY1 S", true),
            ("decrease", "D IY1 K R IY2 S", "D IH0 K R IY1 S", true),
            ("insult", "IH1 N S AH2 L T", "IH2 N S AH1 L T", false),
            ("progress", "P R AA1 G R EH2 S", "P R AH0 G R EH1 S", false),
            ("protest", "P R OW1 T EH2 S T", "P R AH0 T EH1 S T", false),
            ("rebel", "R EH1 B AH0 L", "R IH0 B EH1 L", false),
            ("refuse", "R EH1 F Y UW2 Z", "R IH0 F Y UW1 Z", true),
            ("subject", "S AH1 B JH IH0 K T", "S AH0 B JH EH1 K T", false),
            ("suspect", "S AH1 S P EH2 K T", "S AH0 S P EH1 K T", false),
            ("survey", "S ER1 V EY2", "S ER0 V EY1", false),
            ("transfer", "T R AE1 N S F ER0", "T R AE0 N S F ER1", false),
            ("upset", "AH1 P S EH2 T", "AH0 P S EH1 T", true),
            ("address", "AE1 D R EH2 S", "AH0 D R EH1 S", false),
            ("use", "Y UW1 S", "Y UW1 Z", true),
            ("excuse", "IH0 K S K Y UW1 S", "IH0 K S K Y UW1 Z", false),
            ("estimate", "EH1 S T AH0 M AH0 T", "EH1 S T AH0 M EY2 T", false),
            ("separate", "S EH1 P ER0 IH0 T", "S EH1 P ER0 EY2 T", false),
            ("graduate", "G R AE1 JH AH0 W AH0 T", "G R AE1 JH AH0 W EY2 T", false),
            ("moderate", "M AA1 D ER0 AH0 T", "M AA1 D ER0 EY2 T", false),
            ("alternate", "AO1 L T ER0 N AH0 T", "AO1 L T ER0 N EY2 T", false),
            ("associate", "AH0 S OW1 S IY0 AH0 T", "AH0 S OW1 S IY0 EY2 T", false),
        ]
        for (word, noun, verb, verbByDefault) in nounVerb {
            t[word] = Entry(first: noun, second: verb, rule: .nounVerb(verbByDefault: verbByDefault))
        }
        return t
    }()

    /// The pronunciation to use for `words[index]`, written as CMUdict
    /// phones, or nil when the word is not a homograph.
    public static func choose(_ words: [String], at index: Int) -> String? {
        guard let entry = table[words[index]] else { return nil }
        let previous = index > 0 ? words[index - 1] : nil
        let next = index + 1 < words.count ? words[index + 1] : nil
        let second: Bool
        switch entry.rule {
        case .nounVerb(let verbByDefault):
            if let previous, nounCues.contains(previous) { second = false }
            else if let previous, verbCues.contains(previous) { second = true }
            else { second = verbByDefault }
        case .past:
            if let previous, presentCues.contains(previous) { second = false }
            else { second = previous.map(pastCues.contains) == true || words.contains(where: pastTime.contains) }
        case .collocation(let nextWords, let previousWords):
            second = next.map(nextWords.contains) == true || previous.map(previousWords.contains) == true
        }
        return second ? entry.second : entry.first
    }
}
