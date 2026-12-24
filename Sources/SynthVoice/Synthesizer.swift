import Foundation
import SynthDSP
import SynthText

/// Text in, audio out: phonemize, build diphone targets, select units, join.
public struct Synthesizer: Sendable {
    public var phonemizer: Phonemizer
    public var selector: UnitSelector
    public var concatenator: Concatenator
    /// Per-vowel pitch targets from a learned model, used in place of the
    /// binned contour when `useIntonationModel` is on.
    public var intonation: IntonationModel?
    public var useIntonationModel = false
    /// Expands the model's contour around its mean (1 = as predicted).
    public var intonationSpread: Float = 1
    /// Per-phone expected lengths from a learned model, used in place of
    /// the per-phone medians when `useDurationPredictor` is on.
    public var durationPredictor: DurationPredictor?
    public var useDurationPredictor = false
    /// Pauses inside long unpunctuated stretches, where readers breathe,
    /// when `usePhraseBreaks` is on.
    public var phraseBreaks: PhraseBreakModel?
    public var usePhraseBreaks = false
    /// Off by default: corrects pitch and length misses after joining.
    public var modification = ProsodyModification()

    /// Pause lengths in seconds by phrase ending.
    public var pauses: [PhraseBreak: Double] = [.none: 0, .minor: 0.25, .major: 0.5, .question: 0.5]
    private var balancePhrases = false
    public var leadingPause = 0.1
    public var trailingPause = 0.3
    /// Ends the audio on true silence of `trailingPause`: corpus units end
    /// where LJSpeech's trimmed clips end, often mid-decay, so without
    /// this the last word can stop abruptly with ~70 ms of near-silence.
    public var padTrailingSilence = false
    /// Off by default: LPC spectral smoothing across mid-phone joins.
    public var joinSmoother: JoinSmoother?
    /// Fade over the last sound before the padded silence.
    public static let trailingFadeSeconds = 0.01
    /// Silence the opening and closing pause units outside a short grace
    /// past the phone boundary. Those units come from pauses inside corpus
    /// sentences, so their "silence" can hold the next word's onset:
    /// "Dismiss" was heard as "Dismissing", "Do Not Disturb" as "disturb her".
    public var silenceEdges = false
    /// Kept past the boundary for a final release or frication tail.
    public static let edgeGraceSeconds = 0.02
    /// Silence phrase-break pauses inside the utterance the same way.
    public var silenceInnerPauses = false
    /// Share of a join's level step, beyond `joinGainAllowanceDB`, taken
    /// out by a gain on the audio after it that eases back to 1 over
    /// `joinGainRampSeconds`. 0 leaves levels alone.
    public var joinGainMatch: Float = 0
    /// Gain in dB on a word's final D or T. The speaker's "-ed" endings sit
    /// 11.6 dB under the phone before, ours 12.5 dB (820 held-out
    /// sentences); recognition is best at 3 dB.
    public var codaStopGainDB: Float = 0
    public static let joinGainAllowanceDB: Float = 1.5
    public static let joinGainWindowSeconds = 0.015
    public static let joinGainRampSeconds = 0.04

