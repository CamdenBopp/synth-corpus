import Foundation
import Testing
@testable import SynthDSP
@testable import SynthText
@testable import SynthVoice

/// One vowel between two pauses, voiced at a steady pitch, with models that
/// expect a 2000-sample AA at a chosen target pitch.
enum OneVowel {
    static let rate = 16_000.0
    static let pause = 1_600
    static let expectedLength = 2_000

    static func position(final: Bool, question: Bool = false) -> PhrasePosition {
        PhrasePosition(fromStart: 0, fromEnd: 0, utteranceFinal: true, question: question, stressed: true, finalSyllable: final)
    }

    /// Models learned from 25 identical corpus AAs, final and not, and 25
    /// pauses far shorter than the test's (which must still be left alone).
    static func models(targetHz: Float) -> (PitchContour, DurationModel) {
        var phones: [CorpusPhone] = []
        for i in 0..<25 {
            for final in [false, true] {
                phones.append(CorpusPhone(utterance: Int32(i), phone: .AA, stress: 1, position: position(final: final),
                                          f0: targetHz, samples: expectedLength))
            }
            // An S as long as the AA, final and not, for the lengthening guard.
            for final in [false, true] {
                phones.append(CorpusPhone(utterance: Int32(i), phone: .S, stress: nil, position: position(final: final),
                                          f0: nil, samples: expectedLength))
            }
            phones.append(CorpusPhone(utterance: Int32(i), phone: .sil, stress: nil, position: position(final: false),
                                      f0: nil, samples: pause / 4))
            // The late-phrase level a question's rise starts from.
            phones.append(CorpusPhone(utterance: Int32(i), phone: .AH, stress: 0,
                                      position: PhrasePosition(fromStart: 0, fromEnd: PitchContour.endBins - 1,
                                                               utteranceFinal: true, stressed: false),
                                      f0: targetHz, samples: nil))
        }
        return (PitchContour(phones: phones), DurationModel(phones: phones))
    }

    static func phones(_ final: Bool, question: Bool = false, phone: Phone = .AA) -> [TargetPhone] {
        var aa = TargetPhone(phone: phone, stress: phone.isVowel ? 1 : nil, word: 0)
        aa.position = position(final: final, question: question)
        return [TargetPhone(phone: .sil, pause: 0.1), aa, TargetPhone(phone: .sil, pause: 0.1)]
    }

    /// Pause, `vowel` samples of a pulse train (period `period`) through a
    /// 700 Hz resonance, pause; epochs on the pulses.
    static func rendering(vowel: Int, period: Int = 80) -> Concatenator.Rendering {
        let n = 2 * pause + vowel
        var signal = [Double](repeating: 0, count: n)
        var epochs: [Int] = []
        for i in stride(from: pause, to: pause + vowel, by: period) { signal[i] = 1; epochs.append(i) }
        let r = exp(-.pi * 100 / rate), a1 = 2 * r * cos(2 * .pi * 700 / rate), a2 = -r * r
        var y1 = 0.0, y2 = 0.0
        for i in signal.indices {
            let y = signal[i] + a1 * y1 + a2 * y2
            y2 = y1; y1 = y; signal[i] = y
        }
        let peak = signal.map(abs).max() ?? 1
        return Concatenator.Rendering(samples: signal.map { Float(0.5 * $0 / peak) }, epochs: epochs,
                                      unitStarts: [pause / 2, pause + vowel / 2],
                                      unitBoundaries: [pause, pause + vowel])
    }

    /// Plans with pitch correction everywhere unless `scoped`.
    static func plan(vowel: Int, final: Bool = false, question: Bool = false, targetHz: Float = 200, scoped: Bool = false,
                     phone: Phone = .AA,
                     _ configure: (inout ProsodyModification) -> Void = { _ in }) throws -> ProsodyModification.Plan {
        let (contour, durations) = models(targetHz: targetHz)
        var modification = ProsodyModification()
        modification.pitchOnlyInQuestionEndings = scoped
        configure(&modification)
        return try #require(modification.plan(rendering(vowel: vowel), phones: phones(final, question: question, phone: phone), contour: contour,
                                              durations: durations, sampleRate: rate))
    }
}

