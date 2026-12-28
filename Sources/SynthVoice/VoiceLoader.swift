import Foundation
import SynthText

/// Loads a synthesizer from its three files. The unit database (with the
/// selector's statistics), the lexicon and the letter-to-sound model do not
/// depend on each other, so they load on separate threads; load time is the
/// slowest of the three rather than their sum.
public enum VoiceLoader {
    public struct Timing: Sendable {
        public var units: Duration, lexicon: Duration, letterToSound: Duration, total: Duration
    }

    public static func load(voice: URL, lexicon lexiconURL: URL, letterToSound ltsURL: URL) throws -> (Synthesizer, Timing) {
        let clock = ContinuousClock(), start = clock.now
        let results = Results()
        DispatchQueue.concurrentPerform(iterations: 3) { job in
            let begun = clock.now
            do {
                switch job {
                case 0:
                    var selector = UnitSelector(database: try VoiceFile.load(directory: voice))
                    let profile = voice.appending(path: "selection.bin")
                    if FileManager.default.fileExists(atPath: profile.path) {
                        selector.selectionProfile = try SelectionProfile(data: Data(contentsOf: profile),
                                                                         database: selector.database)
                    }
                    results.set { $0.selector = selector; $0.units = clock.now - begun }
                case 1:
                    let lexicon = try Lexicon(contentsOf: lexiconURL)
                    results.set { $0.lexicon = lexicon; $0.lexiconTime = clock.now - begun }
                default:
                    let lts = try PropertyListDecoder().decode(LetterToSound.self, from: Data(contentsOf: ltsURL))
                    results.set { $0.lts = lts; $0.ltsTime = clock.now - begun }
                }
            } catch {
                results.set { $0.error = $0.error ?? error }
            }
        }
        let r = results.value
        if let error = r.error { throw error }
        guard let selector = r.selector, let lexicon = r.lexicon, let lts = r.lts else { throw LoadError.incomplete }
        var synthesizer = Synthesizer(selector: selector, phonemizer: Phonemizer(lexicon: lexicon, letterToSound: lts))
        if FileManager.default.fileExists(atPath: voice.appending(path: "early.bin").path) {
            synthesizer.hybridTiming = try HybridTiming(directory: voice, original: selector.database)
            // Optional and mapped only. Missing or truncated audio must not
            // stop earlier presets from opening the original bundle.
            let dry = voice.appending(path: "dry.pcm")
            if let bytes = try? dry.resourceValues(forKeys: [.fileSizeKey]).fileSize,
               bytes == selector.database.pool.count * 2 {
                synthesizer.dryPool = try? PCMPool(mappedFrom: dry)
            }
        }
        // Optional: a learned intonation model beside the units (off until enabled).
        let intonationURL = voice.appending(path: "intonation.plist")
        if FileManager.default.fileExists(atPath: intonationURL.path) {
            synthesizer.intonation = try PropertyListDecoder().decode(IntonationModel.self, from: Data(contentsOf: intonationURL))
        }
        let durationURL = voice.appending(path: "durations.plist")
        if FileManager.default.fileExists(atPath: durationURL.path) {
            synthesizer.durationPredictor = try PropertyListDecoder().decode(DurationPredictor.self, from: Data(contentsOf: durationURL))
        }
        let breaksURL = voice.appending(path: "breaks.plist")
        if FileManager.default.fileExists(atPath: breaksURL.path) {
            synthesizer.phraseBreaks = try PropertyListDecoder().decode(PhraseBreakModel.self, from: Data(contentsOf: breaksURL))
        }
        return (synthesizer, Timing(units: r.units, lexicon: r.lexiconTime, letterToSound: r.ltsTime, total: clock.now - start))
    }

    public enum LoadError: Error { case incomplete }

    private struct Parts {
        var selector: UnitSelector?, lexicon: Lexicon?, lts: LetterToSound?, error: (any Error)?
        var units = Duration.zero, lexiconTime = Duration.zero, ltsTime = Duration.zero
    }

    private final class Results: @unchecked Sendable {
        private let lock = NSLock()
        private var parts = Parts()
        func set(_ update: (inout Parts) -> Void) { lock.withLock { update(&parts) } }
        var value: Parts { lock.withLock { parts } }
    }
}