    /// The settings of clip M, the version Camden picked by ear on
    /// 2026-12-08: no signal-level pitch or duration change; units chosen
    /// to fit the learned intonation (expanded twofold) and durations, no
    /// joins inside stressed vowels, predicted breathing pauses. Learned
    /// models the voice lacks stay off rather than failing.
    public mutating func useApprovedSettings() {
        // Switching back from the fluent preset restores the original costs.
        balancePhrases = false
        let defaults = UnitSelector.Weights()
        selector.weights.questionVoicing = defaults.questionVoicing
        selector.weights.longVowel = defaults.longVowel
        selector.weights.unvoicedVowelJoin = defaults.unvoicedVowelJoin
        selector.weights.splice = defaults.splice
        selector.weights.bridgePitch = defaults.bridgePitch
        selector.weights.joinPitch = defaults.joinPitch
        selector.weights.duration = defaults.duration
        selector.weights.durationTolerance = defaults.durationTolerance
        selector.weights.pitch = defaults.pitch
        useDurationPredictor = durationPredictor != nil
        usePhraseBreaks = phraseBreaks != nil
        useIntonationModel = intonation != nil
        intonationSpread = Self.approvedIntonationSpread
        selector.weights.modelPitch = true
        selector.weights.pitchTolerance = Self.approvedPitchTolerance
        selector.weights.joinLocation = Self.approvedJoinLocation
        // Charge join placement only in stressed vowels and diphthongs:
        // four held-out folds (820 utterances) 654 to 618 errors.
        selector.weights.joinLocationNucleusOnly = true
        concatenator.adaptiveFade = false
        concatenator.levelMatch = 0
        concatenator.boundaryJoinPhones = [.S, .SH, .F, .TH]
        padTrailingSilence = true
        silenceEdges = true
        phonemizer.theBeforeVowel = true
        // Known stem plus suffix before letter-to-sound ("toggles",
        // "thumbnails"): 87% exact against 68% on held-out CMUdict words.
        phonemizer.morphology = true
        modification.enabled = false
        selector.weights.fricativeVoicing = Self.approvedFricativeVoicing
        codaStopGainDB = Self.approvedCodaStopGainDB
        selector.weights.otherWord = Self.approvedOtherWord
        selector.weights.outerContext = Self.approvedOuterContext
        selector.weights.vVoiceBarTarget = Self.approvedVVoiceBarTarget
    }

    /// Favor continuous recordings and steadier timing while keeping the
    /// recorded waveform, phrase breaks and question contour intact.
    public mutating func useFluentSettings() {
        useApprovedSettings()
        selector.weights.longVowel = 12
        selector.weights.unvoicedVowelJoin = 4
        selector.weights.splice = 0.8
        selector.weights.bridgePitch = 5
        selector.weights.joinPitch = 7
        // Keep longer runs from winning at the expense of rhythm or stress.
        selector.weights.duration = 1.6
        selector.weights.durationTolerance = 0.55
        selector.weights.pitch = 6
        intonationSpread = 1.5
    }

    /// Same recordings and timings as the fluent preset, with level
    /// matching and correlation-aware mixing at recording changes.
    public mutating func useSmoothSettings() {
        useFluentSettings()
        concatenator.levelMatch = 0.85
        concatenator.adaptiveFade = true
    }

    public mutating func useBalancedSettings() {
        useSmoothSettings()
        selector.weights.questionVoicing = 4
        balancePhrases = true
    }

    public static let approvedIntonationSpread: Float = 2
    public static let approvedPitchTolerance: Float = 2
    public static let approvedJoinLocation: Float = 0.5
    public static let approvedFricativeVoicing: Float = 10
    /// Four held-out folds: 0 dB 597 errors, 1.5 590, 3 579, 4.5 582, 6 588.
    public static let approvedCodaStopGainDB: Float = 3
    /// Four held-out folds: 0 579 errors, 0.5 571, 1 548, 1.5 542, 2 558.
    /// No effect without the voice's wordkeys.bin.
    public static let approvedOtherWord: Float = 1.5
    /// Weigh the second neighboring phone on each side of a diphone.
    public static let approvedOuterContext: Float = 1
    public static let approvedVVoiceBarTarget: Float = 0.2

    public init(database: UnitDatabase, phonemizer: Phonemizer) {
        self.init(selector: UnitSelector(database: database), phonemizer: phonemizer)
    }

    public init(selector: UnitSelector, phonemizer: Phonemizer) {
        self.phonemizer = phonemizer
        self.selector = selector
        concatenator = Concatenator(database: selector.database)
    }

    public struct Result: Sendable {
        public var audio: MonoAudio
        public var phones: [TargetPhone]
        public var selection: UnitSelector.Selection
        public var words: [PhonemizedWord]
        /// Where each phone starts in `audio`, plus its end: phones.count + 1
        /// sample positions.
        public var phoneEdges: [Int]
        /// Output samples where two units that were not neighbours in the
        /// corpus meet (the middle of their crossfade's start).
        public var joins: [Int]
        /// Per join: moved to a phone boundary (see `Concatenator.boundaryJoinPhones`).
        public var joinAtBoundary: [Bool]
        /// Per join: the phone it falls in (or at whose end, when moved).
        public var joinPhones: [Phone]
        /// Why prosody modification did not run, if it did not.
        public var modificationSkipped: ProsodyModification.Skipped?
    }

