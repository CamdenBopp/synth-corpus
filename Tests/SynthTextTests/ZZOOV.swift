import Foundation
import Testing
@testable import SynthText
@Test func zzOOV() throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let lex = try Lexicon(contentsOf: root.appending(path: "build/voice-bundle/cmudict.dict"))
    let lts = try PropertyListDecoder().decode(LetterToSound.self, from: Data(contentsOf: root.appending(path: "build/voice-bundle/lts.plist")))
    let p = Phonemizer(lexicon: lex, letterToSound: lts)
    let text = try String(contentsOf: URL(filePath: "/private/tmp/claude-501/s/802050944550/scratchpad/vocab.txt"), encoding: .utf8)
    for raw in text.split(whereSeparator: { $0 == " " || $0 == "\n" }) {
        let words = p.phonemize(String(raw)).flatMap(\.words)
        let unknown = words.contains { p.lexicon.pronunciations(of: $0.text).isEmpty }
        if unknown || words.count > 1 {
            print("OOV", raw, "=>", words.map { "\($0.text):" + $0.phones.map { "\($0.phone)\($0.stress.map(String.init) ?? "")" }.joined(separator: " ") }.joined(separator: " | "))
        }
    }
}
