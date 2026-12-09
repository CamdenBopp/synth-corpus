import AVFoundation
import Foundation
import Speech

// asr <audio file>...: transcribes each file with Apple's on-device
// SpeechTranscriber and prints "file<TAB>transcript". An independent listener
// for alignment checks and synthesizer intelligibility. Offline judge only;
// nothing from it ships in the synthesizer.
@main
struct ASR {
    static func main() async {
        let files = Array(CommandLine.arguments.dropFirst())
        let locale = Locale(identifier: "en-US")
        guard await SpeechTranscriber.supportedLocales.contains(where: { $0.identifier(.bcp47) == locale.identifier(.bcp47) }) else {
            FileHandle.standardError.write(Data("en-US not supported by SpeechTranscriber\n".utf8)); exit(3)
        }
        let installed = await SpeechTranscriber.installedLocales.contains { $0.identifier(.bcp47) == locale.identifier(.bcp47) }
        FileHandle.standardError.write(Data("en-US model installed: \(installed)\n".utf8))
        if !installed && !CommandLine.arguments.contains("--allow-download") {
            FileHandle.standardError.write(Data("model not installed; not downloading\n".utf8)); exit(4)
        }
        for file in files where !file.hasPrefix("--") {
            do {
                let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [])
                let analyzer = SpeechAnalyzer(modules: [transcriber])
                let audio = try AVAudioFile(forReading: URL(filePath: file))
                let collector = Task {
                    var text = ""
                    for try await result in transcriber.results where result.isFinal { text += String(result.text.characters) }
                    return text
                }
                if let last = try await analyzer.analyzeSequence(from: audio) {
                    try await analyzer.finalizeAndFinish(through: last)
                } else {
                    await analyzer.cancelAndFinishNow()
                }
                let text = try await collector.value
                print("\(URL(filePath: file).lastPathComponent)\t\(text.trimmingCharacters(in: .whitespaces))")
            } catch {
                print("\(URL(filePath: file).lastPathComponent)\t<error: \(error)>")
            }
        }
    }
}
