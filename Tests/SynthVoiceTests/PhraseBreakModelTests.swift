import Foundation
import Testing
@testable import SynthText
@testable import SynthVoice

@Suite("Phrase breaks")
struct PhraseBreakModelTests {
    typealias F = PhraseBreakModel.Feature

    static func phrase(_ text: String, ending: PhraseBreak = .major) -> PhonemizedPhrase {
        PhonemizedPhrase(words: text.split(separator: " ").map { IntonationModelTests.word(String($0), "AH0") }, ending: ending)
    }

    /// Breaks before a coordinator, nowhere else.
    static let beforeAnd = PhraseBreakModel(
        tree: RegressionTree(nodes: [
            .init(feature: F.nextClass.rawValue, threshold: 0.5, left: 1, right: 2, value: 0),
            .init(feature: -1, threshold: 0, left: -1, right: -1, value: 0),
            .init(feature: F.nextClass.rawValue, threshold: 1.5, left: 3, right: 1, value: 0),
            .init(feature: -1, threshold: 0, left: -1, right: -1, value: 1),
        ]),
        threshold: 0.5, pauseSeconds: 0.3)

    @Test func featuresDescribeEachJuncture() {
        let rows = PhraseBreakModel.features(Self.phrase("the man ate bread and the dog ran"), utteranceFinal: true)
        #expect(rows.count == 7)
        let atAnd = rows[3]
        #expect(atAnd[F.nextClass.rawValue] == 1 && atAnd[F.currentClass.rawValue] == 0)
        #expect(atAnd[F.wordsFromPhraseStart.rawValue] == 4 && atAnd[F.wordsToPhraseEnd.rawValue] == 4)
        #expect(atAnd[F.syllablesFromPhraseStart.rawValue] == 4 && atAnd[F.syllablesToPhraseEnd.rawValue] == 4)
        #expect(rows[0][F.currentClass.rawValue] == 5 && atAnd[F.utteranceFinalPhrase.rawValue] == 1)
    }

    @Test func splitsAtPredictedBreak() {
        let out = Self.beforeAnd.apply([Self.phrase("the man ate bread and the dog ran", ending: .question)])
        #expect(out.map { $0.words.map(\.text).joined(separator: " ") } == ["the man ate bread", "and the dog ran"])
        #expect(out.map(\.ending) == [.minor, .question])
    }

    @Test func leavesNoShortPiece() {
        let out = Self.beforeAnd.apply([Self.phrase("bread and the dog ran")])
        #expect(out.count == 1 && out[0].words.count == 5)
        let tail = Self.beforeAnd.apply([Self.phrase("the man ate bread and jam")])
        #expect(tail.count == 1)
    }

    @Test func eachPhraseIsSplitOnItsOwn() {
        let out = Self.beforeAnd.apply([Self.phrase("we ate bread and the dog ran", ending: .minor),
                                        Self.phrase("they ate cake", ending: .major)])
        #expect(out.map(\.words.count) == [3, 4, 3])
        #expect(out.map(\.ending) == [.minor, .minor, .major])
    }

    @Test func knowsWhichPhraseEndsTheUtterance() {
        // Breaks anywhere, but only in the utterance's last phrase.
        let lastOnly = PhraseBreakModel(
            tree: RegressionTree(nodes: [
                .init(feature: F.utteranceFinalPhrase.rawValue, threshold: 0.5, left: 1, right: 2, value: 0),
                .init(feature: -1, threshold: 0, left: -1, right: -1, value: 0),
                .init(feature: -1, threshold: 0, left: -1, right: -1, value: 1),
            ]),
            threshold: 0.5, pauseSeconds: 0.3)
        let out = lastOnly.apply([Self.phrase("one two three four five six", ending: .minor),
                                  Self.phrase("one two three four five six")])
        #expect(out.map(\.words.count) == [6, 3, 3])
    }
}
