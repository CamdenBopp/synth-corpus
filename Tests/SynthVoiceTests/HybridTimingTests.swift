import Foundation
import Testing
@testable import SynthText
@testable import SynthVoice

@Suite("Hybrid selection")
struct HybridTimingTests {
    @Test func routing() {
        let strong = TargetPhone(phone: .UW, stress: 1, word: 0)
        let weak = TargetPhone(phone: .AH, stress: 0, word: 1)
        let stressed = TargetPhone(phone: .OW, stress: 1, word: 1)
        #expect(Synthesizer.preferredTiming([strong, weak], hasMinorBreak: false) == .original)
        #expect(Synthesizer.preferredTiming([strong, weak], hasMinorBreak: false, earlyHiatus: true) == .early)
        #expect(Synthesizer.preferredTiming([strong, stressed], hasMinorBreak: false) == .early)
        #expect(Synthesizer.preferredTiming([strong, weak], hasMinorBreak: true) == .onsets)
        var question = [strong, weak]
        Synthesizer.assignPhrasePositions(&question, endings: [.question, .question])
        #expect(Synthesizer.preferredTiming(question, hasMinorBreak: true) == .early)
    }

    @Test func statementGuard() {
        let sequence: [(Phone, Float?)] = [(.sil, nil), (.W, 265), (.ER, nil), (.K, nil), (.sil, nil)]
        let db = UnitDatabase(sampleRate: 22050, units: PitchFixture.units([sequence]), pool: PCMPool(samples: []))
        var source = UnitSelector(database: db)
        source.weights.modelPitch = true
        let selection = UnitSelector.Selection(units: [0,1,2,3], cost: 0, diagnostics: [])
        var phones = sequence.map { TargetPhone(phone: $0.0) }
        Synthesizer.assignPhrasePositions(&phones, endings: Array(repeating: .major, count: phones.count))
        phones[1].position?.modelHz = 130
        #expect(Synthesizer.terminalExcess(selection, phones: phones, using: source) > 0)
        phones[1].position?.question = true
        #expect(Synthesizer.terminalExcess(selection, phones: phones, using: source) == 0)
        phones[1].position?.question = false
        phones[1].position?.modelHz = 245
        #expect(Synthesizer.terminalExcess(selection, phones: phones, using: source) == 0)
    }

    @Test func bundleAndPreset() throws {
        var s = ApprovedSettingsTests().synthesizer()
        let unavailable = s.useHybridSettings()
        #expect(!unavailable)
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: url) }
        let db = s.selector.database
        for file in ["early.bin", "onsets.bin"] {
            try VoiceFile.write(db, units: url.appending(path: file))
        }
        s.hybridTiming = try HybridTiming(directory: url, original: db)
        let available = s.useHybridSettings()
        #expect(available)
        #expect(s.hybridEnabled)
        let refined = s.useRefinedSettings()
        #expect(refined && s.refineVoice && s.selector.weights.codaVoicing > 0)
        s.useHybridSettings()
        #expect(!s.refineVoice && s.selector.weights.codaVoicing == 0)
        s.useConnectedSettings()
        #expect(!s.hybridEnabled)
        var mismatch = db
        mismatch.sampleRate *= 2
        try VoiceFile.write(mismatch, units: url.appending(path: "early.bin"))
        #expect(throws: HybridTiming.LoadError.self) { _ = try HybridTiming(directory: url, original: db) }
    }
}
