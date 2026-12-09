import Foundation
import Testing
@testable import SynthText
@testable import SynthVoice

@Suite("Intonation model")
struct IntonationModelTests {
    typealias F = IntonationModel.Feature

    static func word(_ text: String, _ phones: String) -> PhonemizedWord {
        PhonemizedWord(text: text, phones: phones.split(separator: " ").compactMap { StressedPhone(arpabet: $0) }, source: .lexicon)
    }

    @Test func treeFindsTheSplitThatExplainsTheTarget() throws {
        // Target is 5 when feature 1 exceeds 2, else -5; feature 0 is noise.
        var rows: [[Float]] = [], targets: [Float] = []
        for i in 0..<200 { let x = Float(i % 5); rows.append([Float((i * 7) % 11), x]); targets.append(x > 2 ? 5 : -5) }
        let tree = try #require(RegressionTree.fit(rows: rows, targets: targets, minimumLeaf: 10, maximumDepth: 3))
        #expect(tree.nodes[0].feature == 1)
        #expect(tree.nodes[0].threshold == 2.5)
        #expect(tree.predict([0, 4]) == 5)
        #expect(tree.predict([9, 1]) == -5)
    }

    @Test func leavesRespectTheMinimumSize() throws {
        var rows: [[Float]] = [], targets: [Float] = []
        // Unconstrained, the best split would cut off the first three rows
        // (the outliers), on either side of the data.
        for i in 0..<30 { rows.append([Float(i)]); targets.append(i < 3 ? 100 : i > 26 ? -100 : 0) }
        let tree = try #require(RegressionTree.fit(rows: rows, targets: targets, minimumLeaf: 10, maximumDepth: 10))
        // Every leaf holds at least 10 rows (leaf values differ here, so
        // each value identifies its leaf).
        var perLeaf: [Float: Int] = [:]
        for r in rows { if let v = tree.predict(r) { perLeaf[v, default: 0] += 1 } }
        #expect(perLeaf.values.allSatisfy { $0 >= 10 }, "\(perLeaf)")
        #expect(perLeaf.count >= 2)
    }

    @Test func malformedTreesAndRowsGiveNoPrediction() {
        #expect(RegressionTree(nodes: []).predict([1]) == nil)
        let cycle = RegressionTree(nodes: [.init(feature: 0, threshold: 0, left: 0, right: 0, value: 1)])
        #expect(cycle.predict([1]) == nil)
        let short = RegressionTree(nodes: [.init(feature: 3, threshold: 0, left: 1, right: 1, value: 0),
                                           .init(feature: -1, threshold: 0, left: -1, right: -1, value: 2)])
        #expect(short.predict([1]) == nil)
        #expect(RegressionTree.fit(rows: [[1], [1, 2]], targets: [0, 0], minimumLeaf: 1, maximumDepth: 1) == nil)
    }

    @Test func featuresDescribeAQuestion() {
        // "Is the dog ready?": two accented content words; the first accent
        // is on DOG, the nuclear (last) one on READ.
        let phrase = PhonemizedPhrase(words: [Self.word("is", "IH1 Z"), Self.word("the", "DH AH0"), Self.word("dog", "D AO1 G"),
                                              Self.word("ready", "R EH1 D IY0")], ending: .question)
        let rows = IntonationModel.features([phrase])
        #expect(rows.count == 5)
        #expect(rows.allSatisfy { $0[F.phraseKind.rawValue] == Float(IntonationModel.PhraseKind.yesNoQuestion.rawValue) })
        #expect(rows.map { $0[F.functionWord.rawValue] } == [1, 1, 0, 0, 0])
        #expect(rows.map { $0[F.nuclear.rawValue] } == [-1, -1, -1, 0, 1])
        #expect(rows.map { $0[F.firstAccent.rawValue] } == [-1, -1, 0, 1, 1])
        #expect(rows.map { $0[F.syllablesToPhraseEnd.rawValue] } == [4, 3, 2, 1, 0])
        #expect(rows[4][F.syllablesToWordEnd.rawValue] == 0 && rows[3][F.syllablesToWordEnd.rawValue] == 1)
    }

    @Test func theRarestContentWordIsMarked() {
        // "the man saw the assassin": "assassin" is rarer in LJSpeech than
        // "man" or "saw"; "the" is the most frequent word of all.
        let phrase = PhonemizedPhrase(words: [Self.word("the", "DH AH0"), Self.word("man", "M AE1 N"), Self.word("saw", "S AO1"),
                                              Self.word("the", "DH AH0"), Self.word("assassin", "AH0 S AE1 S AH0 N")], ending: .major)
        let rows = IntonationModel.features([phrase])
        let info = rows.map { $0[F.informativeness.rawValue] }
        #expect(info[0] == 1)
        #expect(info[4] > info[1] && info[4] > info[2])
        #expect(rows.map { $0[F.rarestInPhrase.rawValue] } == [0, 0, 0, 0, 1, 1, 1])
    }

    @Test func whQuestionsAndCommaPhrasesAreTheirOwnKinds() {
        let wh = PhonemizedPhrase(words: [Self.word("where", "W EH1 R")], ending: .question)
        let comma = PhonemizedPhrase(words: [Self.word("well", "W EH1 L")], ending: .minor)
        let end = PhonemizedPhrase(words: [Self.word("now", "N AW1")], ending: .major)
        let rows = IntonationModel.features([wh, comma, end])
        #expect(rows.map { $0[F.phraseKind.rawValue] } == [IntonationModel.PhraseKind.whQuestion, .comma, .final].map { Float($0.rawValue) })
        #expect(rows.map { $0[F.utteranceFinal.rawValue] } == [0, 0, 1])
    }

    @Test func consonantsTakeTargetsBetweenTheirVowels() throws {
        // sil M AA N IY sil with vowel targets 100 and 400 Hz: N, halfway,
        // is 200 Hz (the geometric mean); M before the first vowel takes 100.
        var phones = [Phone.sil, .M, .AA, .N, .IY, .sil].map { TargetPhone(phone: $0) }
        for i in 1...4 { phones[i].position = PhrasePosition(fromStart: i - 1, fromEnd: 4 - i, utteranceFinal: true, stressed: false) }
        Synthesizer.assignModelTargets(&phones, [100, 400])
        #expect(phones[2].position?.modelHz == 100 && phones[4].position?.modelHz == 400)
        #expect(abs((phones[3].position?.modelHz ?? 0) - 200) < 1e-3)
        #expect(phones[1].position?.modelHz == 100)
        #expect(phones[0].position == nil)
    }

    @Test func questionEndingsKeepTheRule() {
        // sil K AE N sil as a yes/no question: all four phones are in the
        // ending zone, so the model's target is not applied.
        var phones = [Phone.sil, .K, .AE, .N, .sil].map { TargetPhone(phone: $0) }
        for i in 1...3 { phones[i].position = PhrasePosition(fromStart: i - 1, fromEnd: 3 - i, utteranceFinal: true, question: true, stressed: i == 2) }
        Synthesizer.assignModelTargets(&phones, [150])
        #expect(phones.allSatisfy { $0.position?.modelHz == nil })
    }

    @Test func modelTargetReplacesTheContour() {
        let contour = PitchContour(phones: [])
        var p = PhrasePosition(fromStart: 0, fromEnd: 0, utteranceFinal: true, stressed: true)
        #expect(contour.target(p) == nil)
        p.modelHz = 250
        #expect(contour.target(p) == 250)
    }
}
