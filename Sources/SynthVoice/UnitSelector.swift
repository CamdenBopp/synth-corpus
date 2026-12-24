import Foundation
import SynthDSP
import SynthText

/// A phone to be spoken, in sentence context.
public struct TargetPhone: Sendable, Equatable {
    public var phone: Phone
    public var stress: Int?
    /// Index of the word, nil for pauses.
    public var word: Int?
    /// For pauses: wanted duration in seconds.
    public var pause: Double?
    /// Place in its phrase, for the pitch target. Nil for pauses.
    public var position: PhrasePosition?
    /// `WordKeyFile.key` of the word's text, nil for pauses.
    public var wordKey: UInt32?

    public init(phone: Phone, stress: Int? = nil, word: Int? = nil, pause: Double? = nil) {
        self.phone = phone; self.stress = stress; self.word = word; self.pause = pause
    }
}

/// A diphone to be found in the database.
public struct DiphoneTarget: Sendable, Equatable {
    public var left: Phone
    public var right: Phone
    public var context: UnitContext
    /// Wanted duration of the silent half, when one side is a pause.
    public var leftPauseHalf: Double?
    public var rightPauseHalf: Double?
    /// The phones either side of the diphone, nil at the ends of the sequence.
    public var previous: Phone?
    public var next: Phone?
    /// Phrase positions of the diphone's two phones, for the pitch target.
    public var leftPosition: PhrasePosition?
    public var rightPosition: PhrasePosition?
    /// Word keys of the two phones (nil for pauses).
    public var leftWord: UInt32?
    public var rightWord: UInt32?
    /// The phones two away from the diphone (before `previous`, after
    /// `next`), nil past the ends of the sequence.
    public var previous2: Phone?
    public var next2: Phone?

    /// Diphones between consecutive phones, with the same context definitions
    /// the database builder uses.
    public static func sequence(_ phones: [TargetPhone]) -> [DiphoneTarget] {
        guard phones.count >= 2 else { return [] }
        return (0..<(phones.count - 1)).map { i in
            let a = phones[i], b = phones[i + 1]
            let context = UnitContext(
                leftStress: a.stress, rightStress: b.stress,
                wordBoundary: a.word != b.word,
                pauseBefore: i == 0 || phones[i - 1].phone == .sil,
                pauseAfter: i + 2 >= phones.count || phones[i + 2].phone == .sil)
            return DiphoneTarget(left: a.phone, right: b.phone, context: context,
                                 leftPauseHalf: a.pause.map { $0 / 2 }, rightPauseHalf: b.pause.map { $0 / 2 },
                                 previous: i > 0 ? phones[i - 1].phone : nil,
                                 next: i + 2 < phones.count ? phones[i + 2].phone : nil,
                                 leftPosition: a.position, rightPosition: b.position,
                                 leftWord: a.wordKey, rightWord: b.wordKey,
                                 previous2: i > 1 ? phones[i - 2].phone : nil,
                                 next2: i + 3 < phones.count ? phones[i + 3].phone : nil)
        }
    }
}

/// Things that went wrong or were approximated while selecting units. Never
/// silent: the caller can show or log them.
public enum SelectionDiagnostic: Sendable, Equatable {
    case substitutedDiphone(wanted: String, used: String)
    case missingDiphone(String)
}

