import Foundation

/// The subset of SSML the system speech extension receives: text, with
/// `<prosody rate pitch volume>`, `<break>`, and `<s>`/`<p>` sentences.
/// Anything else contributes its text and is otherwise ignored.
public struct SpeechMarkup: Sendable, Equatable {
    public struct Span: Sendable, Equatable {
        public var text: String
        /// Speaking-rate multiplier (1 = normal).
        public var rate: Double
        /// Pause in seconds requested before this span's text, from `<break>`.
        public var pauseBefore: Double
        /// Pitch multiplier (1 = the voice's own). VoiceOver lowers some
        /// words, such as an element's type, by about 15%.
        public var pitch: Double

        public init(text: String, rate: Double, pauseBefore: Double, pitch: Double = 1) {
            self.text = text; self.rate = rate; self.pauseBefore = pauseBefore; self.pitch = pitch
        }
    }

    public var spans: [Span]

    /// Plain text of the whole request.
    public var text: String { spans.map(\.text).joined() }

    /// The rate that applies to most of the text, weighted by characters.
    public var dominantRate: Double {
        var weights: [Double: Int] = [:]
        for span in spans { weights[span.rate, default: 0] += span.text.count }
        return weights.max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }?.key ?? 1
    }

    /// Parses SSML. Input that is not well-formed XML is treated as plain
    /// text (with tags stripped), so speech never silently disappears.
    public static func parse(_ ssml: String) -> SpeechMarkup {
        let trimmed = ssml.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("<") else { return SpeechMarkup(spans: [Span(text: ssml, rate: 1, pauseBefore: 0)]) }
        let delegate = Collector()
        let parser = XMLParser(data: Data(trimmed.utf8))
        parser.delegate = delegate
        if parser.parse() { return SpeechMarkup(spans: delegate.spans) }
        let stripped = trimmed.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        return SpeechMarkup(spans: [Span(text: stripped, rate: 1, pauseBefore: 0)])
    }

    /// SSML rate: a percentage ("150%"), a multiplier ("1.5"), or a keyword.
    static func rate(_ value: String, relativeTo base: Double) -> Double {
        let v = value.trimmingCharacters(in: .whitespaces).lowercased()
        let keywords: [String: Double] = ["x-slow": 0.5, "slow": 0.75, "medium": 1, "default": 1, "fast": 1.5, "x-fast": 2]
        if let k = keywords[v] { return k }
        if v.hasSuffix("%"), let p = Double(v.dropLast()) {
            // "+20%" is relative to the enclosing rate; "120%" is absolute.
            return v.hasPrefix("+") || v.hasPrefix("-") ? base * (1 + p / 100) : p / 100
        }
        if let m = Double(v) { return m }
        return base
    }

    /// SSML pitch: relative percent ("-15%") or semitones ("+2st"), an
    /// absolute percent ("85%"), or a keyword; anything else keeps `base`.
    static func pitch(_ value: String, relativeTo base: Double) -> Double {
        let v = value.trimmingCharacters(in: .whitespaces).lowercased()
        let keywords: [String: Double] = ["x-low": 0.7, "low": 0.85, "medium": 1, "default": 1, "high": 1.15, "x-high": 1.3]
        if let k = keywords[v] { return k }
        let relative = v.hasPrefix("+") || v.hasPrefix("-")
        if v.hasSuffix("%"), let p = Double(v.dropLast()) { return relative ? base * (1 + p / 100) : p / 100 }
        if v.hasSuffix("st"), relative, let st = Double(v.dropLast(2)) { return base * pow(2, st / 12) }
        return base
    }

    /// SSML break: time ("250ms", "1s") or strength.
    static func pause(time: String?, strength: String?) -> Double {
        if let t = time?.lowercased() {
            if t.hasSuffix("ms"), let v = Double(t.dropLast(2)) { return v / 1000 }
            if t.hasSuffix("s"), let v = Double(t.dropLast()) { return v }
        }
        let strengths: [String: Double] = ["none": 0, "x-weak": 0.1, "weak": 0.2, "medium": 0.35, "strong": 0.6, "x-strong": 1.0]
        return strengths[strength?.lowercased() ?? "medium"] ?? 0.35
    }

    /// Pause between `<s>` or `<p>` sentences at the normal rate, shortened
    /// as the rate rises. VoiceOver sends each part of an element (label,
    /// trait, badge count: "Reddit", "2 new items") as its own sentence and
    /// expects the brief stop its own voices make between them.
    static let sentencePause = 0.25

    static let sentenceElements: Set<String> = ["s", "p"]

    final class Collector: NSObject, XMLParserDelegate {
        var spans: [Span] = []
        var rates: [Double] = [1]
        var pitches: [Double] = [1]
        var pendingPause = 0.0
        /// A sentence began or ended since the last text: start a new span,
        /// so neighbouring sentences are never glued into one word.
        var sentenceBoundary = false

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
            switch name.lowercased() {
            case "prosody":
                let base = rates.last ?? 1
                rates.append(attributes["rate"].map { SpeechMarkup.rate($0, relativeTo: base) } ?? base)
                let basePitch = pitches.last ?? 1
                pitches.append(attributes["pitch"].map { SpeechMarkup.pitch($0, relativeTo: basePitch) } ?? basePitch)
            case "break":
                pendingPause += SpeechMarkup.pause(time: attributes["time"], strength: attributes["strength"])
            case let element where SpeechMarkup.sentenceElements.contains(element):
                sentenceBoundary = true
            default:
                break
            }
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            let element = name.lowercased()
            if element == "prosody", rates.count > 1 { rates.removeLast() }
            if element == "prosody", pitches.count > 1 { pitches.removeLast() }
            if SpeechMarkup.sentenceElements.contains(element) { sentenceBoundary = true }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            let rate = rates.last ?? 1
            let pitch = pitches.last ?? 1
            // Whitespace between sentences carries no speech; leave the
            // boundary for the next real text.
            let speaks = string.contains { !$0.isWhitespace }
            if pendingPause == 0, !(sentenceBoundary && speaks), let last = spans.last, last.rate == rate, last.pitch == pitch {
                spans[spans.count - 1].text += string
                return
            }
            var pause = pendingPause
            let spoken = spans.contains { $0.text.contains { !$0.isWhitespace } }
            if sentenceBoundary && speaks && spoken { pause += SpeechMarkup.sentencePause / max(rate, 1) }
            spans.append(Span(text: string, rate: rate, pauseBefore: pause, pitch: pitch))
            pendingPause = 0
            if speaks { sentenceBoundary = false }
        }
    }
}
