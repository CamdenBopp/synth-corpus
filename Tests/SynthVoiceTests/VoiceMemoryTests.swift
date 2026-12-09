import Foundation
import Testing
@testable import SynthText
@testable import SynthVoice

/// The iPhone kills a speech extension at about 275 MB, and LJSpeech has
/// 939,307 units, so the unit record's size is the voice's memory.
@Suite("Voice memory")
struct VoiceMemoryTests {
    /// 939,307 units at this stride is 90 MB; the old record (heap arrays
    /// for each cepstrum) cost about 290 bytes a unit.
    static let maximumUnitStride = 96

    @Test func unitRecordStaysSmall() {
        #expect(MemoryLayout<DiphoneUnit>.stride <= Self.maximumUnitStride, "\(MemoryLayout<DiphoneUnit>.stride)")
    }

    @Test func cepstrumKeepsThreeDigits() {
        let values: [Float] = [-23.4567, 12.25, 0.003, 4.5, -1, 0, 7, 8, 9, 10, 11, 12, 13]
        let c = Cepstrum(values)
        for (a, b) in zip(c, values) { #expect(abs(a - b) <= max(abs(b) * 1e-3, 1e-3), "\(a) vs \(b)") }
        #expect(Cepstrum([1, 2]).count == Cepstrum.count)
        #expect(Cepstrum([1, 2])[5] == 0)
    }

    @Test func unitFieldsRoundTrip() {
        let edge = JoinFeatures(cepstrum: Cepstrum([1, 2, 3]), f0: 212.5)
        let context = UnitContext(leftStress: 1, rightStress: nil, wordBoundary: true, pauseBefore: false, pauseAfter: true)
        let u = DiphoneUnit(left: .AA, right: .sil, context: context, start: 1_900_000_000, end: 1_900_000_500, boundary: 1_900_000_200,
                            startJoin: edge, endJoin: JoinFeatures(cepstrum: Cepstrum(), f0: nil), utterance: 13_099, position: 7)
        #expect(u.context == context)
        #expect(u.start == 1_900_000_000 && u.end == 1_900_000_500 && u.boundary == 1_900_000_200)
        #expect(u.startJoin.f0 == 212.5 && u.endJoin.f0 == nil)
    }

    /// The lexicon keeps its text and a line index, not a dictionary of
    /// arrays (44 MB for CMUdict; the iPhone kills an idle extension at 60).
    @Test func lexiconKeepsTextAndIndexOnly() {
        var text = ""
        for k in 0..<2_000 { text += "word\(k) W ER1 D \(["AH0", "IY1", "T"][k % 3])\n" }
        let lexicon = Lexicon(cmudict: text)
        #expect(lexicon.residentBytes < 2 * text.utf8.count, "\(lexicon.residentBytes) for \(text.utf8.count) bytes of text")
        #expect(lexicon.pronunciations(of: "word1999").count == 1)
    }
}