/// Hunt & Black style unit selection: per-target candidate lists, target cost
/// on context, join cost on edge spectra and pitch, Viterbi for the cheapest
/// path. Corpus-adjacent units join for free, so long natural stretches win.
public struct UnitSelector: Sendable {
    public struct Weights: Sendable {
        public var stressClass: Float = 1.0     // primary vs not
        public var stressDigit: Float = 0.2
        /// Per half cut from a different word than the target's (needs the
        /// voice's wordkeys.bin).
        public var otherWord: Float = 0
        public var wordBoundary: Float = 1.0
        public var pauseBefore: Float = 0.5
        public var pauseAfter: Float = 1.0
        /// Per 100 ms of pause-length error.
        public var pauseLength: Float = 0.5
        public var join: Float = 1.0
        /// Per octave of F0 difference across a join.
        public var joinPitch: Float = 4.0
        /// Fixed cost for breaking a recorded run inside a phrase.
        public var splice: Float = 0
        /// Per octave beyond a two-semitone allowance when the cut itself
        /// lacks pitch on one or both sides of a consonant.
        public var bridgePitch: Float = 0
        /// Cost per octave beyond 1.6 times the predicted whole vowel.
        public var longVowel: Float = 0
        /// Cost of splicing inside a vowel where either cut has no pitch.
        public var unvoicedVowelJoin: Float = 0
        public var joinVoicing: Float = 0.5
        /// Join cost multiplier inside obstruents (stops, fricatives,
        /// affricates), where one edge frame of noise says little about the
        /// spectrum the join will splice.
        public var obstruentJoin: Float = 1.0
        /// Weight of the context-frame distance (see `JoinContext`); used
        /// only when the selector has context frames.
        public var joinContext: Float = 0
        /// Scale join distances by the spread of the joined phone's own
        /// edge cepstra rather than all phones': a fricative's tokens vary
        /// little, so a mismatch the ear hears is small on the global scale.
        public var phoneScaledJoin = false
        /// Charged per cut where a voiceless consonant has a pitch: in
        /// LJSpeech under 1% of S cuts do, nearly all alignment errors that
        /// put a vowel's edge inside the consonant (an S at 282 Hz made
        /// "pizza" stress its second syllable).
        public var voicedVoiceless: Float = 0
        /// A fixed charge per join, times how audible a join is in that
        /// phone (`joinAudibility`): nearly free in a stop closure or a
        /// pause, dearest in a stressed vowel or diphthong. Favours whole
        /// stretches of one recording where a seam would be heard.
        public var joinLocation: Float = 0
        /// Charge `joinLocation` only inside stressed vowels and
        /// diphthongs, so the search isn't pushed into cutting consonants,
        /// where place and voicing cues sit.
        public var joinLocationNucleusOnly = false
        /// Charged, like `pitch`, on how far the end of an utterance's
        /// final vowel (`endsUtterance`) rises above the target, beyond
        /// `pitchTolerance`. Edge pitch is read mid-phone, so a unit whose
        /// second half climbs an octave ("days?" at 146 to 256 Hz in a
        /// wh-question) otherwise costs nothing. Statements and
        /// wh-questions only: a yes/no ending keeps its rise.
        public var tailPitch: Float = 0
        /// Charged per octave that the final vowel (`endsUtterance`) falls
        /// less than `tailFallTarget` semitones across the unit's left half.
        /// Statements and wh-questions end on a fall; units whose final
        /// vowel stays flat or drifts up ("bridge?", "out?") sound unfinished.
        /// Yes/no endings are exempt, as for `tailPitch`.
        public var tailFall: Float = 0
        public var tailFallTarget: Float = 2
        /// Charged on a Z or V before a vowel (as in "zee", "vee") by how far
        /// its voice bar falls short of the phone's target: devoiced there,
        /// Z is heard as S and V as B or P. Spelled Z and V were wrong in
        /// over half of random acronyms. Most LJSpeech Z cuts are devoiced (median bar 0.0096, S
        /// 0.0009, top quarter of Z above 0.047).
        public var fricativeVoicing: Float = 0
        public var zVoiceBarTarget: Float = 0.05
        /// The same for V (median bar 0.25, lowest quarter under 0.15);
        /// 0 leaves V uncharged.
        public var vVoiceBarTarget: Float = 0
        /// Preselection prefers units whose edges are typical of their phone.
        public var typicality: Float = 0.3
        /// Per octave that a unit's pitch at a phone's middle strays from the
        /// phrase contour's target there, beyond `pitchTolerance` semitones.
        public var pitch: Float = 4.0
        public var pitchTolerance: Float = 4.0
        /// Aim selection at the intonation model's targets. Off: selection
        /// keeps the binned contour (choosing units by it cost recognition,
        /// 30 errors against 19) and prosody correction applies the model.
        public var modelPitch = false
        /// Tolerance for falling short of a yes/no question's rising
        /// ending. Tighter than `pitchTolerance`: a question that doesn't
        /// rise sounds like a statement.
        public var questionTolerance: Float = 0.0
        /// Semitones of miss charged when a sound that should be voiced has no
        /// measurable pitch at the unit's edge (creak, breath). Without this,
        /// a pitch-less unit escapes the pitch cost: sentence-final creaky
        /// units won every yes/no question ending. At `pitchTolerance` it
        /// costs nothing in statements and only bites on rising endings:
        /// 6 also reshuffled statements and cost 3 words of 231 on the
        /// test set.
        public var unvoicedPitchMiss: Float = 4.0
        /// Additional miss for an unpitched vowel in a yes/no rise.
        public var questionVoicing: Float = 0
        /// Per octave that each half of a unit is longer or shorter than half
        /// the duration model's expected length for that phone, beyond
        /// `durationTolerance` octaves. Phone lengths in the corpus scatter
        /// about 0.64 octaves around the model, so the tolerance is wide.
        public var duration: Float = 1.0
        public var durationTolerance: Float = 0.8
        /// When the phone recorded before (or after) a unit differs from the
        /// one wanted there; half when only the manner class matches.
        /// Coarticulation reaches past the diphone's own two phones.
        public var phoneticContext: Float = 1.0
        /// Share of `phoneticContext` charged when only the manner class matches.
        public var phoneticContextManner: Float = 0.5
        /// Cost of a mismatch in the phone two away on either side (the
        /// recorded phone before `previous`, after `next`), with the same
        /// manner-class discount. 0 turns it off.
        public var outerContext: Float = 0
        public init() {}
    }

