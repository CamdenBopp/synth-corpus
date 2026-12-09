import Foundation
import SynthText

/// Where a phone sits in its phrase, for choosing its target pitch.
public struct PhrasePosition: Sendable, Equatable {
    /// Phones before this one in the phrase.
    public var fromStart: Int
    /// Phones after this one in the phrase.
    public var fromEnd: Int
    /// The last phrase before the end of the utterance (where a statement
    /// falls to the bottom of the range).
    public var utteranceFinal: Bool
    /// A yes/no question: its ending rises. Wh-questions fall like
    /// statements, so the synthesizer leaves this false for them.
    public var question: Bool
    /// Primary-stressed vowel: where pitch accents land.
    public var stressed: Bool
    /// In the phrase's last syllable (from its last vowel on), where speech
    /// slows down before a boundary.
    public var finalSyllable: Bool
    /// A pitch target from the intonation model, in Hz. When set it replaces
    /// the binned contour's target.
    public var modelHz: Float?
    /// Expected length in samples from the duration predictor. When set it
    /// replaces the duration model's per-phone median.
    public var expectedSamples: Float?

    public init(fromStart: Int, fromEnd: Int, utteranceFinal: Bool, question: Bool = false, stressed: Bool,
                finalSyllable: Bool = false) {
        self.fromStart = fromStart; self.fromEnd = fromEnd
        self.utteranceFinal = utteranceFinal; self.question = question; self.stressed = stressed
        self.finalSyllable = finalSyllable
    }
}

/// A phrase intonation contour learned from the corpus: the median pitch of
/// the speaker's phones, by where they sit in their phrase.
///
/// Positions are binned: the last four phones of a phrase one by one (the
/// final fall), the rest in five equal slices of the phrase (declination),
/// each split by utterance-final phrase and by primary-stressed vowel.
public struct PitchContour: Sendable {
    public static let endBins = 4
    public static let slices = 5
    static let binCount = (endBins + slices) * 4

    /// Median F0 in Hz per bin; 0 where the corpus has no voiced example.
    public let targets: [Float]

    static func bin(_ p: PhrasePosition) -> Int {
        let place = p.fromEnd < endBins ? p.fromEnd
            : endBins + min(slices - 1, p.fromStart * slices / max(1, p.fromStart + p.fromEnd + 1))
        return place * 4 + (p.utteranceFinal ? 2 : 0) + (p.stressed ? 1 : 0)
    }

    /// Rise over a yes/no question's last four phones, in semitones above
    /// the late-phrase level, last phone first. LJSpeech has 40 questions
    /// in 13,100 clips, too few to learn this, so it is a rule, shaped after
    /// whackintalk's eased question terminal. The targets overshoot on
    /// purpose: units land short of them, and an octave target gives a
    /// measured median rise of +5.9 semitones at the ending (a +6.4 target
    /// gave only +1.7).
    static let questionRiseSemitones: [Float] = [12.0, 8.0, 4.0, 1.5]

    /// Target pitch in Hz, or nil where the corpus has no voiced example.
    /// `riseScale` scales a question's rise (1 is the selection rule).
    /// `useModel: false` ignores an intonation-model target.
    public func target(_ p: PhrasePosition, riseScale: Float = 1, useModel: Bool = true) -> Float? {
        if useModel, let model = p.modelHz { return model }
        if p.question && p.fromEnd < Self.endBins {
            // Rise from the statement level just before the terminal zone,
            // a bin every phrase of four or more phones fills.
            var level = p
            level.question = false
            level.fromEnd = Self.endBins - 1
            level.stressed = false
            guard let base = target(level) else { return nil }
            return base * pow(2, riseScale * Self.questionRiseSemitones[p.fromEnd] / 12)
        }
        let t = targets[Self.bin(p)]
        return t > 0 ? t : nil
    }

    /// One voiced corpus phone: its position and measured F0.
    public struct Observation: Sendable {
        public var utterance: Int32
        public var position: PhrasePosition
        public var f0: Float
    }

    /// Every corpus phone with a measured F0 at its middle, with its phrase
    /// position.
    public static func observations(_ units: [DiphoneUnit]) -> [Observation] { observations(UnitTable(units)) }

    public static func observations(_ units: UnitTable) -> [Observation] {
        CorpusPhone.all(units).compactMap { p in
            p.f0.map { Observation(utterance: p.utterance, position: p.position, f0: $0) }
        }
    }

