import Foundation

/// A pronouncing dictionary: lowercase word to one or more pronunciations, in
/// the order the source lists them (CMUdict lists the most common first).
public struct Lexicon: Sendable {
    /// The dictionary text, kept as bytes; pronunciations are parsed on lookup.
    /// A Swift dictionary of arrays cost 44 MB for CMUdict, and the iPhone
    /// kills an idle speech extension above 60 MB.
    let text: [UInt8]
    /// Start of every valid entry line, sorted by lowercased word, then by
    /// position in the file, so variants keep their listed order.
    let lines: [UInt32]
    /// Pronunciations added after loading; they come first.
    var added: [String: [[StressedPhone]]] = [:]

    public struct ParseIssue: Sendable, Equatable {
        public var line: Int
        public var text: String
    }

    /// Lines that could not be parsed. Kept so a bad dictionary is visible
    /// rather than silently shrinking.
    public private(set) var issues: [ParseIssue] = []

    public init() { text = []; lines = [] }

    static let space = UInt8(ascii: " "), hash = UInt8(ascii: "#"), paren = UInt8(ascii: "("), newline = UInt8(ascii: "\n")

    /// Parses CMUdict's `cmudict.dict` format: `word(2) P H1 O N # comment`.
    public init(cmudict source: String) {
        // CMUdict is ASCII, so this works on UTF-8 bytes. Walking Characters
        // (grapheme clusters) and building a String per phone made this the
        // slowest part of voice loading.
        var bytes = Array(source.utf8)
        bytes.append(Self.newline)
        var lineNumber = 0
        var lineStart = 0
        var starts: [UInt32] = []
        var issues: [ParseIssue] = []
        for i in bytes.indices where bytes[i] == Self.newline {
            lineNumber += 1
            defer { lineStart = i + 1 }
            if i == bytes.count - 1 && lineStart == i && lineNumber > 1 { break }   // the sentinel newline
            switch Self.parse(bytes, line: lineStart) {
            case .blank: continue
            case .invalid: issues.append(ParseIssue(line: lineNumber, text: String(decoding: bytes[lineStart..<i], as: UTF8.self)))
            case .entry: starts.append(UInt32(lineStart))
            }
        }
        starts.sort { a, b in
            let order = Self.compareWords(bytes, Int(a), bytes, Int(b))
            return order != 0 ? order < 0 : a < b
        }
        text = bytes
        lines = starts
        self.issues = issues
    }

    enum Line { case blank, invalid, entry(word: Range<Int>, phones: [StressedPhone]) }

    /// One line at `start`: its word's bytes (before any `(n)`) and phones.
    static func parse(_ bytes: [UInt8], line start: Int) -> Line {
        var end = start
        while end < bytes.count && bytes[end] != newline && bytes[end] != hash { end += 1 }
        var j = start
        var head: Range<Int>?
        var phones: [StressedPhone] = []
        var valid = true
        while j < end {
            while j < end && bytes[j] == space { j += 1 }
            let f = j
            while j < end && bytes[j] != space { j += 1 }
            guard f < j else { continue }
            if head == nil { head = f..<j; continue }
            guard valid, let phone = StressedPhone(ascii: bytes[f..<j]) else { valid = false; continue }
            phones.append(phone)
        }
        guard let head else { return .blank }
        guard valid, !phones.isEmpty else { return .invalid }
        let wordEnd = bytes[head].firstIndex(of: paren) ?? head.upperBound
        return .entry(word: head.lowerBound..<wordEnd, phones: phones)
    }

    static func lower(_ b: UInt8) -> UInt8 { b >= 65 && b <= 90 ? b + 32 : b }

    /// The word at a line start: bytes up to a space, `(` or line end.
    static func wordEnd(_ bytes: [UInt8], _ start: Int) -> Int {
        var j = start
        while j < bytes.count && bytes[j] != space && bytes[j] != paren && bytes[j] != newline && bytes[j] != hash { j += 1 }
        return j
    }