    public func targetPhones(_ phrases: [PhonemizedPhrase]) -> [TargetPhone] {
        var minor: [Int] = []
        return targetPhones(phrases, minor: &minor)
    }

    private func targetPhones(_ phrases: [PhonemizedPhrase], minor: inout [Int]) -> [TargetPhone] {
        var phones = [TargetPhone(phone: .sil, pause: leadingPause)]
        var endings: [PhraseBreak] = [.none]
        var wordIndex = 0
        for (p, phrase) in phrases.enumerated() {
            for word in phrase.words {
                let key = WordKeyFile.key(word.text)
                phones += word.phones.map {
                    var t = TargetPhone(phone: $0.phone, stress: $0.stress, word: wordIndex)
                    t.wordKey = key
                    return t
                }
                endings += word.phones.map { _ in Self.pitchEnding(phrase) }
                wordIndex += 1
            }
            let pause = p == phrases.count - 1 ? trailingPause : (pauses[phrase.ending] ?? 0)
            if pause > 0, phones.last?.phone != .sil {
                if phrase.ending == .minor && p + 1 < phrases.count { minor.append(phones.count) }
                phones.append(TargetPhone(phone: .sil, pause: pause)); endings.append(.none)
            }
        }
        if phones.last?.phone != .sil { phones.append(TargetPhone(phone: .sil, pause: trailingPause)); endings.append(.none) }
        Self.assignPhrasePositions(&phones, endings: endings)
        if useIntonationModel, let intonation { Self.assignModelTargets(&phones, intonation.targets(phrases, spreadScale: intonationSpread)) }
        if useDurationPredictor, let durationPredictor {
            Self.assignExpectedLengths(&phones, durationPredictor.samples(phrases, rate: selector.database.sampleRate))
        }
        return phones
    }

    /// Puts the model's per-vowel targets on the vowels, in order, and gives
    /// each consonant a target interpolated (in semitones) between the
    /// nearest vowels of its phrase, or the nearest one at a phrase edge.
    static func assignModelTargets(_ phones: inout [TargetPhone], _ targets: [Float?]) {
        let vowels = phones.indices.filter { phones[$0].phone.isVowel }
        guard vowels.count == targets.count else { return }
        // A yes/no question's ending keeps the contour's rule-based rise: the
        // corpus (and a voice trained on it) reads questions falling.
        func ruleZone(_ i: Int) -> Bool {
            guard let p = phones[i].position else { return false }
            return p.question && p.fromEnd < PitchContour.endBins
        }
        for (i, t) in zip(vowels, targets) where !ruleZone(i) { phones[i].position?.modelHz = t }
        for i in phones.indices where phones[i].phone != .sil && !phones[i].phone.isVowel && !ruleZone(i) {
            var before: (Int, Float)?, after: (Int, Float)?
            var j = i - 1
            while j >= 0 && phones[j].phone != .sil { if phones[j].phone.isVowel, let t = phones[j].position?.modelHz { before = (j, t); break }; j -= 1 }
            j = i + 1
            while j < phones.count && phones[j].phone != .sil { if phones[j].phone.isVowel, let t = phones[j].position?.modelHz { after = (j, t); break }; j += 1 }
            switch (before, after) {
            case let ((a, x)?, (b, y)?):
                let w = Float(i - a) / Float(b - a)
                phones[i].position?.modelHz = x * pow(y / x, w)
            case let ((_, x)?, nil): phones[i].position?.modelHz = x
            case let (nil, (_, y)?): phones[i].position?.modelHz = y
            case (nil, nil): break
            }
        }
    }

    /// Puts predicted lengths on the non-pause phones, in order. Leaves
    /// them all unset when the counts disagree.
    static func assignExpectedLengths(_ phones: inout [TargetPhone], _ lengths: [Float?]) {
        let spoken = phones.indices.filter { phones[$0].phone != .sil }
        guard spoken.count == lengths.count else { return }
        for (i, length) in zip(spoken, lengths) { phones[i].position?.expectedSamples = length }
    }