    /// Learns the contour from the database's phones, optionally only from
    /// utterances `include` accepts (for held-out validation).
    public init(units: [DiphoneUnit], include: (Int32) -> Bool = { _ in true }) { self.init(units: UnitTable(units), include: include) }

    public init(units: UnitTable, include: (Int32) -> Bool = { _ in true }) {
        self.init(phones: CorpusPhones(units), include: include)
    }

    public init<S: Sequence>(phones: S, include: (Int32) -> Bool = { _ in true }) where S.Element == CorpusPhone {
        var values = [[Float]](repeating: [], count: Self.binCount)
        for p in phones where include(p.utterance) {
            guard let f0 = p.f0 else { continue }
            values[Self.bin(p.position)].append(f0)
        }
        targets = values.map { v in v.isEmpty ? 0 : v.sorted()[v.count / 2] }
    }
}

/// A phone as spoken in the corpus: identity, stress, phrase position, and
/// what was measured. Phones come from each utterance's chain of adjacent
/// units; silences split phrases.
public struct CorpusPhone: Sendable {
    public var utterance: Int32
    public var phone: Phone
    public var stress: Int?
    public var position: PhrasePosition
    /// F0 at the phone's middle (where units are cut), if voiced there.
    public var f0: Float?
    /// Length in samples, when both neighbouring units are in the chain.
    public var samples: Int?

    public static func all(_ units: [DiphoneUnit]) -> [CorpusPhone] { Array(CorpusPhones(UnitTable(units))) }
    public static func all(_ units: UnitTable) -> [CorpusPhone] { Array(CorpusPhones(units)) }

    /// The phones of one chain of corpus-adjacent units starting at `start`,
    /// and where the next chain starts.
    static func chain(_ units: UnitTable, from start: Int) -> (phones: [CorpusPhone], next: Int) {
        var end = start + 1
        while end < units.count && units[end].follows(units[end - 1]) { end += 1 }
        // Phone k of the chain is unit (start + k)'s left phone; the last
        // is the final unit's right phone. Its F0 is the start-edge F0 of
        // the unit it begins. Its length spans the end half of the unit
        // before it plus the start half of its own unit.
        var phones: [(phone: Phone, stress: Int?, f0: Float?, samples: Int?)] = []
        for k in start..<end {
            let u = units[k]
            let samples = k > start ? (units[k - 1].end - units[k - 1].boundary) + (u.boundary - u.start) : nil
            phones.append((u.left, u.context.leftStress, u.startJoin.f0, samples))
        }
        let last = units[end - 1]
        phones.append((last.right, last.context.rightStress, last.endJoin.f0, nil))
        var runs: [Range<Int>] = []
        var i = 0
        while i < phones.count {
            while i < phones.count && phones[i].phone == .sil { i += 1 }
            let s = i
            while i < phones.count && phones[i].phone != .sil { i += 1 }
            if s < i { runs.append(s..<i) }
        }
        var result: [CorpusPhone] = []
        for (r, run) in runs.enumerated() {
            let lastVowel = run.last { phones[$0].phone.isVowel } ?? run.lowerBound
            for j in run {
                let position = PhrasePosition(fromStart: j - run.lowerBound, fromEnd: run.upperBound - 1 - j,
                                              utteranceFinal: r == runs.count - 1,
                                              stressed: phones[j].phone.isVowel && phones[j].stress == 1,
                                              finalSyllable: j >= lastVowel)
                result.append(CorpusPhone(utterance: last.utterance, phone: phones[j].phone, stress: phones[j].stress,
                                          position: position, f0: phones[j].f0, samples: phones[j].samples))
            }
        }
        return (result, end)
    }
}

/// Every corpus phone, one chain at a time. Holding them all at once took
/// about 90 MB at voice load, most of the iPhone extension's budget.
public struct CorpusPhones: Sequence, Sendable {
    let units: UnitTable
    public init(_ units: UnitTable) { self.units = units }
    public init(_ units: [DiphoneUnit]) { self.units = UnitTable(units) }

    public struct Iterator: IteratorProtocol {
        let units: UnitTable
        var chainStart = 0
        var buffer: [CorpusPhone] = []
        var index = 0

        public mutating func next() -> CorpusPhone? {
            while index == buffer.count {
                guard chainStart < units.count else { return nil }
                (buffer, chainStart) = CorpusPhone.chain(units, from: chainStart)
                index = 0
            }
            defer { index += 1 }
            return buffer[index]
        }
    }

    public func makeIterator() -> Iterator { Iterator(units: units) }
}
