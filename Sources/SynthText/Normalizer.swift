import Foundation

/// How strongly a phrase ends. Drives pause length and the phrase-final
/// target-cost feature.
public enum PhraseBreak: Int, Sendable, Codable, Comparable {
    case none, minor, major, question

    public static func < (a: PhraseBreak, b: PhraseBreak) -> Bool { a.rawValue < b.rawValue }
}

/// A phrase of spoken words (lowercase, letters and apostrophes only), and
/// how it ends.
public struct Phrase: Sendable, Equatable {
    public var words: [String]
    public var ending: PhraseBreak
}

/// Rule-based text normalization: turns written text into speakable words
/// grouped into phrases. Handles numbers, years, ordinals, money, percent,
/// common abbreviations, hyphens and all-caps acronyms.
public struct Normalizer: Sendable {
    /// Words the lexicon knows, used to decide whether an all-caps token is a
    /// word ("NASA" style acronyms not in it get spelled out).
    public var knownWord: @Sendable (String) -> Bool

    public init(knownWord: @escaping @Sendable (String) -> Bool = { _ in true }) {
        self.knownWord = knownWord
    }

    static let abbreviations: [String: [String]] = [
        "mr": ["mister"], "mrs": ["missus"], "ms": ["miz"], "dr": ["doctor"],
        "jr": ["junior"], "sr": ["senior"], "esq": ["esquire"], "vs": ["versus"], "etc": ["et", "cetera"],
        "st": ["saint"], "mt": ["mount"], "co": ["company"],
        "inc": ["incorporated"], "ltd": ["limited"], "gen": ["general"], "capt": ["captain"],
        "lt": ["lieutenant"], "col": ["colonel"], "sgt": ["sergeant"], "prof": ["professor"],
        "ave": ["avenue"], "rd": ["road"], "blvd": ["boulevard"], "ln": ["lane"], "hwy": ["highway"],
        "apt": ["apartment"], "dept": ["department"], "approx": ["approximately"], "govt": ["government"],
        "fig": ["figure"], "vol": ["volume"], "jan": ["january"], "feb": ["february"], "mar": ["march"],
        "apr": ["april"], "jun": ["june"], "jul": ["july"], "aug": ["august"], "sep": ["september"],
        "sept": ["september"], "oct": ["october"], "nov": ["november"], "dec": ["december"],
    ]

    /// Abbreviations that end a street name. When a capitalized word follows
    /// one, its period most likely also ends the sentence.
    static let streetSuffixes: Set<String> = ["street", "drive", "avenue", "road", "boulevard", "lane", "highway"]

    /// Units read after a number: singular after exactly one, else plural.
    static let units: [String: (String, String)] = [
        "km": ("kilometer", "kilometers"), "cm": ("centimeter", "centimeters"), "mm": ("millimeter", "millimeters"),
        "kg": ("kilogram", "kilograms"), "mg": ("milligram", "milligrams"), "ml": ("milliliter", "milliliters"),
        "lb": ("pound", "pounds"), "lbs": ("pound", "pounds"), "oz": ("ounce", "ounces"), "mi": ("mile", "miles"),
        "ft": ("foot", "feet"), "mph": ("mile per hour", "miles per hour"),
        "kph": ("kilometer per hour", "kilometers per hour"), "kb": ("kilobyte", "kilobytes"),
        "mb": ("megabyte", "megabytes"), "gb": ("gigabyte", "gigabytes"), "tb": ("terabyte", "terabytes"),
        "hz": ("hertz", "hertz"), "khz": ("kilohertz", "kilohertz"), "mhz": ("megahertz", "megahertz"),
        "ghz": ("gigahertz", "gigahertz"), "kw": ("kilowatt", "kilowatts"), "kwh": ("kilowatt hour", "kilowatt hours"),
        "ms": ("millisecond", "milliseconds"), "sec": ("second", "seconds"), "secs": ("second", "seconds"),
        "min": ("minute", "minutes"), "mins": ("minute", "minutes"), "hr": ("hour", "hours"), "hrs": ("hour", "hours"),
        "yr": ("year", "years"), "yrs": ("year", "years"),
    ]

    static let scaleWords: Set<String> = ["thousand", "million", "billion", "trillion"]

