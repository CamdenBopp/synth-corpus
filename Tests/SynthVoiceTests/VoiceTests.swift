import Foundation
import Testing
@testable import SynthText
@testable import SynthVoice

/// A tiny database: two "utterances" of a 200 Hz tone, cut into diphones.
enum ToyVoice {
    static let rate = 16_000.0
    static func tone(_ count: Int, frequency: Double, phase: Double = 0) -> [Int16] {
        (0..<count).map { Int16(10_000 * sin(phase + 2 * .pi * frequency * Double($0) / rate)) }
    }

    static func make() -> UnitDatabase {
        let a = tone(8_000, frequency: 200), b = tone(8_000, frequency: 200, phase: 1.3)
        let pool = PCMPool(samples: a + b)
        let join = JoinFeatures(cepstrum: Array(repeating: 0, count: 13), f0: 200)
        func context(_ before: Bool, _ after: Bool) -> UnitContext {
            UnitContext(leftStress: nil, rightStress: nil, wordBoundary: false, pauseBefore: before, pauseAfter: after)
        }
        // Utterance 0: sil M AA S sil at 1000-sample cuts. Utterance 1: sil S AA M sil.
        var units: [DiphoneUnit] = []
        for (u, phones, offset) in [(Int32(0), [Phone.sil, .M, .AA, .S, .sil], 0), (Int32(1), [.sil, .S, .AA, .M, .sil], 8_000)] {
            for i in 0..<(phones.count - 1) {
                let start = offset + 1_000 + i * 1_500
                units.append(DiphoneUnit(left: phones[i], right: phones[i + 1], context: context(i == 0 || phones[i - 1] == .sil, i + 2 >= phones.count || phones[i + 2] == .sil),
                                  start: start, end: start + 1_500, boundary: start + 750,
                                  startJoin: join, endJoin: join, utterance: u, position: Int32(i)))
            }
        }
        return UnitDatabase(sampleRate: rate, units: units, pool: pool)
    }
}

@Suite("Voice")
struct VoiceTests {
    @Test("Units file round-trips exactly")
    func roundTrip() throws {
        let database = ToyVoice.make()
        let url = FileManager.default.temporaryDirectory.appending(path: "units-\(UUID()).bin")
        defer { try? FileManager.default.removeItem(at: url) }
        try VoiceFile.write(database, units: url)
        let loaded = try VoiceFile.read(units: url, pool: database.pool)
        #expect(Array(loaded.units) == Array(database.units))
        #expect(loaded.sampleRate == database.sampleRate)
    }

    @Test func voiceFileRejectsARecordItCannotTrust() throws {
        let database = ToyVoice.make()
        let url = FileManager.default.temporaryDirectory.appending(path: "units-\(UUID()).bin")
        defer { try? FileManager.default.removeItem(at: url) }
        try VoiceFile.write(database, units: url)
        var bytes = try Data(contentsOf: url)
        let second = VoiceFile.headerSize + VoiceFile.recordSize
        bytes[second] = 200   // no such phone
        try bytes.write(to: url)
        #expect(throws: VoiceFile.FormatError.badRecord(1)) { try VoiceFile.read(units: url, pool: database.pool) }
        bytes[second] = 0
        let end = second + VoiceFile.endOffset
        bytes.replaceSubrange(end..<end + 4, with: withUnsafeBytes(of: UInt32(database.pool.count + 1).littleEndian) { Data($0) })
        try bytes.write(to: url)
        #expect(throws: VoiceFile.FormatError.badRecord(1)) { try VoiceFile.read(units: url, pool: database.pool) }
    }

