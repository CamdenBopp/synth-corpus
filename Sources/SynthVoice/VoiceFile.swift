import Foundation
import SynthText

/// On-disk voice: `units.bin` (fixed-size records) and `pool.pcm` (Int16
/// samples), in one directory. Little-endian, versioned. Version 2 records
/// are read in place from the mapped file; version 1 is decoded into memory.
public enum VoiceFile {
    static let magic: UInt32 = 0x5359_4E56   // "SYNV"
    static let version: UInt32 = 2
    static let headerSize = 24

    public enum FormatError: Error, Equatable {
        case badMagic, unsupportedVersion(UInt32), truncated, badPhone(UInt8), badRecord(Int)
    }

    // Version 2 record: phones, stresses, flags, 3 pad; three UInt32 pool
    // positions; two edges (13 Float16, 2 pad, Float32 f0); utterance and
    // position as Int32. Every field sits at its natural alignment.
    static let joinSize = 32
    static let startOffset = 8, endOffset = 12, boundaryOffset = 16
    static let startJoinOffset = 20, endJoinOffset = startJoinOffset + joinSize
    static let f0Offset = 28
    static let utteranceOffset = endJoinOffset + joinSize, positionOffset = utteranceOffset + 4
    static let recordSize = positionOffset + 4
    static let maximumStress: Int8 = 2, knownFlags: UInt8 = 7