    static let symbols: [Character: [String]] = [
        "&": ["and"], "%": ["percent"], "+": ["plus"], "=": ["equals"], "@": ["at"],
        "#": ["number"], "°": ["degrees"],
    ]

    public func normalize(_ text: String) -> [Phrase] {
        var phrases: [Phrase] = []
        var current: [String] = []
        func close(_ ending: PhraseBreak) {
            if !current.isEmpty { phrases.append(Phrase(words: current, ending: ending)) }
            else if let last = phrases.indices.last, ending > phrases[last].ending { phrases[last].ending = ending }
            current = []
        }

        let tokens = tokenize(rewrite(text))
        var index = 0
        while index < tokens.count {
            let token = tokens[index]
            let next = index + 1 < tokens.count ? tokens[index + 1] : nil
            switch token {
            case .punctuation(let mark):
                switch mark {
                case ",", ";", ":", "(", ")", "\u{2014}", "\u{2013}": close(.minor)
                case ".", "!", "\u{2026}": close(.major)
                case "?": close(.question)
                default: break
                }
            case .symbol(let mark):
                current += Self.symbols[mark] ?? []
                if mark == "°", case .word(let scale)? = next, scale == "F" || scale == "C" {
                    current.append(scale == "F" ? "fahrenheit" : "celsius"); index += 1
                }
            case .word(let raw):
                let lower = raw.lowercased()
                let previous = index > 0 ? tokens[index - 1] : nil
                let afterPeriod = index + 2 < tokens.count ? tokens[index + 2] : nil
                if case .punctuation(".") = next, let expansion = abbreviation(lower, previous: previous, following: afterPeriod) {
                    current += expansion
                    index += 1   // the abbreviation's period does not end the phrase...
                    if let street = expansion.last, Self.streetSuffixes.contains(street), Self.isCapitalized(afterPeriod) {
                        close(.major)   // ...unless a street name ends the sentence
                    }
                } else {
                    current += expandWord(raw)
                }
            case .number(let digits, let suffix, let currency):
                if let currency, suffix.isEmpty, case .word(let scale)? = next, Self.scaleWords.contains(scale.lowercased()) {
                    // "$1.5 million" -> "one point five million dollars"
                    current += expandNumber(digits, suffix: "", currency: nil)
                    current += [scale.lowercased(), currency == "£" ? "pounds" : "dollars"]
                    index += 2
                    continue
                }
                current += expandNumber(digits, suffix: suffix, currency: currency)
                if suffix == "%" { current.append("percent") }
                if currency == nil, suffix.isEmpty, case .word(let unit)? = next, let names = Self.units[unit.lowercased()] {
                    current += (digits == "1" ? names.0 : names.1).split(separator: " ").map(String.init)
                    index += 1
                }
            }
            index += 1
        }
        close(.major)
        return phrases
    }

    static func isCapitalized(_ token: Token?) -> Bool {
        if case .word(let w)? = token { return w.first?.isUppercase == true }
        return false
    }

    /// The words for an abbreviation followed by a period, or nil when the
    /// period is not an abbreviation's. "St." is "street" after a name or an
    /// ordinal ("Baker St.", "5th St.") and "saint" before one; "Dr." is
    /// "drive" after a name unless another name follows; "No." is "number"
    /// only before a number.
    func abbreviation(_ lower: String, previous: Token?, following: Token?) -> [String]? {
        var afterName = Self.isCapitalized(previous)
        if case .number(_, let suffix, _)? = previous, ["st", "nd", "rd", "th"].contains(suffix) { afterName = true }
        switch lower {
        case "st": return afterName ? ["street"] : ["saint"]
        case "dr": return afterName && !Self.isCapitalized(following) ? ["drive"] : ["doctor"]
        case "no":
            if case .number? = following { return ["number"] }
            return nil
        default: return Self.abbreviations[lower]
        }
    }

    // MARK: Tokens

    enum Token: Equatable {
        case word(String)
        /// Digits with optional decimal part, a trailing suffix such as "st"
        /// or "%", and a leading currency sign.
        case number(String, suffix: String, currency: Character?)
        case punctuation(Character)
        case symbol(Character)
    }

