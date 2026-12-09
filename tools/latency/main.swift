import AVFoundation
import Foundation

/// Time from request to first audio buffer for repeated utterances in one
/// long-lived AVSpeechSynthesizer, which is how VoiceOver uses a voice.
/// Usage: latency <voice name> <sentence>...
@main
struct Latency {
    static func main() async {
        let arguments = Array(CommandLine.arguments.dropFirst())
        guard arguments.count >= 2 else { print("usage: latency <voice name> <sentence>..."); return }
        guard let voice = AVSpeechSynthesisVoice.speechVoices().first(where: { $0.name == arguments[0] }) else {
            print("voice not found: \(arguments[0])"); return
        }
        let synthesizer = AVSpeechSynthesizer()
        for text in arguments.dropFirst() {
            let utterance = AVSpeechUtterance(string: text)
            utterance.voice = voice
            let start = ContinuousClock.now
            let (first, total, frames) = await withCheckedContinuation { (done: CheckedContinuation<(Duration?, Duration, Int), Never>) in
                var first: Duration?
                var frames = 0
                var finished = false
                synthesizer.write(utterance) { buffer in
                    guard !finished else { return }
                    guard let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0 else {
                        finished = true
                        done.resume(returning: (first, ContinuousClock.now - start, frames))
                        return
                    }
                    if first == nil { first = ContinuousClock.now - start }
                    frames += Int(pcm.frameLength)
                }
            }
            let firstText = first.map { "\($0)" } ?? "no audio"
            print("first audio \(firstText), done \(total), \(String(format: "%.2f", Double(frames) / 22_050)) s of audio: \(text)")
        }
    }
}
