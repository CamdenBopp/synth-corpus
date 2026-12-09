import Foundation
import SynthText

/// The 13 MFCC statics at a unit edge, stored inline at half precision.
/// A voice holds two per unit (1.9 million for LJSpeech); as heap arrays
/// they cost about 190 bytes a unit and pushed the voice past the iPhone
/// extension's memory limit. Half precision keeps about three significant
/// digits, far finer than the join cost distinguishes.
public struct Cepstrum: RandomAccessCollection, MutableCollection, Sendable, Equatable, ExpressibleByArrayLiteral {
    public typealias Index = Int
    public typealias Element = Float
    private typealias Storage = (Float16, Float16, Float16, Float16, Float16, Float16, Float16,
                                 Float16, Float16, Float16, Float16, Float16, Float16)
    private var storage: Storage = (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)

    public static let count = 13
    public var startIndex: Int { 0 }
    public var endIndex: Int { Self.count }

    /// The first `count` values, zero-padded when there are fewer.
    public init<S: Sequence>(_ values: S) where S.Element == Float {
        for (i, v) in values.prefix(Self.count).enumerated() { self[i] = v }
    }

    public init(arrayLiteral elements: Float...) { self.init(elements) }

    public subscript(i: Int) -> Float {
        get {
            precondition(i >= 0 && i < Self.count, "cepstrum index \(i) out of range")
            return withUnsafeBytes(of: storage) { Float($0.load(fromByteOffset: i * MemoryLayout<Float16>.stride, as: Float16.self)) }
        }
        set {
            precondition(i >= 0 && i < Self.count, "cepstrum index \(i) out of range")
            withUnsafeMutableBytes(of: &storage) { $0.storeBytes(of: Float16(newValue), toByteOffset: i * MemoryLayout<Float16>.stride, as: Float16.self) }
        }
    }

    public static func == (a: Cepstrum, b: Cepstrum) -> Bool { a.elementsEqual(b) }

    /// Size of the half-precision values as stored in a voice file.
    static let byteCount = count * MemoryLayout<Float16>.stride

    /// Reads `byteCount` bytes of little-endian half-precision values.
    init(halfPrecision bytes: UnsafeRawPointer) {
        withUnsafeMutableBytes(of: &storage) { $0.copyMemory(from: UnsafeRawBufferPointer(start: bytes, count: Self.byteCount)) }
    }

    /// Writes the values as `byteCount` bytes of half precision.
    func appendHalfPrecision(to data: inout Data) {
        withUnsafeBytes(of: storage) { data.append(contentsOf: $0.prefix(Self.byteCount)) }
    }
}

/// Spectral and pitch description of a unit's edge, compared by the join cost.
public struct JoinFeatures: Sendable, Equatable {
    /// MFCC statics c0...c12 at the cut, not normalized (same speaker, same
    /// channel, so raw values compare directly across utterances).
    public var cepstrum: Cepstrum
    /// F0 in Hz at the cut, nil when unvoiced.
    public var f0: Float? {
        get { storedF0 > 0 ? storedF0 : nil }
        set { storedF0 = newValue ?? 0 }
    }
    /// 0 when unvoiced: four bytes instead of an optional's eight.
    private var storedF0: Float

    public static let cepstrumCount = Cepstrum.count

    public init(cepstrum: Cepstrum, f0: Float?) {
        self.cepstrum = cepstrum
        self.storedF0 = f0 ?? 0
    }

    public init(cepstrum: [Float], f0: Float?) {
        self.init(cepstrum: Cepstrum(cepstrum), f0: f0)
    }
}

/// Context of a diphone in its source sentence. The target cost compares
/// these against the context wanted.
public struct UnitContext: Sendable, Equatable, Hashable {
    public var leftStress: Int?
    public var rightStress: Int?
    /// A word boundary falls between the two halves.
    public var wordBoundary: Bool
    /// A pause comes right before the left phone.
    public var pauseBefore: Bool
    /// A pause comes right after the right phone.
    public var pauseAfter: Bool

    public init(leftStress: Int?, rightStress: Int?, wordBoundary: Bool, pauseBefore: Bool, pauseAfter: Bool) {
        self.leftStress = leftStress
        self.rightStress = rightStress
        self.wordBoundary = wordBoundary
        self.pauseBefore = pauseBefore
        self.pauseAfter = pauseAfter
    }
}