    static let whWords: Set<String> = ["who", "whom", "whose", "what", "when", "where", "why", "which", "how"]

    /// The ending that shapes a phrase's pitch: a question rises only when it
    /// is yes/no. "Where did you park?" falls like a statement.
    static func pitchEnding(_ phrase: PhonemizedPhrase) -> PhraseBreak {
        guard phrase.ending == .question else { return phrase.ending }
        let first = phrase.words.first?.text.lowercased() ?? ""
        return whWords.contains(first) ? .major : .question
    }

    /// Phrase positions for the pitch contour. A phrase is a run of phones
    /// between pauses, the same definition the contour was learned with.
    static func assignPhrasePositions(_ phones: inout [TargetPhone], endings: [PhraseBreak]) {
        var runs: [Range<Int>] = []
        var i = 0
        while i < phones.count {
            while i < phones.count && phones[i].phone == .sil { i += 1 }
            let start = i
            while i < phones.count && phones[i].phone != .sil { i += 1 }
            if start < i { runs.append(start..<i) }
        }
        for (k, run) in runs.enumerated() {
            let question = endings[run.upperBound - 1] == .question
            let lastVowel = run.last { phones[$0].phone.isVowel } ?? run.lowerBound
            for j in run {
                phones[j].position = PhrasePosition(fromStart: j - run.lowerBound, fromEnd: run.upperBound - 1 - j,
                                                    utteranceFinal: k == runs.count - 1, question: question,
                                                    stressed: phones[j].phone.isVowel && phones[j].stress == 1,
                                                    finalSyllable: j >= lastVowel)
            }
        }
    }

    /// `phrases` split at predicted breaks when that is enabled.
    public func phrased(_ phrases: [PhonemizedPhrase]) -> [PhonemizedPhrase] {
        guard usePhraseBreaks, let phraseBreaks else { return phrases }
        return phraseBreaks.apply(phrases)
    }

    public func synthesize(_ text: String) -> Result {
        let phrases = phrased(phonemizer.phonemize(text))
        var minor: [Int] = []
        let phones = targetPhones(phrases, minor: &minor)
        let selection = selector.select(DiphoneTarget.sequence(phones))
        let rendering = concatenator.renderDetailed(selection.units)
        var samples = rendering.samples
        var edges = [0] + rendering.unitBoundaries + [samples.count]
        var skipped: ProsodyModification.Skipped?
        let units = selector.database.units
        // Unit j starts in phone j; a join is where it does not continue unit j - 1.
        let joinUnits = selection.units.indices.dropFirst().filter { j in
            !units[Int(selection.units[j])].follows(units[Int(selection.units[j - 1])])
        }
        var joins = joinUnits.map { rendering.unitStarts[$0] }
        switch modification.apply(rendering, phones: phones, selector: selector) {
        case .success(let modified):
            samples = modified.samples
            // Carry each join through its phone's new span, linearly.
            joins = zip(joinUnits, joins).map { j, t in Self.remap(t, from: (edges[j], edges[j + 1]),
                                                                       to: (modified.phoneEdges[j], modified.phoneEdges[j + 1])) }
            edges = modified.phoneEdges
        case .failure(let reason): skipped = reason
        }
        if let joinSmoother {
            let midPhone = joins.indices.filter { !(rendering.joinAtBoundary.indices.contains($0) && rendering.joinAtBoundary[$0]) }
            joinSmoother.apply(&samples, at: midPhone.map { joins[$0] })
        }
        if joinGainMatch > 0 {
            Self.matchJoinGain(&samples, at: joins, share: joinGainMatch, sampleRate: selector.database.sampleRate)
        }
        if codaStopGainDB != 0 {
            let finals = Self.wordFinalStops(phones.map { ($0.phone, $0.word) })
            Self.applyGain(&samples, spans: finals.compactMap { k in k + 1 < edges.count ? edges[k]..<edges[k + 1] : nil },
                           db: codaStopGainDB, rampSeconds: Self.codaStopRampSeconds, sampleRate: selector.database.sampleRate)
        }
        if silenceEdges {
            Self.silenceOutsideSpeech(&samples, edges: edges, graceSeconds: Self.edgeGraceSeconds,
                                      fadeSeconds: Self.trailingFadeSeconds, sampleRate: selector.database.sampleRate)
        }
        if silenceInnerPauses {
            let inner = phones.indices.dropFirst().dropLast().filter { phones[$0].phone == .sil }
            Self.silencePauses(&samples, edges: edges, pauses: inner, graceSeconds: Self.edgeGraceSeconds,
                               fadeSeconds: Self.trailingFadeSeconds, sampleRate: selector.database.sampleRate)
        }
        if padTrailingSilence {
            Self.padSilence(&samples, edges: &edges, seconds: trailingPause, fadeSeconds: Self.trailingFadeSeconds,
                            sampleRate: selector.database.sampleRate)
        }
        if balancePhrases, edges.count == phones.count + 1, selection.diagnostics.isEmpty {
            let rate = selector.database.sampleRate
            Self.balanceConsonants(&samples, phones: phones, edges: edges, rate: rate)
            Self.trimStopClosures(&samples, edges: &edges, joins: &joins, phones: phones, rate: rate)
            Self.trimQuietBreaks(&samples, edges: &edges, joins: &joins, minor: minor, rate: rate)
        }
        return Result(audio: MonoAudio(samples: samples, sampleRate: selector.database.sampleRate),
                      phones: phones, selection: selection, words: phrases.flatMap(\.words),
                      phoneEdges: edges, joins: joins, joinAtBoundary: rendering.joinAtBoundary,
                      joinPhones: joinUnits.map { phones[$0].phone }, modificationSkipped: skipped)
    }