    public var database: UnitDatabase
    public var weights = Weights()
    /// Candidates kept per target after preselection.
    public var beam = 40
    /// Cepstra around each unit's cuts, for the context join cost.
    public var joinContext: JoinContext?
    /// Per-dimension standard deviation of edge cepstra, for normalized distance.
    let cepstralScale: [Float]
    /// Mean edge cepstrum per phone.
    let centroids: [[Float]]
    /// Per phone, per dimension standard deviation of its edge cepstra.
    let phoneScales: [[Float]]
    let medianF0: Float
    /// Target pitch by phrase position, learned from this database.
    public let contour: PitchContour
    /// Expected phone lengths, learned from this database.
    public let durations: DurationModel
    /// Per unit, the index of the phone recorded before (after) it, or -1 at
    /// an utterance edge.
    let previousPhones: [Int8]
    /// Per unit, how typical its edges are of their phones (see `typicality`).
    /// Fixed for a database, so computed once rather than per request.
    var typicalityCosts: [Float] = []
    let nextPhones: [Int8]
    /// Per unit, the phone two before (after) it, or -1.
    let previous2Phones: [Int8]
    let next2Phones: [Int8]

    public init(database: UnitDatabase) {
        self.database = database
        let d = JoinFeatures.cepstrumCount
        let phoneCount = Phone.allCases.count
        // Flat accumulators and no per-unit temporaries: this runs over every
        // unit edge (about 1.9 million for LJSpeech) at voice load.
        var sums = [Double](repeating: 0, count: phoneCount * d)
        var counts = [Double](repeating: 0, count: phoneCount)
        var total = [Double](repeating: 0, count: d), squares = total
        var phoneSquares = [Double](repeating: 0, count: phoneCount * d)
        var f0s: [Float] = []
        func accumulate(_ phone: Phone, _ cepstrum: Cepstrum) {
            let base = phone.index * d
            counts[phone.index] += 1
            for k in 0..<d {
                let v = Double(cepstrum[k])
                sums[base + k] += v; total[k] += v; squares[k] += v * v; phoneSquares[base + k] += v * v
            }
        }
        for (i, u) in database.units.enumerated() {
            accumulate(u.left, u.startJoin.cepstrum)
            accumulate(u.right, u.endJoin.cepstrum)
            if i % 7 == 0, let f = u.startJoin.f0 { f0s.append(f) }
        }
        let n = Double(max(1, database.units.count * 2))
        let globalScale = (0..<d).map { k in Float(max((squares[k] / n - pow(total[k] / n, 2)).squareRoot(), 1e-3)) }
        cepstralScale = globalScale
        centroids = (0..<phoneCount).map { p in (0..<d).map { k in Float(sums[p * d + k] / max(counts[p], 1)) } }
        phoneScales = (0..<phoneCount).map { p in
            (0..<d).map { k in
                let n = max(counts[p], 1), mean = sums[p * d + k] / n
                return counts[p] < 2 ? globalScale[k] : Float(max((phoneSquares[p * d + k] / n - mean * mean).squareRoot(), 1e-3))
            }
        }
        f0s.sort()
        medianF0 = f0s.isEmpty ? 200 : f0s[f0s.count / 2]

        let units = database.units
        // Streamed twice rather than held: see CorpusPhones.
        contour = PitchContour(phones: CorpusPhones(units))
        durations = DurationModel(phones: CorpusPhones(units))
        var previous = [Int8](repeating: -1, count: units.count), next = previous
        for i in units.indices.dropLast() where units[i + 1].follows(units[i]) {
            previous[i + 1] = Int8(units[i].left.index)
            next[i] = Int8(units[i + 1].right.index)
        }
        previousPhones = previous
        nextPhones = next
        var previous2 = [Int8](repeating: -1, count: units.count), next2 = previous2
        for i in units.indices.dropLast() where units[i + 1].follows(units[i]) {
            previous2[i + 1] = previous[i]
            next2[i] = next[i + 1]
        }
        previous2Phones = previous2
        next2Phones = next2
        typicalityCosts = units.map { typicality($0) }

    }

    // MARK: Costs

    func cepstralDistance<A: RandomAccessCollection<Float>, B: RandomAccessCollection<Float>>(_ a: A, _ b: B, from first: Int = 1,
                                                                                          scale: [Float]? = nil) -> Float
    where A.Index == Int, B.Index == Int {
        var sum: Float = 0
        let a0 = a.startIndex, b0 = b.startIndex
        let scale = scale ?? cepstralScale
        for k in first..<JoinFeatures.cepstrumCount {
            let diff = (a[a0 + k] - b[b0 + k]) / scale[k]
            sum += diff * diff
        }
        return (sum / Float(JoinFeatures.cepstrumCount - first)).squareRoot()
    }

