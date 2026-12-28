import Foundation
import SynthText

/// Per-unit penalties from a corpus goodness-of-pronunciation table
/// (`voicebuild gop ... --real`, its `.phones` file): a unit whose left or
/// right phone scored below that phone's `percentile` in its own recording
/// costs `weight`. Such phones are usually misaligned or mislabelled
/// (Kominek and Black, automatic unit pruning). Utterance numbers follow
/// first appearance in the alignments file, as the voice builder numbers them.
public enum SuspectUnits {
    public static func penalties(database: UnitDatabase, gopPhones: String, alignments: String, percentile: Double, weight: Float) -> [Float] {
        var order: [String: Int32] = [:]
        for line in alignments.split(separator: "\n") where !line.hasPrefix("#") {
            guard let tab = line.firstIndex(of: "\t") else { continue }
            let id = String(line[..<tab])
            if order[id] == nil { order[id] = Int32(order.count) }
        }
        var scores: [Int64: (Phone, Float)] = [:]
        var byPhone: [Phone: [Float]] = [:]
        for line in gopPhones.split(separator: "\n").dropFirst() {
            let f = line.split(separator: "\t")
            guard f.count >= 5, let u = order[String(f[0])], let pos = Int32(f[1]),
                  let phone = Phone(rawValue: String(f[2]).filter(\.isLetter)), let g = Float(f[4]) else { continue }
            scores[Int64(u) << 32 | Int64(pos)] = (phone, g)
            byPhone[phone, default: []].append(g)
        }
        var cut: [Phone: Float] = [:]
        for (phone, values) in byPhone {
            let sorted = values.sorted()
            cut[phone] = sorted[min(sorted.count - 1, Int(Double(sorted.count) * percentile))]
        }
        func suspect(_ u: Int32, _ pos: Int32, _ phone: Phone) -> Bool {
            guard let (p, g) = scores[Int64(u) << 32 | Int64(pos)], p == phone, let c = cut[p] else { return false }
            return g < c
        }
        return database.units.map { unit in
            suspect(unit.utterance, unit.position, unit.left) || suspect(unit.utterance, unit.position + 1, unit.right) ? weight : 0
        }
    }
}
