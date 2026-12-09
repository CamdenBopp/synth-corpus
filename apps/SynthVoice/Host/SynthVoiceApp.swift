import SwiftUI

/// Host app. Launching it once registers the embedded speech extension; the
/// voice then appears in Spoken Content, VoiceOver and `say -v ?`.
@main
struct SynthVoiceApp: App {
    var body: some Scene {
        WindowGroup {
            VStack(alignment: .leading, spacing: 12) {
                Text("Synth Voice").font(.title)
                Text("This app installs the Synth unit-selection voice. Choose it in System Settings, Accessibility, Spoken Content.")
            }
            .padding()
            .frame(minWidth: 360)
        }
    }
}