    func tokenize(_ text: String) -> [Token] {
        var tokens: [Token] = []
        let characters = Array(text.replacingOccurrences(of: "\u{2019}", with: "'"))
        var i = 0
        while i < characters.count {
            let c = characters[i]
            if c.isLetter {
                var j = i
                while j < characters.count && (characters[j].isLetter || (characters[j] == "'" && j + 1 < characters.count && characters[j + 1].isLetter)) { j += 1 }
                tokens.append(.word(String(characters[i..<j])))
                i = j
            } else if c.isNumber || ((c == "$" || c == "£") && i + 1 < characters.count && characters[i + 1].isNumber) {
                var currency: Character?
                if !c.isNumber { currency = c; i += 1 }
                var j = i
                while j < characters.count && (characters[j].isNumber || ((characters[j] == "," || characters[j] == ".") && j + 1 < characters.count && characters[j + 1].isNumber)) { j += 1 }
                let digits = String(characters[i..<j])
                var k = j
                while k < characters.count && characters[k].isLetter { k += 1 }
                var suffix = String(characters[j..<k]).lowercased()
                if suffix.isEmpty && j < characters.count && characters[j] == "%" { suffix = "%"; k = j + 1 }
                if !["st", "nd", "rd", "th", "s", "%", ""].contains(suffix) {
                    // "4x4" or "3D": number then an ordinary word.
                    tokens.append(.number(digits, suffix: "", currency: currency))
                    i = j
                    continue
                }
                tokens.append(.number(digits, suffix: suffix, currency: currency))
                i = k
            } else if c == "-" || c == "/" {
                i += 1   // hyphens and slashes separate words
            } else if Self.symbols[c] != nil {
                tokens.append(.symbol(c)); i += 1
            } else if c.isPunctuation {
                tokens.append(.punctuation(c)); i += 1
            } else {
                i += 1
            }
        }
        return tokens
    }

    // MARK: Words

    static let letterNames: [Character: String] = [
        "a": "ay", "b": "bee", "c": "see", "d": "dee", "e": "ee", "f": "ef", "g": "gee",
        "h": "aitch", "i": "eye", "j": "jay", "k": "kay", "l": "el", "m": "em", "n": "en",
        "o": "oh", "p": "pee", "q": "cue", "r": "ar", "s": "es", "t": "tee", "u": "you",
        "v": "vee", "w": "double-you", "x": "ex", "y": "why", "z": "zee",
    ]

    /// Capital acronyms that are also dictionary words but are spelled on
    /// screens: "Face ID" is not Freud's id, "AI" not the sloth.
    static let spelledAcronyms: Set<String> = ["ID", "AI", "TV", "PC", "OS", "UI", "UX", "VPN", "IP", "OK"]

    /// Capitalized surname prefixes ("McTavish", "DeLuca"): one name, not two.
    static let surnamePrefixes: Set<String> = ["Mc", "Mac", "De", "Di", "Da", "Du", "La", "Le", "Van", "Von"]

    /// Splits a word where its case changes: before an uppercase letter that
    /// follows a lowercase one ("Chat|GPT"), and before the last capital of a
    /// capital run that starts a lowercase stretch ("HTML|Parser").
    static func caseParts(_ word: String) -> [String] {
        let letters = Array(word)
        var parts: [String] = [], current = ""
        for (i, c) in letters.enumerated() {
            if i > 0, c.isUppercase {
                let previous = letters[i - 1]
                let nextLower = i + 1 < letters.count && letters[i + 1].isLowercase
                if previous.isLowercase || (previous.isUppercase && nextLower) {
                    if !current.isEmpty { parts.append(current) }
                    current = ""
                }
            }
            current.append(c)
        }
        if !current.isEmpty { parts.append(current) }
        return parts
    }

    func expandWord(_ raw: String) -> [String] {
        let lower = raw.lowercased()
        let isAllCaps = raw.count >= 2 && raw.allSatisfy { $0.isUppercase }
        if isAllCaps && raw.count <= 5 && (!knownWord(lower) || Self.spelledAcronyms.contains(raw)) {
            return lower.flatMap { (Self.letterNames[$0] ?? String($0)).split(separator: "-").map(String.init) }
        }
        // A mixed-case name the lexicon lacks is read in parts: "ChatGPT" is
        // "Chat" and "GPT" (spelled), "macOS" is "mac" and "OS". Read whole,
        // letter-to-sound turned "ChatGPT" into "chapped". Names the lexicon
        // has ("iPhone", "YouTube") stay whole.
        let parts = Self.caseParts(raw)
        if parts.count > 1 && !knownWord(lower) && !Self.surnamePrefixes.contains(parts[0]) {
            return parts.flatMap { expandWord($0) }
        }
        let cleaned = String(lower.filter { $0.isLetter || $0 == "'" }.folding(options: .diacriticInsensitive, locale: nil))
        return cleaned.isEmpty ? [] : [cleaned]
    }