    /// Fades the end of `samples` and appends `seconds` of zeros, extending
    /// the last phone (the closing pause) to cover them.
    static func padSilence(_ samples: inout [Float], edges: inout [Int], seconds: Double, fadeSeconds: Double, sampleRate: Double) {
        let fade = min(samples.count, Int(fadeSeconds * sampleRate))
        for k in 0..<fade {
            samples[samples.count - fade + k] *= Float(fade - 1 - k) / Float(max(1, fade))
        }
        samples.append(contentsOf: repeatElement(0, count: max(0, Int(seconds * sampleRate))))
        if !edges.isEmpty { edges[edges.count - 1] = samples.count }
    }

    /// Zeros everything before the first phone boundary and after the
    /// last, outside `graceSeconds`, with `fadeSeconds` ramps.
    static func silenceOutsideSpeech(_ samples: inout [Float], edges: [Int], graceSeconds: Double, fadeSeconds: Double, sampleRate: Double) {
        guard edges.count >= 4, !samples.isEmpty else { return }
        let grace = Int(graceSeconds * sampleRate), fade = max(1, Int(fadeSeconds * sampleRate))
        let speechStart = max(0, edges[1] - grace), speechEnd = min(samples.count, edges[edges.count - 2] + grace)
        guard speechStart < speechEnd else { return }
        for i in 0..<speechStart { samples[i] = 0 }
        for k in 0..<min(fade, speechEnd - speechStart) { samples[speechStart + k] *= Float(k) / Float(fade) }
        for k in 0..<min(fade, speechEnd - speechStart) { samples[speechEnd - 1 - k] *= Float(k) / Float(fade) }
        for i in speechEnd..<samples.count { samples[i] = 0 }
    }

    /// Zeros the inside of each pause phone (phone k spans edges[k] to
    /// edges[k + 1]) beyond `graceSeconds` from either side, with ramps.
    static func silencePauses(_ samples: inout [Float], edges: [Int], pauses: [Int], graceSeconds: Double, fadeSeconds: Double, sampleRate: Double) {
        let grace = Int(graceSeconds * sampleRate), fade = max(1, Int(fadeSeconds * sampleRate))
        for k in pauses where k + 1 < edges.count {
            let a = min(samples.count, edges[k] + grace), b = max(0, min(samples.count, edges[k + 1] - grace))
            guard b - a > 2 * fade else { continue }
            for j in 0..<fade { samples[a + j] *= Float(fade - j) / Float(fade); samples[b - 1 - j] *= Float(fade - j) / Float(fade) }
            for i in (a + fade)..<(b - fade) { samples[i] = 0 }
        }
    }

