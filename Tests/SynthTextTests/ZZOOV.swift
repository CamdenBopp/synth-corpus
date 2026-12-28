import Foundation
import Testing
@testable import SynthText

private let root = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
private let hasVoice = ["cmudict.dict", "lts.plist"].allSatisfy {
    FileManager.default.fileExists(atPath: root.appending(path: "build/voice-bundle").appending(path: $0).path)
}

@Test(.enabled(if: hasVoice || ProcessInfo.processInfo.environment["SYNTH_OOV_VOCAB"] != nil,
               "Build the local voice bundle to run the vocabulary diagnostic"))
func zzOOV() throws {
    let lex = try Lexicon(contentsOf: root.appending(path: "build/voice-bundle/cmudict.dict"))
    let lts = try PropertyListDecoder().decode(LetterToSound.self, from: Data(contentsOf: root.appending(path: "build/voice-bundle/lts.plist")))
    let p = Phonemizer(lexicon: lex, letterToSound: lts)
    // Keep the diagnostic usable after a scratch corpus has expired.
    // An explicitly requested vocabulary must still exist and decode.
    let text: String
    if let path = ProcessInfo.processInfo.environment["SYNTH_OOV_VOCAB"] {
        text = try String(contentsOf: URL(filePath: path), encoding: .utf8)
    } else {
        text = "VoiceOver swipe right network unread double-tap appointments Sarah Kristin Raffles"
    }
    for raw in text.split(whereSeparator: { $0 == " " || $0 == "\n" }) {
        let words = p.phonemize(String(raw)).flatMap(\.words)
        #expect(!words.isEmpty && words.allSatisfy { !$0.phones.isEmpty })
        let unknown = words.contains { p.lexicon.pronunciations(of: $0.text).isEmpty }
        if unknown || words.count > 1 {
            print("OOV", raw, "=>", words.map { "\($0.text):" + $0.phones.map { "\($0.phone)\($0.stress.map(String.init) ?? "")" }.joined(separator: " ") }.joined(separator: " | "))
        }
    }
}