    /// The phone recorded before unit `i`, or after it: from the corpus
    /// neighbour when one follows on, else nil (utterance edge). Looked up
    /// from tables built at load, because preselection asks for every
    /// candidate of every diphone.
    func recordedPrevious(_ i: Int) -> Phone? { Self.phone(previousPhones[i]) }
    func recordedNext(_ i: Int) -> Phone? { Self.phone(nextPhones[i]) }

    /// `Phone.allCases` builds a new array on every call; these are built once.
    static let phonesByIndex = Phone.allCases
    static let mannerByIndex = Phone.allCases.map(\.manner)
    static func phone(_ code: Int8) -> Phone? { code < 0 ? nil : phonesByIndex[Int(code)] }

    func contextMismatch(_ recorded: Int8, _ wanted: Phone?) -> Float {
        contextMismatch(recorded, wanted, weight: weights.phoneticContext)
    }

    func contextMismatch(_ recorded: Int8, _ wanted: Phone?, weight: Float) -> Float {
        guard let wanted else { return 0 }
        guard recorded >= 0 else { return weight }
        if Int(recorded) == wanted.index { return 0 }
        return Self.mannerByIndex[Int(recorded)] == wanted.manner ? weight * weights.phoneticContextManner : weight
    }

    /// Distance of a unit's pitch from the contour's target, beyond the
    /// tolerance. Unvoiced edges and positions without a target cost nothing.
    func pitchMismatch(_ f0: Float?, _ position: PhrasePosition?, _ phone: Phone) -> Float {
        guard let position, let target = contour.target(position, useModel: weights.modelPitch) else { return 0 }
        let rising = position.question && position.fromEnd < PitchContour.endBins
        guard let f0 else {
            guard Self.expectsVoicing(phone) else { return 0 }
            let tolerance = rising ? weights.questionTolerance : weights.pitchTolerance
            let miss = weights.unvoicedPitchMiss + (rising && phone.isVowel ? weights.questionVoicing : 0)
            return weights.pitch * max(0, miss + (rising ? weights.pitchTolerance : 0) - tolerance) / 12
        }
        let signed = 12 * log2(f0 / target)
        let tolerance = rising && signed < 0 ? weights.questionTolerance : weights.pitchTolerance
        return weights.pitch * max(0, abs(signed) - tolerance) / 12
    }

    /// The last voiced stretch before a unit's pause: the final
    /// `tailFrames` voiced YIN frames in the `tailWindow` seconds before
    /// the boundary. Read from the samples, not the stored epochs: the
    /// epoch tracker drops out on exactly these climbing, breathy endings.
    static let tailWindow = 0.1
    /// Candidates, in beams, whose tails are read.
    static let tailShortlist = 2
    static let tailFrames = 3
    static let tailTracker = YINPitchTracker(configuration: {
        var c = YINPitchTracker.Configuration()
        c.minimumFrequency = 60; c.maximumFrequency = 400
        return c
    }())

    /// Pitch at the end of the unit's left phone, nil when fewer than
    /// `tailFrames` frames there are voiced.
    static func tailF0(_ u: DiphoneUnit, _ database: UnitDatabase) -> Float? {
        let from = max(u.start, u.boundary - Int(tailWindow * database.sampleRate))
        guard from < u.boundary else { return nil }
        let audio = MonoAudio(samples: database.pool.floats(from..<u.boundary), sampleRate: database.sampleRate)
        let voiced = tailTracker.track(audio).compactMap(\.frequency)
        guard voiced.count >= tailFrames else { return nil }
        let last = voiced.suffix(tailFrames).sorted()
        return Float(last[last.count / 2])
    }

    /// Pitch near the start and the end of the unit's left half (median of
    /// `tailFrames` voiced frames each), nil when too little is voiced.
    static func tailSlope(_ u: DiphoneUnit, _ database: UnitDatabase) -> (first: Float, last: Float)? {
        guard u.start < u.boundary else { return nil }
        let audio = MonoAudio(samples: database.pool.floats(u.start..<u.boundary), sampleRate: database.sampleRate)
        let voiced = tailTracker.track(audio).compactMap(\.frequency)
        guard voiced.count >= 2 * tailFrames else { return nil }
        let median = { (v: ArraySlice<Double>) -> Float in let s = v.sorted(); return Float(s[s.count / 2]) }
        return (median(voiced.prefix(tailFrames)), median(voiced.suffix(tailFrames)))
    }

