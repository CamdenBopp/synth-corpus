import Testing
@testable import SynthText
@testable import SynthVoice

@Suite("Intonation spread and accent features")
struct IntonationSpreadTests {
    typealias F = IntonationModel.Feature

    @Test func expandsAroundTheMean() {
        let out = IntonationModel.expand([0, 2, nil, 4], by: 1.5)
        #expect(out == [-1, 2, nil, 5])               // mean 2
        #expect(IntonationModel.expand([1, nil, 3], by: 1) == [1, nil, 3])
        #expect(IntonationModel.expand([nil, nil], by: 2) == [nil, nil])
    }

    @Test func spreadRatioComparesStandardDeviations() {
        #expect(ReferenceComparison.spreadRatio([0, 1, 2], [0, 2, 4]) == 0.5)
        #expect(ReferenceComparison.spreadRatio([0, 1], [0, 2]) == nil)       // too few
        #expect(ReferenceComparison.spreadRatio([0, 1, 2], [3, 3, 3]) == nil) // flat reference
    }

    @Test func countsAccentsAndKnowsGivenWords() {
        let w = IntonationModelTests.word
        // "the cat saw the big cat": accents on cat, saw, big, cat; the second cat is given.
        let phrase = PhonemizedPhrase(words: [w("the", "DH AH0"), w("cat", "K AE1 T"), w("saw", "S AO1"),
                                              w("the", "DH AH0"), w("big", "B IH1 G"), w("cat", "K AE1 T")], ending: .major)
        let rows = IntonationModel.features([phrase])
        #expect(rows.count == 6)
        #expect(rows.map { $0[F.accentsBefore.rawValue] } == [0, 0, 1, 2, 2, 3])
        #expect(rows.map { $0[F.accentsAfter.rawValue] } == [4, 3, 2, 2, 1, 0])
        #expect(rows.map { $0[F.given.rawValue] } == [0, 0, 0, 0, 0, 1])
        #expect(rows.map { $0[F.previousStress.rawValue] } == [-1, 0, 1, 1, 0, 1])
        #expect(rows.map { $0[F.nextStress.rawValue] } == [1, 1, 0, 1, 1, -1])
    }

    @Test func givenCarriesAcrossPhrasesAndIgnoresCase() {
        let w = IntonationModelTests.word
        let rows = IntonationModel.features([PhonemizedPhrase(words: [w("Cats", "K AE1 T S")], ending: .minor),
                                              PhonemizedPhrase(words: [w("cats", "K AE1 T S")], ending: .major)])
        #expect(rows.map { $0[F.given.rawValue] } == [0, 1])
    }
}
