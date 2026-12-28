import Foundation
import SynthText

/// Alternative cuts of the same recordings. Unit indices have identical
/// meanings across tables. No extra PCM pool or waveform processing.
struct HybridTiming: Sendable {
    let early: UnitSelector
    let onsets: UnitTable

    enum LoadError: Error { case mismatchedUnits }

    init(directory: URL, original: UnitDatabase) throws {
        func table(_ name: String) throws -> UnitTable {
            let db = try VoiceFile.read(units: directory.appending(path: name), pool: original.pool)
            guard db.sampleRate == original.sampleRate, db.units.count == original.units.count else {
                throw LoadError.mismatchedUnits
            }
            for i in db.units.indices {
                let a = original.units[i], b = db.units[i]
                guard a.utterance == b.utterance, a.position == b.position,
                      a.left == b.left, a.right == b.right else { throw LoadError.mismatchedUnits }
            }
            return db.units
        }
        var db = original
        db.units = try table("early.bin")
        early = UnitSelector(database: db)
        onsets = try table("onsets.bin")
    }
}

extension Synthesizer {
    public enum TimingChoice: String, Sendable { case original, early, onsets }

    /// Returns false without changing settings for an ordinary voice bundle.
    @discardableResult
    public mutating func useHybridSettings() -> Bool {
        guard hybridTiming != nil else { return false }
        useConnectedSettings()
        hybridEnabled = true
        return true
    }

    /// Use the same timing table for selection, audio and diagnostics.
    public func selector(for choice: TimingChoice) -> UnitSelector {
        guard let hybridTiming else { return selector }
        var copy = selector
        switch choice {
        case .original: break
        case .onsets:
            // Only the boundary moved. Preserve the original join statistics.
            copy.database.units = hybridTiming.onsets
        case .early:
            copy = hybridTiming.early
            copy.weights = selector.weights
            copy.beam = selector.beam
            copy.unitPenalty = selector.unitPenalty
        }
        if dryEnabled, let dryPool { copy.database.pool = dryPool }
        return copy
    }

    static func preferredTiming(_ phones: [TargetPhone], hasMinorBreak: Bool, earlyHiatus: Bool = false) -> TimingChoice {
        if phones.contains(where: { $0.position?.question == true }) { return .early }
        if hasMinorBreak { return .onsets }
        if earlyHiatus { return .early }
        // Keep the longer original transitions across stressed vowel hiatus.
        if zip(phones, phones.dropFirst()).contains(where: { a, b in
            a.word != b.word && a.phone.isVowel && a.stress == 1 && b.phone.isVowel && b.stress == 0
        }) { return .original }
        return .early
    }

    /// A high recorded pitch well above the falling target in the terminal
    /// zone can turn a statement into a question, even on the onset glide.
    static func terminalExcess(_ selection: UnitSelector.Selection, phones: [TargetPhone],
                               using source: UnitSelector) -> Float {
        guard selection.diagnostics.isEmpty, selection.units.count + 1 == phones.count else { return 0 }
        var excess: Float = 0
        for j in phones.indices.suffix(PitchContour.endBins + 1) where j > 0 {
            guard let p = phones[j].position, p.utteranceFinal, !p.question,
                  let target = source.contour.target(p, useModel: source.weights.modelPitch),
                  let hz = source.database.units[Int(selection.units[j-1])].endJoin.f0 else { continue }
            excess = max(excess, hz - max(source.medianF0 * 1.15, target * 1.4))
        }
        return excess
    }
}