    /// Softens the level step at each join: measures RMS over a window on
    /// each side, then scales the audio after the join by `share` of the
    /// step beyond the allowance, the gain easing back to 1 over the ramp.
    static func matchJoinGain(_ samples: inout [Float], at joins: [Int], share: Float, sampleRate: Double) {
        let window = Int(joinGainWindowSeconds * sampleRate), ramp = max(1, Int(joinGainRampSeconds * sampleRate))
        func rms(_ range: Range<Int>) -> Float {
            let r = range.clamped(to: 0..<samples.count)
            guard !r.isEmpty else { return 0 }
            return (r.reduce(Float(0)) { $0 + samples[$1] * samples[$1] } / Float(r.count)).squareRoot()
        }
        for j in joins where j - window >= 0 && j + window <= samples.count {
            let before = rms((j - window)..<j), after = rms(j..<(j + window))
            guard before > 1e-4, after > 1e-4 else { continue }
            let step = 20 * log10(after / before)
            let excess = step > 0 ? max(0, step - joinGainAllowanceDB) : min(0, step + joinGainAllowanceDB)
            guard excess != 0 else { continue }
            let correction = -share * excess
            for k in 0..<min(ramp, samples.count - j) {
                let db = correction * Float(ramp - k) / Float(ramp)
                samples[j + k] *= pow(10, db / 20)
            }
        }
    }

    static let codaStopRampSeconds = 0.005

    /// Indices of phones that are D or T and the last phone of their word.
    static func wordFinalStops(_ phones: [(phone: Phone, word: Int?)]) -> [Int] {
        phones.indices.filter { k in
            [.D, .T].contains(phones[k].phone) && phones[k].word != nil
                && (k + 1 == phones.count || phones[k + 1].word != phones[k].word)
        }
    }

    /// Multiplies each span by `db`, ramping in and out over `rampSeconds`.
    static func applyGain(_ samples: inout [Float], spans: [Range<Int>], db: Float, rampSeconds: Double, sampleRate: Double) {
        let ramp = max(1, Int(rampSeconds * sampleRate)), full = pow(10, db / 20)
        for span in spans {
            let r = span.clamped(to: 0..<samples.count)
            guard !r.isEmpty else { continue }
            for i in r {
                let edge = min(i - r.lowerBound, r.upperBound - 1 - i)
                let share = Float(min(edge, ramp)) / Float(ramp)
                samples[i] *= 1 + (full - 1) * share
            }
        }
    }

    static func remap(_ t: Int, from a: (Int, Int), to b: (Int, Int)) -> Int {
        guard a.1 > a.0 else { return b.0 }
        return b.0 + Int((Double(t - a.0) * Double(b.1 - b.0) / Double(a.1 - a.0)).rounded())
    }
}