    /// Compares two lowercased words; negative, zero or positive.
    static func compareWords(_ a: [UInt8], _ aStart: Int, _ b: [UInt8], _ bStart: Int) -> Int {
        let aEnd = wordEnd(a, aStart), bEnd = wordEnd(b, bStart)
        var i = aStart, j = bStart
        while i < aEnd && j < bEnd {
            let x = lower(a[i]), y = lower(b[j])
            if x != y { return Int(x) - Int(y) }
            i += 1; j += 1
        }
        return (aEnd - i) - (bEnd - j)
    }

    public init(contentsOf url: URL) throws {
        self.init(cmudict: try String(contentsOf: url, encoding: .utf8))
    }

    public func pronunciations(of word: String) -> [[StressedPhone]] {
        let key = word.lowercased()
        var result = added[key] ?? []
        // Lines store words in either case, so the query is lowercased the
        // same way; non-ASCII words never match an ASCII dictionary line.
        let query = Array(key.utf8)
        var lo = 0, hi = lines.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if compare(line: Int(lines[mid]), query) < 0 { lo = mid + 1 } else { hi = mid }
        }
        while lo < lines.count, compare(line: Int(lines[lo]), query) == 0 {
            if case .entry(_, let phones) = Self.parse(text, line: Int(lines[lo])) { result.append(phones) }
            lo += 1
        }
        return result
    }

    /// A line's lowercased word against a whole query (which may hold any byte).
    func compare(line start: Int, _ query: [UInt8]) -> Int {
        let end = Self.wordEnd(text, start)
        var i = start, j = 0
        while i < end && j < query.count {
            let x = Self.lower(text[i]), y = query[j]
            if x != y { return Int(x) - Int(y) }
            i += 1; j += 1
        }
        return (end - i) - (query.count - j)
    }

    public mutating func add(_ word: String, _ pronunciation: [StressedPhone]) {
        let key = word.lowercased()
        if added[key] == nil { added[key] = [] }
        added[key]?.insert(pronunciation, at: 0)
    }

    /// Every word and its pronunciations. Builds a dictionary: for training
    /// tools, not for the synthesizer.
    public var entries: [String: [[StressedPhone]]] {
        var entries: [String: [[StressedPhone]]] = [:]
        for start in lines {
            guard case .entry(let word, let phones) = Self.parse(text, line: Int(start)) else { continue }
            entries[String(decoding: text[word], as: UTF8.self).lowercased(), default: []].append(phones)
        }
        for (word, prons) in added { entries[word] = prons + (entries[word] ?? []) }
        return entries
    }

    /// Distinct words.
    public var count: Int {
        var n = Set(added.keys).count
        var previous: Int?
        for start in lines {
            if let p = previous, Self.compareWords(text, p, text, Int(start)) == 0 { continue }
            previous = Int(start)
            if !added.keys.contains(String(decoding: text[Int(start)..<Self.wordEnd(text, Int(start))], as: UTF8.self).lowercased()) { n += 1 }
        }
        return n
    }

    /// Heap bytes the lexicon keeps: the text and the line index.
    public var residentBytes: Int { text.capacity + lines.capacity * MemoryLayout<UInt32>.stride }

    /// The original Character-based parser, kept as the oracle the byte parser
    /// is tested against.
    static func referenceEntries(cmudict text: String) -> (entries: [String: [[StressedPhone]]], issues: [ParseIssue]) {
        var entries: [String: [[StressedPhone]]] = [:], issues: [ParseIssue] = []
        var lineNumber = 0
        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            lineNumber += 1
            var line = rawLine
            if let hash = line.firstIndex(of: "#") { line = line[..<hash] }
            let fields = line.split(separator: " ")
            guard let head = fields.first else { continue }
            var word = head
            if let paren = word.firstIndex(of: "(") { word = word[..<paren] }
            let phones = fields.dropFirst().map { StressedPhone(arpabet: $0) }
            guard !phones.isEmpty, !phones.contains(where: { $0 == nil }) else {
                issues.append(ParseIssue(line: lineNumber, text: String(rawLine)))
                continue
            }
            entries[word.lowercased(), default: []].append(phones.compactMap { $0 })
        }
        return (entries, issues)
    }

}