@Suite("Prosody modification")
struct ProsodyModificationTests {
    @Test func lengthWithinToleranceIsKept() throws {
        let plan = try OneVowel.plan(vowel: 2_400)   // 0.26 octave long
        #expect(plan.lengths.map(\.after) == plan.lengths.map(\.before))
    }

    @Test func longPhoneIsShortenedToTheToleranceEdge() throws {
        let plan = try OneVowel.plan(vowel: 4_000)   // an octave long
        let edge = Int((Double(OneVowel.expectedLength) * pow(2, 0.35)).rounded())
        #expect(abs(plan.lengths[1].after - edge) <= 1)
        // Pauses keep their length.
        #expect(plan.lengths[0].after == OneVowel.pause)
        #expect(plan.lengths[2].after == OneVowel.pause)
    }

    @Test func phraseFinalPhoneIsLengthenedButNeverShortened() throws {
        #expect(try OneVowel.plan(vowel: 4_000, final: true).lengths[1].after == 4_000)
        let short = try OneVowel.plan(vowel: 1_000, final: true)
        let edge = Int((Double(OneVowel.expectedLength) / pow(2, 0.35)).rounded())
        #expect(abs(short.lengths[1].after - edge) <= 1)
    }

    @Test func shortFricativeIsNeverLengthened() throws {
        // Repeating noise grains would buzz, so a short S stays short while
        // a short vowel in the same place is lengthened.
        #expect(try OneVowel.plan(vowel: 1_000, final: true, phone: .S).lengths[1].after == 1_000)
        #expect(try OneVowel.plan(vowel: 1_000, final: true).lengths[1].after > 1_000)
    }

    @Test func pitchWithinToleranceIsKept() throws {
        // 200 Hz measured against 210 Hz wanted: under a semitone.
        let plan = try OneVowel.plan(vowel: 2_000, targetHz: 210)
        #expect(plan.factors.allSatisfy { $0 == 1 })
    }

    @Test func largePitchMissIsCorrectedOnlyBeyondTolerance() throws {
        // 200 Hz measured against 250 Hz wanted: 3.86 semitones, so 1.86
        // beyond the 2-semitone tolerance.
        let plan = try OneVowel.plan(vowel: 2_000, targetHz: 250)
        let voiced = plan.marks.indices.filter { plan.marks[$0].voiced }
        let middle = voiced[voiced.count / 2]
        let shift = 12 * log2(plan.factors[middle])
        #expect(abs(shift - (12 * log2(250.0 / 200) - 2)) < 0.01)
    }

    @Test func pitchShiftIsClamped() throws {
        // An octave miss is corrected by at most the maximum shift.
        let plan = try OneVowel.plan(vowel: 2_000, targetHz: 400)
        let shifts = plan.factors.map { 12 * log2($0) }
        #expect(abs((shifts.max() ?? 0) - 5) < 1e-4, "\(shifts.max() ?? 0)")
    }