    public static func write(_ database: UnitDatabase, units url: URL) throws {
        var out = Data()
        out.reserveCapacity(headerSize + database.units.count * recordSize)
        func put<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { out.append(contentsOf: $0) } }
        func putJoin(_ j: JoinFeatures) {
            j.cepstrum.appendHalfPrecision(to: &out)
            put(UInt16(0))
            put((j.f0 ?? 0).bitPattern)
        }
        put(magic); put(version)
        put(UInt64(database.sampleRate.bitPattern))
        put(UInt64(database.units.count))
        for u in database.units {
            put(UInt8(u.left.index)); put(UInt8(u.right.index))
            put(DiphoneUnit.stressCode(u.context.leftStress)); put(DiphoneUnit.stressCode(u.context.rightStress))
            var flags: UInt8 = 0
            if u.context.wordBoundary { flags |= 1 }
            if u.context.pauseBefore { flags |= 2 }
            if u.context.pauseAfter { flags |= 4 }
            put(flags); put(UInt8(0)); put(UInt16(0))
            put(DiphoneUnit.sample(u.start)); put(DiphoneUnit.sample(u.end)); put(DiphoneUnit.sample(u.boundary))
            putJoin(u.startJoin); putJoin(u.endJoin)
            put(u.utterance); put(u.position)
        }
        try out.write(to: url)
    }

    /// One version 2 record. The caller has validated it.
    static func decode(_ r: UnsafeRawPointer) -> DiphoneUnit {
        func get<T: FixedWidthInteger>(_ offset: Int, _: T.Type) -> T { T(littleEndian: r.loadUnaligned(fromByteOffset: offset, as: T.self)) }
        func join(_ offset: Int) -> JoinFeatures {
            let f0 = Float(bitPattern: get(offset + f0Offset, UInt32.self))
            return JoinFeatures(cepstrum: Cepstrum(halfPrecision: r + offset), f0: f0 > 0 ? f0 : nil)
        }
        let phones = Phone.allCases
        let ls = get(2, Int8.self), rs = get(3, Int8.self), flags = get(4, UInt8.self)
        let context = UnitContext(leftStress: ls < 0 ? nil : Int(ls), rightStress: rs < 0 ? nil : Int(rs),
                                  wordBoundary: flags & 1 != 0, pauseBefore: flags & 2 != 0, pauseAfter: flags & 4 != 0)
        return DiphoneUnit(left: phones[Int(get(0, UInt8.self))], right: phones[Int(get(1, UInt8.self))], context: context,
                           start: Int(get(startOffset, UInt32.self)), end: Int(get(endOffset, UInt32.self)),
                           boundary: Int(get(boundaryOffset, UInt32.self)),
                           startJoin: join(startJoinOffset), endJoin: join(endJoinOffset),
                           utterance: get(utteranceOffset, Int32.self), position: get(positionOffset, Int32.self))
    }

    /// Checks the fields `decode` trusts: phone indices, stresses, flags,
    /// and that each range lies in the pool.
    static func validate(_ r: UnsafeRawPointer, poolCount: Int) -> Bool {
        let phoneCount = Phone.allCases.count
        guard Int(r.load(fromByteOffset: 0, as: UInt8.self)) < phoneCount,
              Int(r.load(fromByteOffset: 1, as: UInt8.self)) < phoneCount else { return false }
        for k in 2...3 {
            let stress = r.load(fromByteOffset: k, as: Int8.self)
            guard stress >= -1 && stress <= maximumStress else { return false }
        }
        guard r.load(fromByteOffset: 4, as: UInt8.self) & ~knownFlags == 0 else { return false }
        let start = UInt32(littleEndian: r.loadUnaligned(fromByteOffset: startOffset, as: UInt32.self))
        let end = UInt32(littleEndian: r.loadUnaligned(fromByteOffset: endOffset, as: UInt32.self))
        let boundary = UInt32(littleEndian: r.loadUnaligned(fromByteOffset: boundaryOffset, as: UInt32.self))
        return start <= boundary && boundary <= end && Int(end) <= poolCount
    }

    public static func read(units url: URL, pool: PCMPool) throws -> UnitDatabase {
        let file = try MappedFile(url)
        let raw = file.bytes
        var reader = Reader(raw: raw)
        guard try reader.get(UInt32.self) == magic else { throw FormatError.badMagic }
        let fileVersion = try reader.get(UInt32.self)
        let sampleRate = Double(bitPattern: try reader.get(UInt64.self))
        let count = Int(try reader.get(UInt64.self))
        switch fileVersion {
        case 1:
            return UnitDatabase(sampleRate: sampleRate, units: try readVersion1(&reader, count: count), pool: pool)
        case version:
            guard let base = raw.baseAddress, count >= 0, raw.count == headerSize + count * recordSize else { throw FormatError.truncated }
            for i in 0..<count where !validate(base + headerSize + i * recordSize, poolCount: pool.count) {
                throw FormatError.badRecord(i)
            }
            return UnitDatabase(sampleRate: sampleRate, table: UnitTable(mapped: file, offset: headerSize, count: count), pool: pool)
        default:
            throw FormatError.unsupportedVersion(fileVersion)
        }
    }

    /// Version 1: Int64 pool positions and Float32 cepstra, decoded into memory.
    static func readVersion1(_ reader: inout Reader, count: Int) throws -> [DiphoneUnit] {
        var units: [DiphoneUnit] = []
        units.reserveCapacity(count)
        for _ in 0..<count {
            let left = try phone(try reader.get(UInt8.self)), right = try phone(try reader.get(UInt8.self))
            let ls = try reader.get(Int8.self), rs = try reader.get(Int8.self)
            let flags = try reader.get(UInt8.self)
            let context = UnitContext(leftStress: ls < 0 ? nil : Int(ls), rightStress: rs < 0 ? nil : Int(rs),
                                      wordBoundary: flags & 1 != 0, pauseBefore: flags & 2 != 0, pauseAfter: flags & 4 != 0)
            let start = Int(try reader.get(Int64.self)), end = Int(try reader.get(Int64.self)), boundary = Int(try reader.get(Int64.self))
            let startJoin = try reader.join(), endJoin = try reader.join()
            let utterance = try reader.get(Int32.self), position = try reader.get(Int32.self)
            units.append(DiphoneUnit(left: left, right: right, context: context, start: start, end: end, boundary: boundary,
                                     startJoin: startJoin, endJoin: endJoin, utterance: utterance, position: position))
        }
        return units
    }

    static func phone(_ raw: UInt8) throws -> Phone {
        guard Int(raw) < Phone.allCases.count else { throw FormatError.badPhone(raw) }
        return Phone.allCases[Int(raw)]
    }

    struct Reader {
        let raw: UnsafeRawBufferPointer
        var offset = 0

        mutating func get<T: FixedWidthInteger>(_: T.Type) throws -> T {
            guard offset + MemoryLayout<T>.size <= raw.count else { throw FormatError.truncated }
            let v = raw.loadUnaligned(fromByteOffset: offset, as: T.self)
            offset += MemoryLayout<T>.size
            return T(littleEndian: v)
        }

        mutating func join() throws -> JoinFeatures {
            var cepstrum = Cepstrum()
            for c in 0..<JoinFeatures.cepstrumCount { cepstrum[c] = Float(bitPattern: try get(UInt32.self)) }
            let f0 = Float(bitPattern: try get(UInt32.self))
            return JoinFeatures(cepstrum: cepstrum, f0: f0 > 0 ? f0 : nil)
        }
    }

    public static func load(directory: URL) throws -> UnitDatabase {
        let pool = try PCMPool(mappedFrom: directory.appending(path: "pool.pcm"))
        var database = try read(units: directory.appending(path: "units.bin"), pool: pool)
        let epochs = directory.appending(path: "epochs.bin")
        if FileManager.default.fileExists(atPath: epochs.path) { database.epochs = try EpochFile.read(epochs) }
        let words = directory.appending(path: "wordkeys.bin")
        if FileManager.default.fileExists(atPath: words.path) {
            database.wordKeys = try WordKeyFile.read(words, unitCount: database.units.count)
        }
        return database
    }
}
