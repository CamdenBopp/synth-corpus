import Foundation

/// The source word of each half of every unit, as a 32-bit FNV-1a hash of
/// its lowercased text (0 for a pause). Stored in wordkeys.bin beside
/// units.bin: magic "SYNW", version, unit count, then two little-endian
/// UInt32 per unit (left half, right half). Optional: without it,
/// selection cannot prefer units cut from the same word.
public enum WordKeyFile {
    static let magic: UInt32 = 0x5359_4E57   // "SYNW"
    static let version: UInt32 = 1

    public enum FormatError: Error, Equatable { case badMagic, badVersion(UInt32), truncated, countMismatch(UInt32) }

    /// FNV-1a over the lowercased UTF-8; never 0 (0 means no word).
    public static func key(_ word: String) -> UInt32 {
        var h: UInt32 = 2_166_136_261
        for b in word.lowercased().utf8 { h = (h ^ UInt32(b)) &* 16_777_619 }
        return h == 0 ? 1 : h
    }

    public static func write(_ keys: [UInt32], unitCount: Int, to url: URL) throws {
        var out = Data(capacity: 12 + keys.count * 4)
        func put(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { out.append(contentsOf: $0) } }
        put(magic); put(version); put(UInt32(unitCount))
        for k in keys { put(k) }
        try out.write(to: url)
    }

    public static func read(_ url: URL, unitCount: Int) throws -> [UInt32] {
        let data = try Data(contentsOf: url, options: .alwaysMapped)
        return try data.withUnsafeBytes { raw -> [UInt32] in
            func get(_ offset: Int) throws -> UInt32 {
                guard offset + 4 <= raw.count else { throw FormatError.truncated }
                return UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: offset, as: UInt32.self))
            }
            guard try get(0) == magic else { throw FormatError.badMagic }
            let v = try get(4)
            guard v == version else { throw FormatError.badVersion(v) }
            let count = try get(8)
            guard Int(count) == unitCount else { throw FormatError.countMismatch(count) }
            guard raw.count >= 12 + unitCount * 8 else { throw FormatError.truncated }
            return (0..<(unitCount * 2)).map { UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: 12 + $0 * 4, as: UInt32.self)) }
        }
    }
}