    /// Share of a stretch's energy below `voiceBarHz`, from a two-pole
    /// low-pass. Vocal folds put a "voice bar" there under a voiced
    /// fricative; a devoiced Z, like an S, has almost nothing below it.
    static func voiceBar(_ samples: [Float], sampleRate: Double) -> Float {
        guard samples.count > 1 else { return 0 }
        let a = Float(exp(-2 * Double.pi * voiceBarHz / sampleRate))
        var y1: Float = 0, y2: Float = 0, low: Float = 0, all: Float = 0
        for x in samples {
            y1 = (1 - a) * x + a * y1
            y2 = (1 - a) * y1 + a * y2
            low += y2 * y2; all += x * x
        }
        return all > 0 ? low / all : 0
    }
    static let voiceBarHz = 300.0

    /// voiceBar over the middle half of a unit's left or right half.
    public static func halfVoiceBar(_ u: DiphoneUnit, _ database: UnitDatabase, left: Bool) -> Float {
        let (a, b) = left ? (u.start, u.boundary) : (u.boundary, u.end)
        let q = (b - a) / 4
        guard b - a > 8 else { return 0 }
        return voiceBar(database.pool.floats((a + q)..<(b - q)), sampleRate: database.sampleRate)
    }

    /// The prevocalic Z or V charge; 0 for any other target. The phone spans
    /// two units, so both halves are charged: the one opening (Z, vowel)
    /// and the one closing the unit before it.
    func fricativeCost(_ index: Int32, _ t: DiphoneTarget) -> Float {
        guard weights.fricativeVoicing > 0, Self.needsVoicedFricative(t) else { return 0 }
        let opening = Self.prevocalic.contains(t.left) && t.right.isVowel
        let phone = opening ? t.left : t.right
        let target = phone == .V ? weights.vVoiceBarTarget : weights.zVoiceBarTarget
        guard target > 0 else { return 0 }
        let bar = Self.halfVoiceBar(database.units[Int(index)], database, left: opening)
        return weights.fricativeVoicing * max(0, 1 - bar / target)
    }

    static let prevocalic: Set<Phone> = [.Z, .V]

    static func needsVoicedFricative(_ t: DiphoneTarget) -> Bool {
        (prevocalic.contains(t.left) && t.right.isVowel) || (prevocalic.contains(t.right) && t.next?.isVowel == true)
    }

    /// Both final-vowel costs.
    func tailCost(_ index: Int32, _ position: PhrasePosition?) -> Float {
        tailRise(index, position) + tailFallShortfall(index, position)
    }

    /// How far short of a `tailFallTarget` fall the final vowel ends.
    func tailFallShortfall(_ index: Int32, _ position: PhrasePosition?) -> Float {
        guard weights.tailFall > 0, let position,
              !(position.question && position.fromEnd < PitchContour.endBins),
              let slope = Self.tailSlope(database.units[Int(index)], database) else { return 0 }
        let fall = -12 * log2(slope.last / slope.first)
        return weights.tailFall * max(0, weights.tailFallTarget - fall) / 12
    }

    /// The diphone that carries an utterance's last pitch movement: out of
    /// its final vowel (into the coda, "days" EY-Z) or into the closing
    /// pause ("dinner" ER-sil).
    static func endsUtterance(_ t: DiphoneTarget) -> Bool {
        guard let p = t.leftPosition, p.utteranceFinal, p.finalSyllable, t.left != .sil else { return false }
        return t.left.isVowel || t.right == .sil
    }

    /// How far a unit's tail (`tailF0`) rises above the target, beyond the
    /// tolerance. Falls (into creak, say) cost nothing.
    func tailRise(_ index: Int32, _ position: PhrasePosition?) -> Float {
        guard weights.tailPitch > 0, let position,
              !(position.question && position.fromEnd < PitchContour.endBins),
              let target = contour.target(position, useModel: weights.modelPitch),
              let tail = Self.tailF0(database.units[Int(index)], database) else { return 0 }
        return weights.tailPitch * max(0, 12 * log2(tail / target) - weights.pitchTolerance) / 12
    }

    /// Distance of one half of a unit from half the phone's expected length,
    /// beyond the tolerance. Pauses have their own cost.
    func durationMismatch(_ half: Int, _ phone: Phone, _ stress: Int?, _ position: PhrasePosition?) -> Float {
        guard phone != .sil, half > 0, let position,
              let expected = position.expectedSamples ?? durations.samples(phone, stress: stress, finalSyllable: position.finalSyllable) else { return 0 }
        return weights.duration * max(0, abs(log2(Float(half) / (expected / 2))) - weights.durationTolerance)
    }

    /// Voiceless consonants that stay voiceless in running speech. T (which
    /// flaps, as in "water") and HH (voiced between vowels) are left out.
    static let voiceless: Set<Phone> = [.P, .K, .F, .TH, .S, .SH, .CH]

    /// Sounds that are voiced throughout in running speech.
    static func expectsVoicing(_ phone: Phone) -> Bool {
        switch phone.manner {
        case .vowel, .nasal, .liquid, .glide: true
        default: false
        }
    }