    @Test func modifiedAudioMovesTowardTheTarget() throws {
        let rendering = OneVowel.rendering(vowel: 4_800)
        let (contour, durations) = OneVowel.models(targetHz: 400)
        var modification = ProsodyModification()
        modification.pitchOnlyInQuestionEndings = false
        modification.durationToleranceOctaves = 2   // pitch only
        let plan = try #require(modification.plan(rendering, phones: OneVowel.phones(false), contour: contour,
                                                  durations: durations, sampleRate: OneVowel.rate))
        let out = PSOLA().render(rendering.samples, marks: plan.marks, warp: plan.warp) { plan.factors[$0] }
        let frames = EpochTracker().track(MonoAudio(samples: out, sampleRate: OneVowel.rate)).frames
        let f0 = frames.compactMap(\.frequency).sorted()
        let median = try #require(f0.isEmpty ? nil : Double(f0[f0.count / 2]))
        let wanted = 200 * pow(2, 5.0 / 12)
        #expect(abs(median / wanted - 1) < 0.03, "wanted \(wanted) Hz, got \(median)")
    }

    @Test func scopedPitchLeavesStatementsAlone() throws {
        let plan = try OneVowel.plan(vowel: 2_000, targetHz: 300, scoped: true)
        #expect(plan.factors.allSatisfy { $0 == 1 })
    }

    @Test func scopedPitchRaisesAQuestionEnding() throws {
        // Level 200 Hz; the last phone's rise is 0.6 of 12 semitones, so the
        // target is 7.2 semitones up and the excess past tolerance is 5.2,
        // clamped to 5.
        let plan = try OneVowel.plan(vowel: 2_000, question: true, scoped: true)
        let shifts = plan.factors.map { 12 * log2($0) }
        #expect(abs((shifts.max() ?? 0) - 5) < 1e-4, "\(shifts.max() ?? 0)")
    }

    @Test func questionEndingIsOnlyRaisedEvenWithPitchEverywhere() throws {
        // The vowel is at 200 Hz and the models' level is 60 Hz, so even
        // with the rise the target is far below it. A question ending must
        // not be lowered; the same vowel in a statement is.
        let high = try OneVowel.plan(vowel: 2_000, question: true, targetHz: 60, scoped: false)
        #expect(high.factors.allSatisfy { $0 >= 1 })
        let statement = try OneVowel.plan(vowel: 2_000, question: false, targetHz: 60, scoped: false)
        #expect(statement.factors.contains { $0 < 1 })
    }

    @Test func applyReportsWhyItDidNothing() {
        let database = ToyVoice.make()
        let selector = UnitSelector(database: database)
        let rendering = Concatenator(database: database).renderDetailed([0, 1, 2, 3])
        let phones = [Phone.sil, .M, .AA, .S, .sil].map { TargetPhone(phone: $0) }
        var modification = ProsodyModification()
        #expect(modification.apply(rendering, phones: phones, selector: selector) == .failure(.disabled))
        modification.enabled = true
        #expect(modification.apply(rendering, phones: phones, selector: selector) == .failure(.noEpochs))
        var withEpochs = database
        withEpochs.epochs = [100]
        let other = UnitSelector(database: withEpochs)
        #expect(modification.apply(rendering, phones: Array(phones.prefix(3)), selector: other) == .failure(.unitsDoNotMatchPhones))
    }

    /// Voiced marks every 80 samples (200 Hz at 16 kHz) up to a join at
    /// 8000, then every 100 (160 Hz): a step of 3.9 semitones down.
    static func steppedMarks() -> [PSOLA.Mark] {
        Array(stride(from: 6_000, to: 8_000, by: 80)).map { PSOLA.Mark(sample: $0, voiced: true) }
            + Array(stride(from: 8_000, to: 10_000, by: 100)).map { PSOLA.Mark(sample: $0, voiced: true) }
    }

    @Test func joinPitchStepIsSpreadAcrossTheJoin() throws {
        let marks = Self.steppedMarks()
        var raw = [Double](repeating: 1, count: marks.count)
        ProsodyModification().smoothJoins([8_000], marks: marks, rate: OneVowel.rate, into: &raw)
        let last = try #require(marks.lastIndex { $0.sample < 8_000 }), first = last + 1
        // Next to the join each side moves half the excess (3.36 st) toward the other.
        let excess = 12 * log2(160.0 / 200) + 0.5
        #expect(abs(12 * log2(raw[last]) - excess / 2 * (1 - 80.0 / 640)) < 0.05)
        #expect(raw[last] < 1 && raw[first] > 1)
        #expect(abs(12 * log2(raw[first]) + excess / 2) < 0.05)
        // Beyond the 40 ms window (640 samples) nothing changes.
        #expect(marks.indices.filter { abs(marks[$0].sample - 8_000) > 640 }.allSatisfy { raw[$0] == 1 })
    }

    @Test func smallAndHugeJoinStepsAreLeftAlone() {
        var level = [PSOLA.Mark](), octave = [PSOLA.Mark]()
        for t in stride(from: 6_000, to: 10_000, by: 80) { level.append(.init(sample: t, voiced: true)) }
        for t in stride(from: 6_000, to: 8_000, by: 80) { octave.append(.init(sample: t, voiced: true)) }
        for t in stride(from: 8_000, to: 10_000, by: 160) { octave.append(.init(sample: t, voiced: true)) }
        for marks in [level, octave] {
            var raw = [Double](repeating: 1, count: marks.count)
            ProsodyModification().smoothJoins([8_000], marks: marks, rate: OneVowel.rate, into: &raw)
            #expect(raw.allSatisfy { $0 == 1 })
        }
    }
}
