import AVFoundation
import SwiftUI

/// Host app for the iPhone. Installing and opening it once registers the
/// embedded speech extension, so Synth Corpus appears under Settings,
/// Accessibility, Spoken Content, and in VoiceOver's speech settings.
@main
struct SynthVoiceiOSApp: App {
    var body: some Scene {
        WindowGroup { ContentView() }
    }
}

struct ContentView: View {
    @State private var text = "The committee that reviewed the budget last spring decided to postpone the new library."
    @State private var status: String?
    @State private var registration = "Registering the voice…"
    private let speaker = Speaker()

    var body: some View {
        NavigationStack {
            Form {
                Section("Status") {
                    Text(registration)
                }
                Section {
                    Text("Choose Synth Corpus in Settings, Accessibility, Spoken Content, Voices, English. For VoiceOver: Accessibility, VoiceOver, Speech, Voice.")
                }
                Section("Try it") {
                    TextField("Text to speak", text: $text, axis: .vertical)
                    Button("Speak with Synth Corpus") { status = speaker.speak(text) }
                    if let status { Text(status) }
                }
            }
            .navigationTitle("Synth Corpus")
        }
        .task {
            let result = await ExtensionActivator.activate()
            AVSpeechSynthesisProviderVoice.updateSpeechVoices()
            let registered = Speaker.voice() != nil
            registration = registered
                ? "Synth Corpus is registered with iOS."
                : result.succeeded
                    ? "The voice extension started, but iOS hasn't listed the voice yet. Reopen the app in a moment."
                    : "The voice extension didn't start: \(result.lastError ?? "no matching component found")."
            Self.writeStatus(result, registered: registered)
            if ProcessInfo.processInfo.arguments.contains(SelfTest.argument) {
                SelfTest.run(ProcessInfo.processInfo.arguments.contains(SelfTest.longArgument) ? SelfTest.paragraph : SelfTest.sentence)
            }
        }
    }

    /// Leaves the registration result in Documents/status.txt so it can be
    /// read off the device over USB.
    static func writeStatus(_ r: ExtensionActivator.Result, registered: Bool) {
        let ours = AVSpeechSynthesisVoice.speechVoices().filter { $0.identifier.hasPrefix("CamdenBopp.") }.map(\.identifier)
        let any = AudioComponentDescription(componentType: ExtensionActivator.fourCharCode("ausp"), componentSubType: 0,
                                            componentManufacturer: 0, componentFlags: 0, componentFlagsMask: 0)
        let speech = AVAudioUnitComponentManager.shared().components(matching: any).map { "\($0.manufacturerName): \($0.name)" }
        let text = "time \(Date())\nall speech units \(speech)\ncomponents \(r.componentsFound)\nactivated \(r.succeeded) after \(r.attempts)\nerror \(r.lastError ?? "none")\nregistered \(registered)\nvoices \(ours)\n"
        guard let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?.appending(path: "status.txt") else { return }
        try? text.write(to: url, atomically: true, encoding: .utf8)
    }
}

/// Speaks with the extension's voice when the system lists it; says so
/// when it does not, rather than falling back to another voice.
final class Speaker {
    private let synthesizer = AVSpeechSynthesizer()
    static let voiceIdentifier = "CamdenBopp.SynthVoice.lj-unitselection"

    /// iOS lists an extension's voice under the extension's bundle
    /// identifier followed by the voice's own, so match the end.
    static func voice() -> AVSpeechSynthesisVoice? {
        AVSpeechSynthesisVoice.speechVoices().first { $0.identifier.hasSuffix(voiceIdentifier) }
    }

    func speak(_ text: String) -> String? {
        guard let voice = Self.voice() else {
            return "Synth Corpus is not registered yet. Close and reopen this app, then try again."
        }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        synthesizer.stopSpeaking(at: .immediate)
        synthesizer.speak(utterance)
        return nil
    }
}

/// Launched with `--selftest`, renders one sentence with Synth Corpus
/// through AVSpeechSynthesizer.write, the path every app's speech takes,
/// into Documents/selftest.caf, and writes what happened to
/// Documents/selftest.txt. Both can be copied off the device over USB.
final class SelfTest: @unchecked Sendable {
    static let argument = "--selftest"
    static let sentence = "The committee that reviewed the budget last spring decided to postpone the new library."
    /// `--long`: a paragraph of the length VoiceOver's Read All sends, to
    /// measure how soon speech starts.
    static let longArgument = "--long"
    static let paragraph = """
        The committee that reviewed the budget last spring decided to postpone the new library. \
        Several members argued that the old building could serve for another five years. \
        Others pointed out that the roof leaked every winter and the heating had failed twice. \
        In the end, they agreed to repair the roof now and revisit the plans next year. \
        The decision disappointed many families who had hoped for a larger children's room.
        """
    /// Kept alive until the render finishes.
    nonisolated(unsafe) private static var running: SelfTest?

    private let synthesizer = AVSpeechSynthesizer()
    private var file: AVAudioFile?
    private var frames: AVAudioFramePosition = 0
    private var buffers = 0
    private var firstBuffer: TimeInterval?
    private var started = Date()
    /// Time to first audio for a one-word request spoken before the real
    /// one: it absorbs launching the extension and loading the voice, so
    /// `first` measures a warm extension, as VoiceOver sees it.
    private var warmup: TimeInterval?
    static let warmupText = "Ready."

    static func run(_ text: String) {
        let test = SelfTest()
        running = test
        test.start(text)
    }

    private static func url(_ name: String) -> URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?.appending(path: name)
    }

    private func start(_ text: String) {
        guard let voice = Speaker.voice() else { finish("no voice"); return }
        let warm = AVSpeechUtterance(string: Self.warmupText)
        warm.voice = voice
        var warmed = false
        synthesizer.write(warm) { [self] buffer in
            guard !warmed, let pcm = buffer as? AVAudioPCMBuffer else { return }
            if warmup == nil, pcm.frameLength > 0 { warmup = Date().timeIntervalSince(started) }
            if pcm.frameLength == 0 {
                warmed = true
                started = Date()
                DispatchQueue.main.async { self.measure(text, voice: voice) }
            }
        }
    }

    private func measure(_ text: String, voice: AVSpeechSynthesisVoice) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        synthesizer.write(utterance) { [self] buffer in
            guard let pcm = buffer as? AVAudioPCMBuffer else { return }
            if pcm.frameLength == 0 { finish(nil); return }
            buffers += 1
            if firstBuffer == nil { firstBuffer = Date().timeIntervalSince(started) }
            do {
                if file == nil, let url = Self.url("selftest.caf") {
                    try? FileManager.default.removeItem(at: url)
                    file = try AVAudioFile(forWriting: url, settings: pcm.format.settings,
                                           commonFormat: pcm.format.commonFormat, interleaved: pcm.format.isInterleaved)
                }
                try file?.write(from: pcm)
                frames += AVAudioFramePosition(pcm.frameLength)
            } catch {
                finish("write failed: \(error)")
            }
        }
    }

    private func finish(_ problem: String?) {
        let rate = file?.processingFormat.sampleRate ?? 0
        let seconds = rate > 0 ? Double(frames) / rate : 0
        let text = "time \(Date())\nproblem \(problem ?? "none")\nbuffers \(buffers)\nseconds \(seconds)\nrate \(rate)\nelapsed \(Date().timeIntervalSince(started))\nfirst \(firstBuffer ?? -1)\nwarmup \(warmup ?? -1)\n"
        file = nil
        if let url = Self.url("selftest.txt") { try? text.write(to: url, atomically: true, encoding: .utf8) }
        Self.running = nil
    }
}