/// A diphone: from the middle of one phone to the middle of the next, cut at
/// the centre of each phone's middle HMM state where the spectrum is steadiest.
public struct DiphoneUnit: Sendable, Equatable {
    public var left: Phone
    public var right: Phone
    /// Stresses as -1 (none) or the digit, and context flags, packed: the
    /// unit table is the bulk of a voice's memory.
    private var leftStressCode: Int8, rightStressCode: Int8
    private var flags: UInt8
    /// Pool positions as 32-bit: LJSpeech's pool is 1.9 billion samples.
    private var startSample: UInt32, endSample: UInt32, boundarySample: UInt32
    public var startJoin: JoinFeatures
    public var endJoin: JoinFeatures
    /// Source utterance and position, so corpus-adjacent units chain with no join.
    public var utterance: Int32
    public var position: Int32

    private static let wordBoundaryFlag: UInt8 = 1, pauseBeforeFlag: UInt8 = 2, pauseAfterFlag: UInt8 = 4

    public var context: UnitContext {
        get {
            UnitContext(leftStress: leftStressCode < 0 ? nil : Int(leftStressCode), rightStress: rightStressCode < 0 ? nil : Int(rightStressCode),
                        wordBoundary: flags & Self.wordBoundaryFlag != 0, pauseBefore: flags & Self.pauseBeforeFlag != 0,
                        pauseAfter: flags & Self.pauseAfterFlag != 0)
        }
        set {
            leftStressCode = Self.stressCode(newValue.leftStress)
            rightStressCode = Self.stressCode(newValue.rightStress)
            flags = (newValue.wordBoundary ? Self.wordBoundaryFlag : 0) | (newValue.pauseBefore ? Self.pauseBeforeFlag : 0)
                | (newValue.pauseAfter ? Self.pauseAfterFlag : 0)
        }
    }
    /// Sample range in the audio pool.
    public var start: Int { get { Int(startSample) } set { startSample = Self.sample(newValue) } }
    public var end: Int { get { Int(endSample) } set { endSample = Self.sample(newValue) } }
    /// Sample in the pool where the left phone ends and the right begins.
    public var boundary: Int { get { Int(boundarySample) } set { boundarySample = Self.sample(newValue) } }

    /// Stress digits are 0...2; anything else is a programmer error upstream.
    static func stressCode(_ stress: Int?) -> Int8 {
        guard let stress else { return -1 }
        return Int8(clamping: stress)
    }

    /// Pool positions are non-negative and below 2^32 by construction (the
    /// pool file is the voice's own); out of range is a build bug.
    static func sample(_ value: Int) -> UInt32 {
        precondition(value >= 0 && value <= Int(UInt32.max), "pool position \(value) out of range")
        return UInt32(value)
    }

    public init(left: Phone, right: Phone, context: UnitContext, start: Int, end: Int, boundary: Int,
                startJoin: JoinFeatures, endJoin: JoinFeatures, utterance: Int32, position: Int32) {
        self.left = left; self.right = right
        leftStressCode = -1; rightStressCode = -1; flags = 0
        startSample = Self.sample(start); endSample = Self.sample(end); boundarySample = Self.sample(boundary)
        self.startJoin = startJoin; self.endJoin = endJoin
        self.utterance = utterance; self.position = position
        self.context = context
    }

    public func follows(_ other: DiphoneUnit) -> Bool {
        utterance == other.utterance && position == other.position + 1
    }
}

/// A read-only file mapped into memory. Its pages are clean and file-backed,
/// so they do not count against an extension's memory limit.
final class MappedFile: @unchecked Sendable {
    let bytes: UnsafeRawBufferPointer

    enum MapError: Error { case open(Int32), map(Int32) }

    init(_ url: URL) throws {
        let fd = open(url.path, O_RDONLY)
        guard fd >= 0 else { throw MapError.open(errno) }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw MapError.open(errno) }
        let size = Int(info.st_size)
        guard size > 0 else { bytes = UnsafeRawBufferPointer(start: nil, count: 0); return }
        guard let base = mmap(nil, size, PROT_READ, MAP_PRIVATE, fd, 0), base != MAP_FAILED else { throw MapError.map(errno) }
        bytes = UnsafeRawBufferPointer(start: base, count: size)
    }

    deinit {
        if let base = bytes.baseAddress { munmap(UnsafeMutableRawPointer(mutating: base), bytes.count) }
    }
}

/// The units of a voice: owned (while building, in tests) or decoded on
/// access from a mapped voice file. LJSpeech's 939,307 units are 86 MB
/// decoded, and the iPhone kills an idle speech extension above 60 MB.
public struct UnitTable: RandomAccessCollection, Sendable {
    enum Storage: Sendable {
        case owned([DiphoneUnit])
        case mapped(MappedFile, offset: Int, count: Int)
    }
    let storage: Storage

