import Foundation

/// Written forms that need their surrounding characters to read: web
/// addresses, phone numbers, dates, times, fractions, ranges and initialisms.
/// Each is rewritten into plain words (or simpler written forms the token
/// pass already reads, such as "december 25th, 2024") before tokenizing.
extension Normalizer {
    static let months = ["january", "february", "march", "april", "may", "june", "july", "august",
                         "september", "october", "november", "december"]
    static let monthAbbreviations: [String: Int] = [
        "jan": 1, "feb": 2, "mar": 3, "apr": 4, "jun": 6, "jul": 7, "aug": 8, "sep": 9, "sept": 9,
        "oct": 10, "nov": 11, "dec": 12,
    ]

    /// Replaces every match of an ICU pattern. `transform` gets the capture
    /// groups (nil where a group did not take part) and returns the
    /// replacement, or nil to keep the match as written. An invalid pattern
    /// is a programmer error caught by the tests; it leaves the text alone.
    static func replace(_ text: String, _ pattern: String, _ transform: ([Substring?]) -> String?) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let ns = text as NSString
        var out = ""
        var last = 0
        for m in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            var groups: [Substring?] = []
            for g in 0..<m.numberOfRanges {
                let r = m.range(at: g)
                groups.append(r.location == NSNotFound ? nil : Substring(ns.substring(with: r)))
            }
            guard let replacement = transform(groups) else { continue }
            out += ns.substring(with: NSRange(location: last, length: m.range.location - last)) + replacement
            last = m.range.location + m.range.length
        }
        return out + ns.substring(from: last)
    }

    func rewrite(_ text: String) -> String {
        var s = text
        s = rewriteAddresses(s)
        s = rewritePhoneNumbers(s)
        s = rewriteDates(s)
        s = rewriteTimes(s)
        s = rewriteNumberForms(s)
        s = rewriteInitialisms(s)
        return s
    }

    static func digitWords(_ digits: Substring) -> String {
        digits.compactMap { $0.wholeNumberValue }.map { NumberWords.ones[$0] }.joined(separator: " ")
    }

    static func ordinalSuffix(_ n: Int) -> String {
        if (11...13).contains(n % 100) { return "th" }
        switch n % 10 { case 1: return "st"; case 2: return "nd"; case 3: return "rd"; default: return "th" }
    }

    // MARK: Web and email addresses

    /// "https://www.apple.com/mac" -> "double you double you double you dot
    /// apple dot com slash mac". The scheme is dropped, as people do when
    /// reading a link aloud.
    func rewriteAddresses(_ text: String) -> String {
        let tlds = "com|org|net|edu|gov|io|dev|app|co|uk|us|ca|info|me|ai|tv"
        let pattern = #"(?:https?://\S+?|[\w.+-]+@[\w-]+(?:\.[\w-]+)+?|(?:www\.)?[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.(?:"# + tlds
            + #")\b(?:/\S*?)?)(?=[.,;:!?)\]]*(?:\s|$))"#
        return Self.replace(text, pattern) { g in g[0].map(speakAddress) }
    }

    func speakAddress(_ address: Substring) -> String {
        var rest = address
        for scheme in ["https://", "http://"] where rest.lowercased().hasPrefix(scheme) { rest = rest.dropFirst(scheme.count) }
        var words: [String] = []
        var run = ""
        func flush() {
            guard !run.isEmpty else { return }
            if run.allSatisfy(\.isNumber) { words.append(Self.digitWords(Substring(run))) }
            else if run.lowercased() == "www" { words.append("double you double you double you") }
            else if run.count <= 3 && !knownWord(run.lowercased()) { words.append(run.uppercased()) }   // spelled
            else { words.append(run.lowercased()) }
            run = ""
        }
        for c in rest {
            switch c {
            case ".": flush(); words.append("dot")
            case "/": flush(); words.append("slash")
            case "@": flush(); words.append("at")
            case "-": flush(); words.append("dash")
            case "_": flush(); words.append("underscore")
            case ":": flush(); words.append("colon")
            default: if c.isLetter || c.isNumber { run.append(c) } else { flush() }
            }
        }
        flush()
        if words.last == "slash" { words.removeLast() }
        return " " + words.joined(separator: " ") + " "
    }

    // MARK: Phone numbers

    /// "(740) 555-1234" -> "seven four zero, five five five, one two three four".
    func rewritePhoneNumbers(_ text: String) -> String {
        let full = #"(?<![\d$])(\+?1[-. ])?(?:\((\d{3})\)\s?|(\d{3})[-.])(\d{3})[-.](\d{4})(?!\d)"#
        let s = Self.replace(text, full) { g in
            guard let area = g[2] ?? g[3], let exchange = g[4], let line = g[5] else { return nil }
            let prefix = g[1] == nil ? "" : "one, "
            return " " + prefix + [area, exchange, line].map(Self.digitWords).joined(separator: ", ") + " "
        }
        return Self.replace(s, #"(?<![\d$.,-])(\d{3})-(\d{4})(?![\d-])"#) { g in
            guard let a = g[1], let b = g[2] else { return nil }
            return " " + Self.digitWords(a) + ", " + Self.digitWords(b) + " "
        }
    }

    // MARK: Dates

    static func spokenDate(_ month: Int, _ day: Int, _ year: Substring?) -> String? {
        guard (1...12).contains(month), (1...31).contains(day) else { return nil }
        let tail = year.map { ", \($0)" } ?? ""
        return " \(months[month - 1]) \(day)\(ordinalSuffix(day))\(tail) "
    }

    /// "12/25/2024", "2024-12-25", "Dec. 25" and "December 25" become
    /// "december 25th" (with ", 2024"), which the token pass reads.
    func rewriteDates(_ text: String) -> String {
        var s = Self.replace(text, #"(?<![\d/.])(\d{1,2})/(\d{1,2})/(\d{4}|\d{2})(?![\d/])"#) { g in
            Self.spokenDate(g[1].flatMap { Int($0) } ?? 0, g[2].flatMap { Int($0) } ?? 0, g[3])
        }
        s = Self.replace(s, #"(?<![\d-])(\d{4})-(\d{2})-(\d{2})(?![\d-])"#) { g in
            Self.spokenDate(g[2].flatMap { Int($0) } ?? 0, g[3].flatMap { Int($0) } ?? 0, g[1])
        }
        // A capitalized month name or abbreviation, then a bare day number.
        let named = #"\b(January|February|March|April|May|June|July|August|September|October|November|December|Jan|Feb|Mar|Apr|Jun|Jul|Aug|Sept|Sep|Oct|Nov|Dec)\.?\s+(\d{1,2})(?![\d:.]|st|nd|rd|th)\b"#
        s = Self.replace(s, named) { g in
            guard let name = g[1]?.lowercased() else { return nil }
            let month = Self.months.firstIndex(of: name).map { $0 + 1 } ?? Self.monthAbbreviations[name] ?? 0
            return Self.spokenDate(month, g[2].flatMap { Int($0) } ?? 0, nil)
        }
        return s
    }

    // MARK: Times

    static func clock(_ hour: Int, _ minute: Int, meridiem: Substring?) -> String? {
        guard (0...24).contains(hour), (0...59).contains(minute) else { return nil }
        var words = NumberWords.cardinal(hour)
        if minute == 0 { if meridiem == nil { words.append("o'clock") } }
        else if minute < 10 { words += ["oh"] + NumberWords.cardinal(minute) }
        else { words += NumberWords.cardinal(minute) }
        if let meridiem { words += meridiem.lowercased() == "a" ? ["ay", "em"] : ["pee", "em"] }
        return " " + words.joined(separator: " ") + " "
    }

    /// "3:30pm" -> "three thirty pee em"; "3:00" -> "three o'clock";
    /// "7 a.m." -> "seven ay em". The period after "m" is dropped only before
    /// a lowercase word or a comma; otherwise it ends the sentence.
    func rewriteTimes(_ text: String) -> String {
        let withMeridiem = #"(?<![\d:])(\d{1,2})(?::(\d{2}))?\s?([AaPp])\.?[Mm](?:\.(?=\s+[a-z]|[,;]))?(?![A-Za-z])"#
        let s = Self.replace(text, withMeridiem) { g in
            Self.clock(g[1].flatMap { Int($0) } ?? 99, g[2].flatMap { Int($0) } ?? 0, meridiem: g[3])
        }
        return Self.replace(s, #"(?<![\d:])(\d{1,2}):(\d{2})(?![\d:])"#) { g in
            Self.clock(g[1].flatMap { Int($0) } ?? 99, g[2].flatMap { Int($0) } ?? 99, meridiem: nil)
        }
    }

    // MARK: Fractions, ranges, multiples, negatives

    static let fractionNames: [String: String] = [
        "1/2": "one half", "1/3": "one third", "2/3": "two thirds", "1/4": "one quarter",
        "3/4": "three quarters", "1/8": "one eighth", "24/7": "twenty four seven",
    ]

    func rewriteNumberForms(_ text: String) -> String {
        var s = Self.replace(text, #"(?<![\d/.])(\d{1,3})/(\d{1,3})(?![\d/])"#) { g in
            guard let a = g[1], let b = g[2] else { return nil }
            return " " + (Self.fractionNames["\(a)/\(b)"] ?? "\(a) over \(b)") + " "
        }
        s = Self.replace(s, #"(?<![\d.,-])(\d+)\s?[–-]\s?(\d+)(?![\d-])"#) { g in
            guard let a = g[1], let b = g[2] else { return nil }
            return " \(a) to \(b) "
        }
        s = Self.replace(s, #"(\d)\s?[xX×]\s?(\d)"#) { g in
            guard let a = g[1], let b = g[2] else { return nil }
            return "\(a) by \(b)"
        }
        s = Self.replace(s, #"(?<![\w.])(\d+(?:\.\d+)?)[xX×](?![A-Za-z0-9])"#) { g in g[1].map { "\($0) times" } }
        s = Self.replace(s, #"(?<![\w.])-(\d)"#) { g in g[1].map { "minus \($0)" } }
        return s
    }

    // MARK: Initialisms

    static let latin: [String: String] = ["e.g": "for example", "i.e": "that is"]

    /// "U.S." -> "you es", "e.g." -> "for example". The last period is
    /// dropped only before a lowercase word or a comma; otherwise it ends the
    /// sentence.
    func rewriteInitialisms(_ text: String) -> String {
        Self.replace(text, #"(?<![\w.])([A-Za-z](?:\.[A-Za-z])+)(?:\.(?=\s+[a-z]|[,;:]))?(?!\w)"#) { g in
            guard let letters = g[1].map(String.init) else { return nil }
            if let phrase = Self.latin[letters.lowercased()] { return phrase }
            return letters.lowercased().split(separator: ".").compactMap { $0.first.flatMap { Self.letterNames[$0] } }
                .flatMap { $0.split(separator: "-") }.joined(separator: " ")
        }
    }
}