    @Test("A corrupt header is an error, not a crash")
    func corrupt() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "bad-\(UUID()).bin")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data([1, 2, 3]).write(to: url)
        #expect(throws: VoiceFile.FormatError.self) { try VoiceFile.read(units: url, pool: PCMPool(samples: [])) }
    }

    @Test("Corpus-adjacent units render the source audio sample for sample")
    func contiguousIsExact() {
        let database = ToyVoice.make()
        let audio = Concatenator(database: database).render([0, 1, 2])
        let source = database.pool.floats(database.units[0].start..<database.units[2].end)
        #expect(audio == source)
    }

    @Test("The selector prefers an unbroken corpus run when it matches")
    func prefersContiguous() {
        // Two copies of "sil M AA S sil" with different edge spectra. Within an
        // utterance, adjacent edges are identical (same cut); across copies they
        // differ. The cheapest path stays inside one copy.
        var database = ToyVoice.make()
        let copy = database.units[0..<4].map { u -> DiphoneUnit in
            var v = u
            v.utterance = 2
            v.startJoin.cepstrum = Cepstrum(Array(repeating: 3, count: 13))
            v.endJoin.cepstrum = Cepstrum(Array(repeating: 3, count: 13))
            return v
        }
        database = UnitDatabase(sampleRate: database.sampleRate, units: database.units + copy, pool: database.pool)
        let targets = DiphoneTarget.sequence([.init(phone: .sil), .init(phone: .M, word: 0), .init(phone: .AA, word: 0), .init(phone: .S, word: 0), .init(phone: .sil)])
        let selection = UnitSelector(database: database).select(targets)
        #expect(Set(selection.units.map { database.units[Int($0)].utterance }).count == 1, "\(selection.units)")
        #expect(selection.diagnostics.isEmpty)
    }

    @Test("A missing diphone is substituted and reported")
    func substitution() {
        let database = ToyVoice.make()
        // Z-AA is not in the toy corpus; S-AA is its listed substitute.
        let targets = DiphoneTarget.sequence([.init(phone: .sil), .init(phone: .Z, word: 0), .init(phone: .AA, word: 0)])
        let selection = UnitSelector(database: database).select(targets)
        #expect(selection.diagnostics.contains(.substitutedDiphone(wanted: "Z-AA", used: "S-AA")))
        #expect(selection.diagnostics.contains { if case .substitutedDiphone(wanted: "sil-Z", _) = $0 { true } else { false } })
    }

    @Test("A join is phase-aligned: no amplitude dip across the crossfade")
    func joinIsPhaseAligned() {
        let database = ToyVoice.make()
        // AA-S from utterance 0, then S-AA from utterance 1, whose tone is 1.3
        // radians out of phase. Unaligned, the crossfade would dip to about
        // cos(0.65) = 80% amplitude.
        let audio = Concatenator(database: database).render([2, 5])
        let joinAt = 1_500
        let period = 80   // 200 Hz at 16 kHz
        func rms(_ range: Range<Int>) -> Float { (audio[range].reduce(0) { $0 + $1 * $1 } / Float(range.count)).squareRoot() }
        let reference = rms(0..<joinAt)
        for window in stride(from: joinAt - period, to: joinAt + 2 * period, by: period / 2) {
            #expect(rms(window..<(window + period)) > 0.97 * reference, "window at \(window)")
        }
    }

    @Test("A real join crossfades without a discontinuity")
    func joinIsSmooth() {
        let database = ToyVoice.make()
        // sil-M from utterance 0, then M-sil... use AA-S (u0) then S-AA (u1): a real join inside S.
        let audio = Concatenator(database: database).render([2, 5])
        let jumps = zip(audio.dropFirst(), audio).map { abs($0 - $1) }
        // A 200 Hz tone at 10000/32768 amplitude changes by at most ~0.024 per sample.
        #expect((jumps.max() ?? 0) < 0.03, "largest step \(jumps.max() ?? 0)")
    }

    @Test("A unit recorded next to the wanted neighbour phones costs less")
    func phoneticContext() throws {
        // Utterance 0 has "M AA S"; a copy (utterance 2) has "Z AA S". Both
        // AA-S units match the diphone and its stress and pause context; only
        // the phone recorded before AA differs.
        var database = ToyVoice.make()
        let copy = database.units[0..<4].enumerated().map { (k, u) -> DiphoneUnit in
            var v = u
            v.utterance = 2
            if k == 0 { v.right = .Z }
            if k == 1 { v.left = .Z }
            return v
        }
        database = UnitDatabase(sampleRate: database.sampleRate, units: database.units + copy, pool: database.pool)
        let selector = UnitSelector(database: database)
        let target = DiphoneTarget.sequence([.init(phone: .sil), .init(phone: .M, word: 0), .init(phone: .AA, word: 0),
                                             .init(phone: .S, word: 0), .init(phone: .sil)])[2]
        let original = try #require(database.units.indices.first { database.units[$0].utterance == 0 && database.units[$0].left == .AA })
        let other = try #require(database.units.indices.first { database.units[$0].utterance == 2 && database.units[$0].left == .AA })
        #expect(selector.recordedPrevious(other) == .Z)
        #expect(selector.targetCost(Int32(original), target) + selector.weights.phoneticContext <= selector.targetCost(Int32(other), target))
    }
}