    /// For each selected unit half (pauses excluded), octaves between its
    /// length and half the duration model's expectation.
    public func durationDeviations(_ units: [Int32], _ targets: [DiphoneTarget]) -> [Float] {
        guard units.count == targets.count else { return [] }
        var result: [Float] = []
        for (index, t) in zip(units, targets) {
            let u = database.units[Int(index)]
            for (half, phone, stress, position) in [(u.boundary - u.start, t.left, t.context.leftStress, t.leftPosition),
                                                    (u.end - u.boundary, t.right, t.context.rightStress, t.rightPosition)] {
                guard phone != .sil, half > 0, let position,
                      let expected = position.expectedSamples ?? durations.samples(phone, stress: stress, finalSyllable: position.finalSyllable) else { continue }
                result.append(log2(Float(half) / (expected / 2)))
            }
        }
        return result
    }

    /// Semitones between each selected unit's voiced edges and the contour
    /// target at that phone, for measuring how well a selection follows the
    /// contour. Empty when targets and units don't line up one to one.
    public func pitchDeviations(_ units: [Int32], _ targets: [DiphoneTarget]) -> [Float] {
        guard units.count == targets.count else { return [] }
        var result: [Float] = []
        for (index, t) in zip(units, targets) {
            let u = database.units[Int(index)]
            for (f0, position) in [(u.startJoin.f0, t.leftPosition), (u.endJoin.f0, t.rightPosition)] {
                if let f0, let position, let target = contour.target(position) { result.append(12 * log2(f0 / target)) }
            }
        }
        return result
    }

    func targetCost(_ index: Int32, _ t: DiphoneTarget) -> Float {
        let i = Int(index)
        let u = database.units[i]
        var cost = contextMismatch(previousPhones[i], t.previous) + contextMismatch(nextPhones[i], t.next)
            + pitchMismatch(u.startJoin.f0, t.leftPosition, u.left) + pitchMismatch(u.endJoin.f0, t.rightPosition, u.right)
            + durationMismatch(u.boundary - u.start, t.left, t.context.leftStress, t.leftPosition)
            + durationMismatch(u.end - u.boundary, t.right, t.context.rightStress, t.rightPosition)
        if weights.outerContext > 0 {
            cost += contextMismatch(previous2Phones[i], t.previous2, weight: weights.outerContext) +
                contextMismatch(next2Phones[i], t.next2, weight: weights.outerContext)
        }
        func stress(_ a: Int?, _ b: Int?) {
            guard let a, let b else { return }
            if (a == 1) != (b == 1) { cost += weights.stressClass } else if a != b { cost += weights.stressDigit }
        }
        if Self.voiceless.contains(u.left), u.startJoin.f0 != nil { cost += weights.voicedVoiceless }
        if Self.voiceless.contains(u.right), u.endJoin.f0 != nil { cost += weights.voicedVoiceless }
        stress(u.context.leftStress, t.context.leftStress)
        stress(u.context.rightStress, t.context.rightStress)
        if u.context.wordBoundary != t.context.wordBoundary { cost += weights.wordBoundary }
        if weights.otherWord > 0, database.wordKeys.count == database.units.count * 2 {
            if let w = t.leftWord, database.wordKeys[2 * i] != w { cost += weights.otherWord }
            if let w = t.rightWord, database.wordKeys[2 * i + 1] != w { cost += weights.otherWord }
        }
        if u.context.pauseBefore != t.context.pauseBefore { cost += weights.pauseBefore }
        if u.context.pauseAfter != t.context.pauseAfter { cost += weights.pauseAfter }
        let rate = Float(database.sampleRate)
        if let want = t.leftPauseHalf {
            cost += weights.pauseLength * abs(Float(u.boundary - u.start) / rate - Float(want)) / 0.1
        }
        if let want = t.rightPauseHalf {
            cost += weights.pauseLength * abs(Float(u.end - u.boundary) / rate - Float(want)) / 0.1
        }
        return cost
    }

    func typicality(_ u: DiphoneUnit) -> Float {
        var cost = cepstralDistance(u.startJoin.cepstrum, centroids[u.left.index], from: 0)
            + cepstralDistance(u.endJoin.cepstrum, centroids[u.right.index], from: 0)
        if let f = u.startJoin.f0 { cost += abs(log2(f / medianF0)) }
        if let f = u.endJoin.f0 { cost += abs(log2(f / medianF0)) }
        return cost
    }

