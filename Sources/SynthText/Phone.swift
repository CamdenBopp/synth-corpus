/// The 39 ARPAbet phonemes CMUdict uses, plus silence. A closed set, so a typo
/// in a phone name fails to parse instead of falling through silently.
public enum Phone: String, CaseIterable, Sendable, Codable, Comparable {
    case AA, AE, AH, AO, AW, AY, B, CH, D, DH, EH, ER, EY, F, G, HH, IH, IY, JH, K,
         L, M, N, NG, OW, OY, P, R, S, SH, T, TH, UH, UW, V, W, Y, Z, ZH
    case sil

    public var isVowel: Bool {
        switch self {
        case .AA, .AE, .AH, .AO, .AW, .AY, .EH, .ER, .EY, .IH, .IY, .OW, .OY, .UH, .UW: true
        default: false
        }
    }

    /// Broad manner class. Used to back off when a diphone is missing from the
    /// corpus, and as a target-cost feature.
    public enum Manner: Sendable { case vowel, stop, fricative, affricate, nasal, liquid, glide, silence }

    public var manner: Manner {
        switch self {
        case .sil: .silence
        case .B, .D, .G, .K, .P, .T: .stop
        case .DH, .F, .HH, .S, .SH, .TH, .V, .Z, .ZH: .fricative
        case .CH, .JH: .affricate
        case .M, .N, .NG: .nasal
        case .L, .R: .liquid
        case .W, .Y: .glide
        default: .vowel
        }
    }

    /// Position in `allCases`, for table indexing. A switch rather than a
    /// dictionary: a dictionary lookup hashes the String raw value, and this
    /// runs in every inner loop of voice loading and unit selection.
    public var index: Int {
        switch self {
        case .AA: 0
        case .AE: 1
        case .AH: 2
        case .AO: 3
        case .AW: 4
        case .AY: 5
        case .B: 6
        case .CH: 7
        case .D: 8
        case .DH: 9
        case .EH: 10
        case .ER: 11
        case .EY: 12
        case .F: 13
        case .G: 14
        case .HH: 15
        case .IH: 16
        case .IY: 17
        case .JH: 18
        case .K: 19
        case .L: 20
        case .M: 21
        case .N: 22
        case .NG: 23
        case .OW: 24
        case .OY: 25
        case .P: 26
        case .R: 27
        case .S: 28
        case .SH: 29
        case .T: 30
        case .TH: 31
        case .UH: 32
        case .UW: 33
        case .V: 34
        case .W: 35
        case .Y: 36
        case .Z: 37
        case .ZH: 38
        case .sil: 39
        }
    }

    public static func < (a: Phone, b: Phone) -> Bool { a.index < b.index }
}

/// A phone with its lexical stress (0, 1, 2 for vowels; nil for consonants).
public struct StressedPhone: Hashable, Sendable, Codable, CustomStringConvertible {
    public var phone: Phone
    public var stress: Int?

    public init(_ phone: Phone, stress: Int? = nil) {
        self.phone = phone
        self.stress = stress
    }

    /// Parses CMUdict notation such as "AH0" or "K". Returns nil for anything else.
    /// Byte-level twin of `init?(arpabet:)` for the lexicon parser: same
    /// rules, no String allocation.
    init?<Bytes: Collection<UInt8>>(ascii: Bytes) {
        var key: UInt32 = 0
        var stress: Int?
        var count = 0
        for (k, b) in ascii.enumerated() {
            if k == ascii.count - 1, b >= UInt8(ascii: "0"), b <= UInt8(ascii: "9") {
                let digit = Int(b - UInt8(ascii: "0"))
                guard digit <= 2 else { return nil }
                stress = digit
                break
            }
            count += 1
            guard count <= 3 else { return nil }
            key = key << 8 | UInt32(b)
        }
        guard let phone = StressedPhone.phonesByKey[key] else { return nil }
        guard phone.isVowel == (stress != nil) else { return nil }
        self.init(phone, stress: stress)
    }

    /// Phone names packed big-endian into a UInt32 ("AA" is 0x4141).
    private static let phonesByKey: [UInt32: Phone] = Dictionary(uniqueKeysWithValues: Phone.allCases.map { phone in
        (phone.rawValue.utf8.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }, phone)
    })

    public init?(arpabet: Substring) {
        var name = arpabet
        var stress: Int?
        if let last = name.last, let digit = last.wholeNumberValue {
            guard (0...2).contains(digit) else { return nil }
            stress = digit
            name = name.dropLast()
        }
        guard let phone = Phone(rawValue: String(name)) else { return nil }
        guard phone.isVowel == (stress != nil) else { return nil }
        self.init(phone, stress: stress)
    }

    public var description: String { phone.rawValue + (stress.map(String.init) ?? "") }
}
