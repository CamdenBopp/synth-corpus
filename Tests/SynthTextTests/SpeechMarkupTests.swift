import Testing
@testable import SynthText

@Suite("SSML")
struct SpeechMarkupTests {
    @Test("Plain text passes through")
    func plain() {
        #expect(SpeechMarkup.parse("Hello there.").text == "Hello there.")
    }

    @Test("Prosody rate as percentage, nested relative, and keyword")
    func rates() {
        let m = SpeechMarkup.parse(#"<speak><prosody rate="200%">fast <prosody rate="+50%">faster</prosody></prosody> <prosody rate="slow">slow</prosody></speak>"#)
        #expect(m.spans.map(\.rate) == [2, 3, 1, 0.75])
        #expect(m.text == "fast faster slow")
    }

    @Test("The dominant rate is the one covering the most text")
    func dominant() {
        let m = SpeechMarkup.parse(#"<speak><prosody rate="250%">a long stretch of text</prosody> hi</speak>"#)
        #expect(m.dominantRate == 2.5)
    }

    @Test("Breaks become pauses on the following span")
    func breaks() {
        let m = SpeechMarkup.parse(#"<speak>one<break time="500ms"/>two<break strength="strong"/>three</speak>"#)
        #expect(m.spans.map(\.pauseBefore) == [0, 0.5, 0.6])
    }

    @Test("Malformed markup still yields the words")
    func malformed() {
        #expect(SpeechMarkup.parse("<speak>broken <b>text</speak>").text.contains("text"))
    }

    /// Verbatim from VoiceOver on iOS (device log, 2026-12-08): a home
    /// screen icon with a badge. Gluing the sentences read "Reddit2 new
    /// items" as one made-up word and dropped the pause before the count.
    @Test("VoiceOver's sentences stay separate words with a pause between")
    func voiceOverSentences() {
        let badge = #"<speak><prosody pitch="+0.0%" rate="160.00002%" volume="+0.0dB"><s><lang xml:lang="en-US">Reddit</lang></s><s><lang xml:lang="en-US">2 new items</lang></s><s><break time="800.0ms"/></s></prosody></speak>"#
        let m = SpeechMarkup.parse(badge)
        let spoken = m.spans.filter { $0.text.contains { $0.isLetter || $0.isNumber } }
        #expect(spoken.map(\.text) == ["Reddit", "2 new items"])
        #expect(spoken[0].pauseBefore == 0)
        #expect(abs(spoken[1].pauseBefore - SpeechMarkup.sentencePause / 1.6) < 1e-3, "\(spoken[1].pauseBefore)")

        let widget = #"<speak><prosody pitch="+0.0%" rate="160.00002%" volume="+0.0dB"><s><lang xml:lang="en-US">Suggestions</lang></s><s><lang xml:lang="en-US"><prosody pitch="-14.999996%">Widget</prosody></lang></s><s><lang xml:lang="en-US">Claude</lang></s><s><break time="800.0ms"/></s></prosody></speak>"#
        let words = SpeechMarkup.parse(widget).spans.map(\.text).filter { $0.contains { $0.isLetter } }
        #expect(words == ["Suggestions", "Widget", "Claude"])
        let pitches = SpeechMarkup.parse(widget).spans.filter { $0.text.contains { $0.isLetter } }.map(\.pitch)
        #expect(pitches[0] == 1 && pitches[2] == 1)
        #expect(abs(pitches[1] - 0.85) < 1e-3, "\(pitches[1])")
    }

    @Test("Text inside one sentence still joins")
    func oneSentence() {
        let m = SpeechMarkup.parse("<speak><s>Hello <prosody rate=\"100%\">there</prosody> friend</s></speak>")
        #expect(m.text == "Hello there friend")
        #expect(m.spans.allSatisfy { $0.pauseBefore == 0 })
    }

    @Test("Pitch forms: relative, semitones, absolute, keywords, nesting")
    func pitchForms() {
        #expect(abs(SpeechMarkup.pitch("-15%", relativeTo: 1) - 0.85) < 1e-9)
        #expect(abs(SpeechMarkup.pitch("+12st", relativeTo: 1) - 2) < 1e-9)
        #expect(SpeechMarkup.pitch("80%", relativeTo: 1.5) == 0.8)
        #expect(SpeechMarkup.pitch("low", relativeTo: 1) == 0.85)
        #expect(SpeechMarkup.pitch("nonsense", relativeTo: 1.1) == 1.1)
        let m = SpeechMarkup.parse(#"<speak><prosody pitch="+10%">a <prosody pitch="-50%">b</prosody> c</prosody> d</speak>"#)
        #expect(m.spans.map(\.pitch).map { ($0 * 1000).rounded() / 1000 } == [1.1, 0.55, 1.1, 1])
    }
}