    public init(_ units: [DiphoneUnit]) { storage = .owned(units) }

    /// Records already validated by `VoiceFile`.
    init(mapped file: MappedFile, offset: Int, count: Int) { storage = .mapped(file, offset: offset, count: count) }

    public var startIndex: Int { 0 }
    public var endIndex: Int {
        switch storage {
        case .owned(let units): units.count
        case .mapped(_, _, let count): count
        }
    }

    public subscript(i: Int) -> DiphoneUnit {
        switch storage {
        case .owned(let units): return units[i]
        case .mapped(let file, let offset, let count):
            precondition(i >= 0 && i < count, "unit \(i) out of range")
            guard let base = file.bytes.baseAddress else { preconditionFailure("mapped units without a file") }
            return VoiceFile.decode(base + offset + i * VoiceFile.recordSize)
        }
    }
}

/// All units of a voice plus the audio they point into.
public struct UnitDatabase: Sendable {
    public var sampleRate: Double
    public var units: UnitTable
    /// 16-bit PCM of every source utterance, end to end.
    public var pool: PCMPool
    /// Glottal closure instants in the pool, sorted (empty when the voice
    /// has no epochs.bin). Used for pitch-synchronous modification.
    public var epochs: [UInt32] = []
    /// Source word keys, two per unit (left half, right half), or empty
    /// when the voice has no wordkeys.bin. See `WordKeyFile`.
    public var wordKeys: [UInt32] = []
    /// Units by (left, right) phone pair.
    public private(set) var index: [Int: [Int32]] = [:]

    public init(sampleRate: Double, units: [DiphoneUnit], pool: PCMPool) {
        self.init(sampleRate: sampleRate, table: UnitTable(units), pool: pool)
    }

    public init(sampleRate: Double, table: UnitTable, pool: PCMPool) {
        self.sampleRate = sampleRate
        self.units = table
        self.pool = pool
        rebuildIndex()
    }

    /// The units `keep` accepts, with their epochs and word keys.
    public func filtered(_ keep: (DiphoneUnit) -> Bool) -> UnitDatabase {
        var kept: [DiphoneUnit] = [], keys: [UInt32] = []
        let hasKeys = wordKeys.count == units.count * 2
        for (i, u) in units.enumerated() where keep(u) {
            kept.append(u)
            if hasKeys { keys += [wordKeys[2 * i], wordKeys[2 * i + 1]] }
        }
        var result = UnitDatabase(sampleRate: sampleRate, units: kept, pool: pool)
        result.epochs = epochs
        result.wordKeys = keys
        return result
    }

    public static func pairKey(_ left: Phone, _ right: Phone) -> Int { left.index * 64 + right.index }

    mutating func rebuildIndex() {
        var index: [Int: [Int32]] = [:]
        for (i, unit) in units.enumerated() { index[Self.pairKey(unit.left, unit.right), default: []].append(Int32(i)) }
        self.index = index
    }

    /// Epochs in `range` of the pool, in order.
    public func epochs(in range: Range<Int>) -> ArraySlice<UInt32> {
        func lowerBound(_ x: Int) -> Int {
            var lo = 0, hi = epochs.count
            while lo < hi { let mid = (lo + hi) / 2; if Int(epochs[mid]) < x { lo = mid + 1 } else { hi = mid } }
            return lo
        }
        return epochs[lowerBound(range.lowerBound)..<lowerBound(range.upperBound)]
    }

    public func candidates(_ left: Phone, _ right: Phone) -> [Int32] {
        index[Self.pairKey(left, right)] ?? []
    }
}

/// 16-bit samples, either owned or memory-mapped from disk.
public struct PCMPool: Sendable {
    let data: Data

    public init(samples: [Int16]) {
        data = samples.withUnsafeBytes { Data($0) }
    }

    public init(mappedFrom url: URL) throws {
        data = try Data(contentsOf: url, options: .alwaysMapped)
    }

    public var count: Int { data.count / 2 }

    /// Samples as Float in [-1, 1). Out-of-range indices read as silence.
    public func floats(_ range: Range<Int>) -> [Float] {
        var out = [Float](repeating: 0, count: range.count)
        data.withUnsafeBytes { raw in
            let samples = raw.bindMemory(to: Int16.self)
            for (k, i) in range.enumerated() where i >= 0 && i < samples.count {
                out[k] = Float(samples[i]) / 32_768
            }
        }
        return out
    }
}
