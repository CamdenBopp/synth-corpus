import Foundation
import SynthDSP
import SynthText

/// A phone as the aligner placed it, in feature frames (end-exclusive).
public struct AlignedSegment: Sendable, Equatable {
    public var phone: StressedPhone
    public var word: Int?
    public var start: Int
    public var state1: Int
    public var state2: Int
    public var end: Int

    public init(phone: StressedPhone, word: Int?, start: Int, state1: Int, state2: Int, end: Int) {
        self.phone = phone; self.word = word; self.start = start; self.state1 = state1; self.state2 = state2; self.end = end
    }
}

public struct AlignedUtterance: Sendable {
    public var id: String
    public var segments: [AlignedSegment]
    public init(id: String, segments: [AlignedSegment]) { self.id = id; self.segments = segments }

    /// Parses `alignments.tsv` as written by `voicebuild align`, keeping
    /// utterance order. Malformed lines are returned, not dropped.
    public static func parse(_ text: String) -> (utterances: [AlignedUtterance], badLines: [Int]) {
        var utterances: [AlignedUtterance] = []
        var bad: [Int] = []
        var lineNumber = 0
        for line in text.split(separator: "\n") {
            lineNumber += 1
            if line.hasPrefix("#") { continue }
            let f = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard f.count == 8, let phone = StressedPhone(arpabet: f[3]),
                  let s = Int(f[4]), let s1 = Int(f[5]), let s2 = Int(f[6]), let e = Int(f[7]) else { bad.append(lineNumber); continue }
            let segment = AlignedSegment(phone: phone, word: Int(f[1]), start: s, state1: s1, state2: s2, end: e)
            if utterances.last?.id != String(f[0]) { utterances.append(AlignedUtterance(id: String(f[0]), segments: [])) }
            utterances[utterances.count - 1].segments.append(segment)
        }
        return (utterances, bad)
    }
}

/// Turns one aligned utterance and its audio into diphone units.
public struct VoiceBuilder: Sendable {
    public var hop: Int
    public var extractor: MFCCExtractor
    /// How F0 is measured at unit edges. REAPER (Talkin's epoch tracker,
    /// ported in SynthDSP) measures LJSpeech more accurately: YIN disagrees
    /// with it on voicing in about 10% of frames and is off by more than 20%
    /// in 4.5%. YIN stays the default because the selection weights were
    /// tuned on YIN's measurements, and a REAPER voice scored worse (see
    /// docs/direction.md, 2026-12-07).
    public enum PitchTracking: Sendable { case yin(YINPitchTracker), reaper(EpochTracker) }
    public var pitch = PitchTracking.yin(YINPitchTracker())
    /// F0 at a cut is the median of voiced tracker frames within this distance.
    public var pitchWindowSeconds = 0.010

    public init(extractor: MFCCExtractor) {
        self.extractor = extractor
        self.hop = extractor.configuration.hop
    }

    /// Sample where a segment is cut: the middle of its middle HMM state, the
    /// steadiest part of the phone. Pauses are cut at their midpoint.
    func cutSample(_ s: AlignedSegment) -> Int {
        let frame: Double = s.phone.phone == .sil
            ? Double(s.start + s.end) / 2
            : Double(s.state1 + s.state2) / 2
        return Int((frame * Double(hop)).rounded())
    }

    /// Boundary between segment i and i+1: half a hop before the first frame
    /// of the next segment (frames are centred on multiples of the hop).
    func boundarySample(_ nextStart: Int) -> Int { max(0, nextStart * hop - hop / 2) }

    public func units(for utterance: AlignedUtterance, audio: MonoAudio, utteranceIndex: Int32, poolOffset: Int) -> [DiphoneUnit] {
        let segments = utterance.segments
        guard segments.count >= 2 else { return [] }
        let features = extractor.features(audio)
        let dimension = extractor.configuration.featureCount
        let frames = features.count / dimension
        let track: [YINPitchTracker.Frame] = switch pitch {
        case .yin(let tracker): tracker.track(audio)
        case .reaper(let tracker): tracker.track(audio).frames
        }

        func join(at sample: Int) -> JoinFeatures {
            let frame = min(max(0, Int((Double(sample) / Double(hop)).rounded())), max(frames - 1, 0))
            let cepstrum = Array(features[(frame * dimension)..<(frame * dimension + JoinFeatures.cepstrumCount)])
            let time = Double(sample) / audio.sampleRate
            let nearby = track.filter { abs($0.time - time) <= pitchWindowSeconds }
            let voiced = nearby.compactMap(\.frequency).sorted()
            let f0: Float? = voiced.count * 2 > nearby.count && !voiced.isEmpty ? Float(voiced[voiced.count / 2]) : nil
            return JoinFeatures(cepstrum: cepstrum, f0: f0)
        }

        let cuts = segments.map { min(cutSample($0), audio.samples.count) }
        let joins = cuts.map(join(at:))
        var units: [DiphoneUnit] = []
        for i in 0..<(segments.count - 1) {
            let a = segments[i], b = segments[i + 1]
            guard cuts[i + 1] > cuts[i] else { continue }
            let context = UnitContext(
                leftStress: a.phone.stress, rightStress: b.phone.stress,
                wordBoundary: a.word != b.word,
                pauseBefore: i == 0 || segments[i - 1].phone.phone == .sil,
                pauseAfter: i + 2 >= segments.count || segments[i + 2].phone.phone == .sil)
            let boundary = min(max(boundarySample(b.start), cuts[i]), cuts[i + 1])
            units.append(DiphoneUnit(left: a.phone.phone, right: b.phone.phone, context: context,
                              start: poolOffset + cuts[i], end: poolOffset + cuts[i + 1], boundary: poolOffset + boundary,
                              startJoin: joins[i], endJoin: joins[i + 1],
                              utterance: utteranceIndex, position: Int32(i)))
        }
        return units
    }
}