    func joinCost(_ ia: Int, _ ib: Int, expectedVowel: Float? = nil) -> Float {
        let a = database.units[ia], b = database.units[ib]
        // The vowel spans two units. Even a seamless recorded run can
        // carry excessive emphasis for the new sentence.
        var timing: Float = 0
        if let expectedVowel, expectedVowel > 0, a.right == b.left {
            let length = Float((a.end - a.boundary) + (b.boundary - b.start))
            let limit = 1.6 * expectedVowel
            if length > limit { timing = weights.longVowel * log2(length / limit) }
        }
        if b.follows(a) { return timing }
        let scale = weights.phoneScaledJoin ? phoneScales[a.right.index] : nil
        var cost = cepstralDistance(a.endJoin.cepstrum, b.startJoin.cepstrum, from: 0, scale: scale)
        if weights.joinContext > 0, let context = joinContext {
            cost += weights.joinContext * 0.5 * (cepstralDistance(context.frame(ia, .endAfter), context.frame(ib, .startAfter), scale: scale)
                                                + cepstralDistance(context.frame(ia, .endBefore), context.frame(ib, .startBefore), scale: scale))
        }
        switch (a.endJoin.f0, b.startJoin.f0) {
        case let (fa?, fb?): cost += weights.joinPitch * abs(log2(fa / fb))
        case (nil, nil): break
        default: cost += weights.joinVoicing
        }
        if a.right != .sil {
            cost += weights.splice
            if a.right.isVowel, a.endJoin.f0 == nil || b.startJoin.f0 == nil {
                cost += weights.unvoicedVowelJoin
            }
            if weights.bridgePitch > 0, !a.right.isVowel,
               a.endJoin.f0 == nil || b.startJoin.f0 == nil,
               let before = a.endJoin.f0 ?? a.startJoin.f0,
               let after = b.startJoin.f0 ?? b.endJoin.f0 {
                cost += weights.bridgePitch * max(0, abs(log2(before / after)) - 2.0 / 12)
            }
        }
        return timing + weights.join * cost * (Self.sonorants.contains(a.right) || a.right.isVowel || a.right == .sil ? 1 : weights.obstruentJoin)
            + weights.joinLocation * (weights.joinLocationNucleusOnly
                ? Self.nucleusAudibility(a.right, stress: a.context.rightStress)
                : Self.joinAudibility(a.right, stress: a.context.rightStress))
    }

    /// `joinAudibility` restricted to the phones where a seam is most
    /// exposed; everything else is free.
    static func nucleusAudibility(_ phone: Phone, stress: Int?) -> Float {
        switch phone {
        case .AY, .AW, .OY, .EY, .OW: joinAudibility(phone, stress: stress)
        case _ where phone.isVowel && stress == 1: joinAudibility(phone, stress: stress)
        default: 0
        }
    }

    /// How audible a join in the middle of `phone` is, relative to an
    /// unstressed vowel (1). Starting values from listening studies of
    /// concatenation (Syrdal 2001; Yi & Glass 1998): closures and pauses
    /// hide a seam, voiceless noise mostly does, voiced continuants and
    /// stressed nuclei expose it.
    static func joinAudibility(_ phone: Phone, stress: Int?) -> Float {
        switch phone {
        case .sil, .P, .T, .K, .B, .D, .G: 0.1
        case .S, .SH, .F, .TH, .HH: 0.3
        case .Z, .ZH, .V, .DH, .CH, .JH: 0.5
        case .M, .N, .NG: 0.6
        case .L, .R, .W, .Y: 2
        case .AY, .AW, .OY, .EY, .OW: 2.5
        default: stress == 1 ? 2 : 1
        }
    }

    static let sonorants: Set<Phone> = [.M, .N, .NG, .L, .R, .W, .Y]

    // MARK: Search

    static let substitutes: [Phone: [Phone]] = [
        .AA: [.AO, .AH], .AO: [.AA, .OW], .AH: [.AA, .ER], .AE: [.EH], .EH: [.AE, .IH], .IH: [.IY, .EH],
        .IY: [.IH], .UH: [.UW, .AH], .UW: [.UH], .ER: [.R, .AH], .EY: [.EH], .OW: [.AO], .OY: [.OW],
        .AW: [.AA], .AY: [.AA], .S: [.Z], .Z: [.S], .SH: [.ZH, .S], .ZH: [.SH, .Z], .DH: [.TH, .D],
        .TH: [.DH, .F], .V: [.F], .F: [.V, .TH], .B: [.P], .P: [.B], .D: [.T], .T: [.D], .G: [.K], .K: [.G],
        .JH: [.CH], .CH: [.JH], .NG: [.N], .M: [.N], .N: [.M], .L: [.R], .R: [.L, .ER], .W: [.UW], .Y: [.IY],
        .HH: [.sil],
    ]

