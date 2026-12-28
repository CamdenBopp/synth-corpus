import Foundation
import Testing
@testable import SynthText
@testable import SynthVoice

@Suite("Cadence selection")
struct CadenceTests {
    private func fixture() -> UnitDatabase {
        let units = DurationFixture.units([DurationFixture.lengthening, DurationFixture.lengthening])
        return UnitDatabase(sampleRate: 16_000, units: units, pool: PCMPool(samples: []))
    }

    @Test func profileRejectsCorruptionAndScoresCuts() throws {
        let db = fixture()
        var data = Data("SQC1".utf8)
        func append<T: FixedWidthInteger>(_ v: T) {
            withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) }
        }
        append(UInt32(db.units.count))
        append(UInt64(0))
        append(db.units.indices.reduce(UInt64.zero) { $0 + UInt64(($1+1)*db.units[$1].start) })
        for f in [Float(0.1), 0, 0, 0] { append(f.bitPattern) }
        for i in db.units.indices { data.append(contentsOf: [0,0,128,i == 1 ? 20 : 0,0,128,32,0]) }
        let profile = try SelectionProfile(data: data, database: db)
        #expect(profile.quality(0) == 1)
        #expect(profile.seam(1, 6) == 2)
        var s = UnitSelector(database: db)
        s.selectionProfile = profile
        let cost = s.joinCost(1, 6)
        s.weights.learnedJoin = 1
        #expect(s.joinCost(1, 6) > cost)
        #expect(s.joinCost(1, 2) == 0)
        #expect(throws: SelectionProfile.LoadError.self) { try SelectionProfile(data: data.dropLast(), database: db) }
        data[16] ^= 1
        #expect(throws: SelectionProfile.LoadError.self) { try SelectionProfile(data: data, database: db) }
        data[16] ^= 1
        data.replaceSubrange(24..<28, with: [0,0,128,127])
        #expect(throws: SelectionProfile.LoadError.self) { try SelectionProfile(data: data, database: db) }
    }

    @Test func runsRequireTheSameWordAndContiguousPhones() {
        var db = fixture()
        let phones = DurationFixture.lengthening.map { triple -> TargetPhone in
            var t = TargetPhone(phone: triple.0, stress: triple.1, word: triple.0 == .sil ? nil : 0)
            if t.word != nil { t.wordKey = 42 }
            return t
        }
        let targets = DiphoneTarget.sequence(phones)
        db.wordKeys = [UInt32](repeating: 42, count: db.units.count * 2)
        db.wordKeys[10] = 41
        var selector = UnitSelector(database: db)
        #expect(selector.recordedRuns(targets).allSatisfy { $0.isEmpty })
        selector.weights.recordedRun = 0.5
        #expect(selector.recordedRuns(targets) == [[],[1],[2],[]])
        #expect(selector.select(targets).units == selector.select(targets).units)
    }

    @Test func adaptiveGainKeepsQuietStopsAndSoftensStrongReleases() {
        let phones = [TargetPhone(phone: .AE, word: 0), TargetPhone(phone: .T, word: 0)]
        func render(_ amplitude: Float) -> [Float] {
            var samples = [Float](repeating: 0.1, count: 1200) + (0..<600).map { $0 % 2 == 0 ? amplitude : -amplitude }
            Synthesizer.shapeConsonants(&samples, phones: phones, edges: [0,1200,1800], rate: 10000, maximumBoost: 3)
            return samples
        }
        #expect(render(0)[1500] == 0)
        #expect(render(0.01)[1500] > 0.01)
        #expect(render(0.4)[1500] < 0.4)
        #expect(render(0.4)[500] == 0.1)
        #expect(render(0.4)[1200] == 0.4)
    }

    @Test func sentenceGroupingKeepsQuestionEndingAndResetsWithEarlierPresets() {
        var s = ApprovedSettingsTests().synthesizer()
        let leaf = RegressionTree(nodes: [.init(feature: -1, threshold: 0, left: -1, right: -1, value: 0.3)])
        s.intonation = IntonationModel(referenceHz: 150, tree: leaf)
        s.phraseBreaks = PhraseBreakModel(tree: leaf, threshold: 0.2, pauseSeconds: 0.3)
        s.useCadenceSettings()
        #expect(s.selector.weights.recordedRun > 0 && s.selector.weights.learnedJoin == 0)
        s.useCadenceSettings(rate: 1.6)
        #expect(s.selector.weights.recordedRun == 0 && s.selector.weights.learnedJoin > 0)
        s.groupedProsody = true
        let question = PhraseBreakModelTests.phrase("do you want to save this", ending: .question)
        let phones = s.targetPhones([question])
        #expect(phones.compactMap { $0.position }.last?.modelHz == nil)
        #expect(phones.compactMap { $0.position }.first?.modelHz != nil)
        #expect(s.phrased([question]).count == 1)
        #expect(s.adaptiveConsonants)
        s.useFlowSettings()
        #expect(!s.adaptiveConsonants && !s.groupedProsody)
        #expect(s.selector.weights.unitQuality == 0 && s.selector.weights.learnedJoin == 0 && s.selector.weights.recordedRun == 0)
    }
}
