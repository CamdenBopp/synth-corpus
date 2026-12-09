import Foundation

/// Glottal closure instants (REAPER epochs) of a voice, as absolute sample
/// positions in its audio pool, sorted. Stored in epochs.bin beside
/// units.bin: magic "SYNE", version, count, then one little-endian UInt32
/// per epoch. Optional: a voice without the file synthesizes unmodified.
public enum EpochFile {
    static let magic: UInt32 = 0x5359_4E45   // "SYNE"
    static let version: UInt32 = 1

    public enum FormatError: Error, Equatable { case badMagic, badVersion(UInt32), truncated, unsorted }

    public static func write(_ epochs: [UInt32], to url: URL) throws {
        var out = Data(capacity: 12 + epochs.count * 4)
        func put(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { out.append(contentsOf: $0) } }
        put(magic); put(version); put(UInt32(epochs.count))
        for e in epochs { put(e) }
        try out.write(to: url)
    }

    public static func read(_ url: URL) throws -> [UInt32] {
        let data = try Data(contentsOf: url, options: .alwaysMapped)
        return try data.withUnsafeBytes { raw -> [UInt32] in
            func get(_ offset: Int) throws -> UInt32 {
                guard offset + 4 <= raw.count else { throw FormatError.truncated }
                return UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: offset, as: UInt32.self))
            }
            guard try get(0) == magic else { throw FormatError.badMagic }
            let v = try get(4)
            guard v == version else { throw FormatError.badVersion(v) }
            let count = Int(try get(8))
            guard 12 + count * 4 <= raw.count else { throw FormatError.truncated }
            var epochs = [UInt32](repeating: 0, count: count)
            for i in 0..<count { epochs[i] = try get(12 + i * 4) }
            // Lookups binary-search this list, so an unsorted file is corrupt.
            for i in epochs.indices.dropFirst() where epochs[i] <= epochs[i - 1] { throw FormatError.unsorted }
            return epochs
        }
    }
}