    /// Candidates for one target, falling back to similar phones when the
    /// exact diphone is not in the corpus.
    func rawCandidates(_ t: DiphoneTarget) -> (units: [Int32], diagnostic: SelectionDiagnostic?) {
        let exact = database.candidates(t.left, t.right)
        if !exact.isEmpty { return (exact, nil) }
        let wanted = "\(t.left)-\(t.right)"
        for r in Self.substitutes[t.right] ?? [] {
            let c = database.candidates(t.left, r)
            if !c.isEmpty { return (c, .substitutedDiphone(wanted: wanted, used: "\(t.left)-\(r)")) }
        }
        for l in Self.substitutes[t.left] ?? [] {
            let c = database.candidates(l, t.right)
            if !c.isEmpty { return (c, .substitutedDiphone(wanted: wanted, used: "\(l)-\(t.right)")) }
        }
        for l in Self.substitutes[t.left] ?? [] {
            for r in Self.substitutes[t.right] ?? [] {
                let c = database.candidates(l, r)
                if !c.isEmpty { return (c, .substitutedDiphone(wanted: wanted, used: "\(l)-\(r)")) }
            }
        }
        return ([], .missingDiphone(wanted))
    }

    public struct Selection: Sendable {
        public var units: [Int32]
        public var cost: Float
        public var diagnostics: [SelectionDiagnostic]
    }

    public func select(_ targets: [DiphoneTarget]) -> Selection {
        var diagnostics: [SelectionDiagnostic] = []
        var lists: [[Int32]] = []
        var vowelLengths: [Float?] = []
        var targetCosts: [[Float]] = []
        var previous: [Int32] = []
        for t in targets {
            let (raw, diagnostic) = rawCandidates(t)
            if let diagnostic { diagnostics.append(diagnostic) }
            guard !raw.isEmpty else { continue }   // missing: reported, skipped
            var scored = raw.map { i in (i, targetCost(i, t) + weights.typicality * typicalityCosts[Int(i)]) }
            scored.sort { $0.1 != $1.1 ? $0.1 < $1.1 : $0.0 < $1.0 }
            // Tail pitch needs the samples, so it is read only for the
            // leading candidates of the utterance's final diphone.
            var tails: [Int32: Float] = [:]
            let tailed = ((weights.tailPitch > 0 || weights.tailFall > 0) && Self.endsUtterance(t))
                || (weights.fricativeVoicing > 0 && Self.needsVoicedFricative(t))
            let ends = Self.endsUtterance(t)
            let audioCost = { (i: Int32) in (ends ? self.tailCost(i, t.leftPosition) : 0) + self.fricativeCost(i, t) }
            if tailed {
                scored = scored.prefix(Self.tailShortlist * beam).map { c in
                    let rise = audioCost(c.0)
                    tails[c.0] = rise
                    return (c.0, c.1 + rise)
                }
                scored.sort { $0.1 != $1.1 ? $0.1 < $1.1 : $0.0 < $1.0 }
            }
            var chosen = scored.prefix(beam).map(\.0)
            // Keep the corpus successors of the previous step's candidates, so
            // natural continuations stay available.
            var seen = Set(chosen)
            for p in previous {
                let next = Int(p) + 1
                guard next < database.units.count else { continue }
                let n = database.units[next]
                if n.follows(database.units[Int(p)]) && raw.contains(Int32(next)) && !seen.contains(Int32(next)) {
                    chosen.append(Int32(next)); seen.insert(Int32(next))
                }
            }
            lists.append(chosen)
            // Align with retained lists, including when a target was skipped.
            if weights.longVowel > 0, t.left.isVowel, let position = t.leftPosition, !position.finalSyllable {
                vowelLengths.append(position.expectedSamples)
            } else {
                vowelLengths.append(nil)
            }
            // Corpus successors added past the shortlist pay their tail too.
            targetCosts.append(chosen.map { i in
                targetCost(i, t) + (tails[i] ?? (tailed ? audioCost(i) : 0))
            })
            previous = chosen
        }
        guard !lists.isEmpty else { return Selection(units: [], cost: 0, diagnostics: diagnostics) }

        var score = targetCosts[0]
        var back: [[Int]] = [Array(repeating: -1, count: lists[0].count)]
        for step in 1..<lists.count {
            var next = [Float](repeating: .infinity, count: lists[step].count)
            var from = [Int](repeating: 0, count: lists[step].count)
            for (j, b) in lists[step].enumerated() {
                for (i, a) in lists[step - 1].enumerated() {
                    let s = score[i] + joinCost(Int(a), Int(b), expectedVowel: vowelLengths[step])
                    if s < next[j] { next[j] = s; from[j] = i }
                }
                next[j] += targetCosts[step][j]
            }
            score = next
            back.append(from)
        }
        var best = 0
        for j in score.indices where score[j] < score[best] { best = j }
        var path = [Int32](repeating: 0, count: lists.count)
        var j = best
        for step in stride(from: lists.count - 1, through: 0, by: -1) {
            path[step] = lists[step][j]
            j = back[step][j]
        }
        return Selection(units: path, cost: score[best], diagnostics: diagnostics)
    }
}
