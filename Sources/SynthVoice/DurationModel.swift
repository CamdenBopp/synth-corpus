import Foundation
import SynthText

/// Typical phone lengths learned from the corpus: the median length of each
/// phone by stress (unstressed, primary, secondary; consonants have none)
/// and by whether it sits in its phrase's final syllable, where speech
/// slows before a boundary. Bins with too few examples back off to the
/// phone's stress-only, then overall, median.
public struct DurationModel: Sendable {
    /// Fewest examples a bin needs before its median is trusted.
    static let minimumExamples = 20

    /// Median length in samples, keyed by `key`; 0 where too sparse.
    let full: [Float]
    let byStress: [Float]
    let byPhone: [Float]

    static func stressSlot(_ stress: Int?) -> Int { stress.map { min(max($0, 0), 2) + 1 } ?? 0 }
    static func key(_ phone: Phone, _ stress: Int?, _ final: Bool) -> Int { (phone.index * 4 + stressSlot(stress)) * 2 + (final ? 1 : 0) }
    static func stressKey(_ phone: Phone, _ stress: Int?) -> Int { phone.index * 4 + stressSlot(stress) }

    public init<S: Sequence>(phones: S, include: (Int32) -> Bool = { _ in true }) where S.Element == CorpusPhone {
        let count = Phone.allCases.count
        var full = [[Float]](repeating: [], count: count * 8)
        var byStress = [[Float]](repeating: [], count: count * 4)
        var byPhone = [[Float]](repeating: [], count: count)
        for p in phones where include(p.utterance) {
            guard let samples = p.samples, samples > 0 else { continue }
            let v = Float(samples)
            full[Self.key(p.phone, p.stress, p.position.finalSyllable)].append(v)
            byStress[Self.stressKey(p.phone, p.stress)].append(v)
            byPhone[p.phone.index].append(v)
        }
        func median(_ v: [Float]) -> Float { v.count < Self.minimumExamples ? 0 : v.sorted()[v.count / 2] }
        self.full = full.map(median)
        self.byStress = byStress.map(median)
        self.byPhone = byPhone.map(median)
    }

    /// Expected length in samples, or nil for a phone the corpus lacks.
    public func samples(_ phone: Phone, stress: Int?, finalSyllable: Bool) -> Float? {
        for v in [full[Self.key(phone, stress, finalSyllable)], byStress[Self.stressKey(phone, stress)], byPhone[phone.index]] where v > 0 {
            return v
        }
        return nil
    }

    /// The baseline the model must beat: one median per phone.
    public func phoneOnly(_ phone: Phone) -> Float? { byPhone[phone.index] > 0 ? byPhone[phone.index] : nil }
}
