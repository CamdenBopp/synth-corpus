import AudioToolbox
import CoreAudioKit
import Foundation

/// Principal class: the factory the system calls to create the audio unit.
///
/// A plain NSObject, not an AUViewController. The extension host creates
/// the principal class on a background queue, and AUViewController is
/// main-actor isolated, so Swift 6's isolation check traps on init. A speech
/// voice has no UI, so it needs no view controller.
public final class AudioUnitFactory: NSObject, AUAudioUnitFactory {
    public func beginRequest(with context: NSExtensionContext) {}

    public func createAudioUnit(with componentDescription: AudioComponentDescription) throws -> AUAudioUnit {
        try SynthAudioUnit(componentDescription: componentDescription, options: [])
    }
}