    // MARK: Numbers

    func expandNumber(_ raw: String, suffix: String, currency: Character?) -> [String] {
        let digits = raw.replacingOccurrences(of: ",", with: "")
        let parts = digits.split(separator: ".", maxSplits: 1).map(String.init)
        let whole = parts.first ?? ""
        let fraction = parts.count > 1 ? parts[1] : nil

        if let currency {
            let unit = currency == "£" ? ("pound", "pounds", "pence", "pence") : ("dollar", "dollars", "cent", "cents")
            let amount = Int(whole) ?? 0
            var words = NumberWords.cardinal(amount) + [amount == 1 ? unit.0 : unit.1]
            if let fraction, let cents = Int(fraction.padding(toLength: 2, withPad: "0", startingAt: 0).prefix(2)), cents > 0 {
                words += ["and"] + NumberWords.cardinal(cents) + [cents == 1 ? unit.2 : unit.3]
            }
            return words
        }
        if ["st", "nd", "rd", "th"].contains(suffix), let value = Int(whole) {
            return NumberWords.ordinal(value)
        }
        if let fraction {
            return NumberWords.cardinal(Int(whole) ?? 0) + ["point"] + fraction.compactMap { $0.wholeNumberValue }.flatMap { NumberWords.cardinal($0) }
        }
        guard let value = Int(whole) else {
            return whole.compactMap { $0.wholeNumberValue }.flatMap { NumberWords.cardinal($0) }
        }
        let looksLikeYear = whole.count == 4 && !raw.contains(",") && (1100...2099).contains(value)
        var words = looksLikeYear ? NumberWords.year(value) : NumberWords.cardinal(value)
        if suffix == "s" {
            // "1960s" -> "nineteen sixties"
            if let last = words.popLast() { words.append(NumberWords.plural(last)) }
        }
        return words
    }
}

/// English number names, US style (no "and" inside whole numbers).
public enum NumberWords {
    static let ones = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine",
                       "ten", "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen",
                       "seventeen", "eighteen", "nineteen"]
    static let tens = ["", "", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"]
    static let scales: [(Int, String)] = [(1_000_000_000_000, "trillion"), (1_000_000_000, "billion"),
                                          (1_000_000, "million"), (1_000, "thousand")]

    public static func cardinal(_ n: Int) -> [String] {
        if n < 0 { return ["minus"] + cardinal(-n) }
        if n < 20 { return [ones[n]] }
        if n < 100 { return [tens[n / 10]] + (n % 10 == 0 ? [] : [ones[n % 10]]) }
        if n < 1000 { return [ones[n / 100], "hundred"] + (n % 100 == 0 ? [] : cardinal(n % 100)) }
        for (size, name) in scales where n >= size {
            return cardinal(n / size) + [name] + (n % size == 0 ? [] : cardinal(n % size))
        }
        return []
    }

    public static func year(_ n: Int) -> [String] {
        if (2000...2009).contains(n) { return cardinal(n) }
        let high = n / 100, low = n % 100
        if low == 0 { return cardinal(high) + ["hundred"] }
        if low < 10 { return cardinal(high) + ["oh"] + cardinal(low) }
        return cardinal(high) + cardinal(low)
    }

    static let ordinalIrregular = ["one": "first", "two": "second", "three": "third", "five": "fifth",
                                   "eight": "eighth", "nine": "ninth", "twelve": "twelfth"]

    public static func ordinal(_ n: Int) -> [String] {
        var words = cardinal(n)
        guard let last = words.popLast() else { return [] }
        if let irregular = ordinalIrregular[last] { words.append(irregular) }
        else if last.hasSuffix("y") { words.append(String(last.dropLast()) + "ieth") }
        else { words.append(last + "th") }
        return words
    }

    static func plural(_ word: String) -> String {
        if word.hasSuffix("y") { return String(word.dropLast()) + "ies" }
        if word.hasSuffix("x") || word.hasSuffix("s") { return word + "es" }
        return word + "s"
    }
}
