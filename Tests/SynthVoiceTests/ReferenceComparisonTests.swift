import Foundation
import Testing
@testable import SynthVoice

@Suite("Reference comparison")
struct ReferenceComparisonTests {
    typealias Word = ReferenceComparison.TimedWord

    static let rate = 1_000.0
    /// Four words, 100 samples each, back to back.
    static let words = ["The", "cat,", "sat", "down"].enumerated().map { Word(text: $0.element, start: $0.offset * 100, end: $0.offset * 100 + 100) }
    /// Steady F0 per word (Hz), sampled every 10 ms.
    static func frames(_ hz: [Double], wordLength: Double = 0.1) -> [(time: Double, hz: Double?)] {
        hz.enumerated().flatMap { w, f in (0..<10).map { (time: Double(w) * wordLength + Double($0) * wordLength / 10, hz: Optional(f)) } }
    }
    /// Three cepstra per frame, frame i = (i, i, i) shifted by `offset`.
    static func cepstra(_ n: Int, offset: Float = 0, energyOffset: Float = 0, repeatEach: Int = 1) -> [Float] {
        (0..<n).flatMap { i in Array(repeating: [Float(i) + energyOffset, Float(i) + offset, Float(i) + offset], count: repeatEach).joined() }
    }

    static func score(_ synthetic: [Word], f0: [Double], cepstra: [Float]) throws -> ReferenceComparison.Scores {
        try #require(ReferenceComparison.score(synthetic: synthetic, real: words, sampleRate: rate,
                                               syntheticF0: frames(f0, wordLength: Double(synthetic[0].length) / rate),
                                               realF0: frames([200, 220, 180, 160]),
                                               syntheticCepstra: cepstra, realCepstra: Self.cepstra(20),
                                               cepstrumStride: 3, cepstra: 3))
    }

    @Test func identicalSpeechScoresZero() throws {
        let s = try Self.score(Self.words, f0: [200, 220, 180, 160], cepstra: Self.cepstra(20))
        #expect(s.words == 4)
        #expect(s.durationError == 0)
        #expect(s.pitchError == 0)
        #expect(abs((s.pitchCorrelation ?? 0) - 1) < 1e-12)
        #expect(s.melCepstralDistortion == 0)
    }

    @Test func doubledWordsAreOneOctaveOfDurationError() throws {
        let slow = Self.words.map { Word(text: $0.text, start: $0.start * 2, end: $0.end * 2) }
        #expect(try Self.score(slow, f0: [200, 220, 180, 160], cepstra: Self.cepstra(20)).durationError == 1)
    }

    @Test func pitchErrorIgnoresOverallRegisterButNotShape() throws {
        // Everything three semitones up: same shape, no error.
        let up = [200.0, 220, 180, 160].map { $0 * pow(2, 3.0 / 12) }
        #expect(abs(try Self.score(Self.words, f0: up, cepstra: Self.cepstra(20)).pitchError ?? 1) < 1e-9)
        // One word four semitones high, the others exact: per-word errors
        // relative to each sentence's median are 0, 4, 0, 0 semitones (the
        // median word is unchanged), so the RMS is 2.
        var shaped = [200.0, 220, 180, 160]
        shaped[1] *= pow(2, 4.0 / 12)
        #expect(abs((try Self.score(Self.words, f0: shaped, cepstra: Self.cepstra(20)).pitchError ?? 0) - 2) < 1e-9)
    }

    @Test func timeWarpingForgivesTempoButNotSpectrum() throws {
        // The same frames held twice as long: DTW lines them up exactly.
        #expect(try Self.score(Self.words, f0: [200, 220, 180, 160], cepstra: Self.cepstra(20, repeatEach: 2)).melCepstralDistortion == 0)
        // Cepstra 1 and 2 off by 100 everywhere, far more than any frame
        // differs from its neighbours, so no warp can hide it (c0 is
        // skipped, so its offset of 50 adds nothing): per frame distance
        // 100 sqrt(2), scaled by 10/ln10 sqrt(2).
        let off = try Self.score(Self.words, f0: [200, 220, 180, 160],
                                 cepstra: Self.cepstra(20, offset: 100, energyOffset: 50)).melCepstralDistortion ?? 0
        #expect(abs(off - 10 / log(10) * 2 * 100) < 1e-9, "\(off)")
    }

    @Test func wordsMatchDespiteSpellingAndSplits() {
        let pairs = ReferenceComparison.matchWords(["Mister", "Smith's", "cat", "sat"], ["Mr.", "smith's", "cat,", "sat", "down"])
        #expect(pairs.map(\.0) == [1, 2, 3])
        #expect(pairs.map(\.1) == [1, 2, 3])
    }

    @Test func wordPitchIsTheMedianInsideTheWord() {
        let frames = [(time: 0.0, hz: 100.0), (0.01, 300), (0.02, 200), (0.05, 900)]
        #expect(ReferenceComparison.medianF0(frames, from: 0, to: 0.03) == 200)
        #expect(ReferenceComparison.medianF0(frames, from: 0.03, to: 0.04) == nil)
    }

    @Test func pitchJumpsCountOnlyBetweenVoicedFrames() {
        #expect(ReferenceComparison.pitchJumps([100, 200, nil, 400, 410, 205]) == 2)
    }

    @Test func spectralStepComparesFramesEitherSide() throws {
        // Frames (i, i, i): frames 1 and 3 differ by 2 in c1 and c2.
        let frames = Self.cepstra(5)
        let step = try #require(ReferenceComparison.spectralStep(frames, stride: 3, count: 3, hop: 10, at: 20, span: 1))
        #expect(abs(step - 10 / log(10) * 2.0.squareRoot() * 8.0.squareRoot()) < 1e-9)
        // Nearest frame to sample 24 is still frame 2; to 26, frame 3.
        #expect(ReferenceComparison.spectralStep(frames, stride: 3, count: 3, hop: 10, at: 24, span: 1) == step)
        #expect(ReferenceComparison.spectralStep(frames, stride: 3, count: 3, hop: 10, at: 26, span: 2) == nil)
        #expect(ReferenceComparison.spectralStep(frames, stride: 3, count: 3, hop: 10, at: 10, span: 2) == nil)
    }
}
