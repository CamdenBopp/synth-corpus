import AVFoundation

/// iOS registers a speech extension's voices only after the extension
/// process has run once, so the host app instantiates the audio unit out
/// of process at launch. Retries: the component can take a moment to
/// appear after install.
enum ExtensionActivator {
    struct Result: Sendable {
        var componentsFound: Int
        var succeeded: Bool
        var lastError: String?
        var attempts: Int
    }

    static let description = AudioComponentDescription(
        componentType: fourCharCode("ausp"), componentSubType: fourCharCode("LjUs"),
        componentManufacturer: fourCharCode("Snth"), componentFlags: 0, componentFlagsMask: 0)
    static let attempts = 5
    static let retryDelay: Duration = .milliseconds(500)

    static func fourCharCode(_ s: String) -> FourCharCode {
        s.unicodeScalars.reduce(0) { ($0 << 8) + FourCharCode($1.value) }
    }

    static func activate() async -> Result {
        var found = 0
        var lastError: String?
        for attempt in 1...attempts {
            found = AVAudioUnitComponentManager.shared().components(matching: description).count
            // The component manager can hide a freshly installed speech
            // unit, so instantiate by description: AudioComponentFindNext
            // matches it exactly even when a wildcard search skips it.
            do {
                _ = try await AVAudioUnit.instantiate(with: description, options: [.loadOutOfProcess])
                return Result(componentsFound: found, succeeded: true, lastError: nil, attempts: attempt)
            } catch {
                lastError = "\(error)"
            }
            if attempt < attempts { try? await Task.sleep(for: retryDelay) }
        }
        return Result(componentsFound: found, succeeded: false, lastError: lastError, attempts: attempts)
    }
}