extension Synthesizer {
    /// Soften long, isolated final releases and sibilants that are louder
    /// than nearby vowels. A quiet consonant is never boosted.
    static func balanceConsonants(_ samples: inout [Float], phones: [TargetPhone], edges: [Int], rate: Double) {
        func level(_ i: Int) -> Float {
            let r = edges[i]..<max(edges[i], edges[i + 1])
            guard !r.isEmpty else { return -100 }
            let energy = samples[r].reduce(Float(0)) { $0 + $1 * $1 }
            return 10 * log10(max(1e-10, energy / Float(r.count)))
        }
        // A soft interior word can disappear between louder recordings.
        // Use the strongest vowel, preserving relative stress within the word.
        var first = 0
        while first < phones.count {
            var end = first + 1
            while end < phones.count && phones[end].word == phones[first].word { end += 1 }
            defer { first = end }
            guard phones[first].word != nil, first > 0, end < phones.count,
                  phones[first - 1].phone != .sil, phones[end].phone != .sil,
                  let peak = (first..<end).filter({ phones[$0].phone.isVowel }).map(level).max(),
                  peak < -24, peak > -34, edges[end] > edges[first] else { continue }
            let word = edges[first]..<edges[end]
            let headroom = samples[word].reduce(Float(0)) { max($0, abs($1)) }
            if headroom < 0.7 {
                applyGain(&samples, spans: [word], db: min(3, -24 - peak), rampSeconds: 0.055, sampleRate: rate)
            }
        }
        for i in phones.indices {
            let span = edges[i]..<max(edges[i], edges[i + 1])
            let attenuation: Float
            switch phones[i].phone {
            case .K where i + 1 < phones.count && phones[i + 1].phone == .sil:
                // Keep short closures and very faint releases intact.
                let duration = Float(Double(span.count) / rate)
                attenuation = min(4.5, max(0, (duration - 0.085) * 75), max(0, level(i) + 46))
            case .S, .SH:
                var vowels: [Float] = []
                for direction in [-1, 1] {
                    var j = i + direction
                    while phones.indices.contains(j), phones[j].phone != .sil, abs(j - i) <= 4 {
                        if phones[j].phone.isVowel { vowels.append(level(j)); break }
                        j += direction
                    }
                }
                guard !vowels.isEmpty else { continue }
                let nearby = vowels.reduce(0, +) / Float(vowels.count)
                attenuation = min(5, max(0, level(i) - max(-23, nearby - 1)))
            default: continue
            }
            if attenuation > 0 {
                applyGain(&samples, spans: [span], db: -attenuation, rampSeconds: 0.009, sampleRate: rate)
            }
        }
    }

    /// Remove only quiet space from the middle of minor breaks. Preserve
    /// audible breaths, releases, onsets and the alignment of all later units.
    static func trimQuietBreaks(_ samples: inout [Float], edges: inout [Int], joins: inout [Int],
                                minor: [Int], rate: Double) {
        let keep = Int(rate * 0.11), fade = Int(rate * 0.005)
        guard fade > 0 else { return }
        for i in minor.reversed() where i > 0 && i + 2 < edges.count {
            let extra = edges[i + 1] - edges[i] - keep
            guard extra > fade else { continue }
            let cut = edges[i] + keep / 2
            let end = cut + extra
            removeQuietInterval(&samples, edges: &edges, joins: &joins, cut: cut, end: end, fade: fade)
        }
    }

    /// Some alignments leave part of the stop closure in the preceding
    /// vowel. Shorten only a continuous quiet interval spanning that cut.
    static func trimStopClosures(_ samples: inout [Float], edges: inout [Int], joins: inout [Int],
                                 phones: [TargetPhone], rate: Double) {
        let fade = Int(rate * 0.005)
        guard fade > 0 else { return }
        for i in phones.indices.reversed() where i > 0 && i + 1 < phones.count {
            guard phones[i].phone == .K, phones[i - 1].phone.isVowel, phones[i + 1].phone == .sil,
                  edges[i + 1] - edges[i] > Int(0.12 * rate) else { continue }
            var left = edges[i], right = left
            while left > edges[i - 1] && abs(samples[left - 1]) < 0.008 { left -= 1 }
            while right < edges[i + 1] && abs(samples[right]) < 0.008 { right += 1 }
            let cut = left + Int(0.025 * rate)
            let end = min(right - Int(0.015 * rate), cut + Int(0.065 * rate))
            guard cut < edges[i], end > edges[i], right < edges[i + 1] else { continue }
            removeQuietInterval(&samples, edges: &edges, joins: &joins, cut: cut, end: end, fade: fade)
        }
    }

    private static func removeQuietInterval(_ samples: inout [Float], edges: inout [Int], joins: inout [Int],
                                            cut: Int, end: Int, fade: Int) {
        guard cut >= fade, end + fade <= samples.count,
              samples[(cut - fade)..<(end + fade)].allSatisfy({ abs($0) < 0.008 }) else { return }
        for k in 0..<fade {
            let w = Float(k) / Float(fade)
            samples[cut - fade + k] *= 1 - w
            samples[end + k] *= w
        }
        samples.removeSubrange(cut..<end)
        for k in edges.indices where edges[k] > cut { edges[k] = max(cut, edges[k] - (end - cut)) }
        for k in joins.indices where joins[k] > cut { joins[k] = max(cut, joins[k] - (end - cut)) }
    }
}
