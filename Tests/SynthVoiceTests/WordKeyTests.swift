import Foundation
import Testing
@testable import SynthText
@testable import SynthVoice

@Suite("Word keys")
struct WordKeyTests {
    @Test func keysIgnoreCaseAndAreNeverZero() {
        #expect(WordKeyFile.key("The") == WordKeyFile.key("the"))
        #expect(WordKeyFile.key("the") != WordKeyFile.key("a"))
        #expect(WordKeyFile.key("") != 0)
    }

    @Test func fileRoundTripsAndChecksTheUnitCount() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "wordkeys-\(UUID().uuidString).bin")
        defer { try? FileManager.default.removeItem(at: url) }
        try WordKeyFile.write([1, 2, 3, 4], unitCount: 2, to: url)
        #expect(try WordKeyFile.read(url, unitCount: 2) == [1, 2, 3, 4])
        #expect(throws: WordKeyFile.FormatError.countMismatch(2)) { try WordKeyFile.read(url, unitCount: 3) }
    }

    @Test func filteringKeepsEachUnitsKeys() {
        let edge = JoinFeatures(cepstrum: [Float](repeating: 0, count: JoinFeatures.cepstrumCount), f0: nil)
        let context = UnitContext(leftStress: nil, rightStress: 0, wordBoundary: false, pauseBefore: false, pauseAfter: false)
        let units = (0..<3).map { k in
            DiphoneUnit(left: .DH, right: .AH, context: context, start: k * 10, end: k * 10 + 10, boundary: k * 10 + 5,
                        startJoin: edge, endJoin: edge, utterance: Int32(k), position: 0)
        }
        var database = UnitDatabase(sampleRate: 16_000, units: units, pool: PCMPool(samples: [Int16](repeating: 0, count: 30)))
        database.wordKeys = [1, 2, 3, 4, 5, 6]
        database.epochs = [7]
        let kept = database.filtered { $0.utterance != 1 }
        #expect(kept.units.count == 2 && kept.wordKeys == [1, 2, 5, 6] && kept.epochs == [7])
    }

    /// Two identical DH-AH units, the first cut from "the", the second from
    /// "another".
    @Test func aUnitFromAnotherWordCostsMore() {
        let edge = JoinFeatures(cepstrum: [Float](repeating: 0, count: JoinFeatures.cepstrumCount), f0: nil)
        let context = UnitContext(leftStress: nil, rightStress: 0, wordBoundary: false, pauseBefore: false, pauseAfter: false)
        let units = (0..<2).map { k in
            DiphoneUnit(left: .DH, right: .AH, context: context, start: k * 200, end: k * 200 + 200, boundary: k * 200 + 100,
                        startJoin: edge, endJoin: edge, utterance: Int32(k), position: 0)
        }
        var database = UnitDatabase(sampleRate: 16_000, units: units, pool: PCMPool(samples: [Int16](repeating: 0, count: 400)))
        let the = WordKeyFile.key("the"), another = WordKeyFile.key("another")
        database.wordKeys = [the, the, another, another]
        var selector = UnitSelector(database: database)
        var t = DiphoneTarget(left: .DH, right: .AH, context: context)
        t.leftWord = the; t.rightWord = the
        let base = selector.targetCost(1, t) - selector.targetCost(0, t)
        selector.weights.otherWord = 2
        #expect(selector.targetCost(1, t) - selector.targetCost(0, t) - base == 4)
        // Only the right half from another word: one charge.
        selector.database.wordKeys = [the, the, the, another]
        #expect(selector.targetCost(1, t) - selector.targetCost(0, t) - base == 2)
    }
}
