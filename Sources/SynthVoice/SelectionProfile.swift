import Foundation

/// Eight bytes per unit. The first and last 10 ms within a unit each have
/// three quantized features. The remaining bytes hold quality cost and padding.
/// Fit offline with tools/ingest/selection.py. No audio reads during search.
struct SelectionProfile: Sendable {
    enum LoadError: Error { case invalidProfile }
    private let rows: [UInt8]
    private let coefficients: SIMD4<Float>

    init(data: Data, database: UnitDatabase) throws {
        let units = database.units
        let n = units.count
        guard data.count == 40 + n * 8, data.prefix(4).elementsEqual("SQC1".utf8) else {
            throw LoadError.invalidProfile
        }
        func field<T: FixedWidthInteger>(_ offset: Int) -> T {
            data.withUnsafeBytes { T(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: T.self)) }
        }
        let count: UInt32 = field(4)
        let samples: UInt64 = field(8)
        let signature: UInt64 = field(16)
        guard count == n, samples == database.pool.count else { throw LoadError.invalidProfile }
        var check: UInt64 = 0
        for i in units.indices {
            check &+= UInt64(units[i].start) &* UInt64(i + 1)
        }
        guard check == signature else { throw LoadError.invalidProfile }
        var beta = SIMD4<Float>.zero
        for k in 0..<4 {
            beta[k] = Float(bitPattern: field(24 + k * 4))
            guard beta[k].isFinite, abs(beta[k]) < 100 else { throw LoadError.invalidProfile }
        }
        coefficients = beta
        rows = Array(data.dropFirst(40))
    }

    func quality(_ i: Int) -> Float { Float(rows[8*i + 6]) / 32 }

    /// Positive log odds of a shuffled same-phone cut. Limit the influence
    /// of a single bad cut, especially for rare phones with few alternatives.
    func seam(_ a: Int, _ b: Int) -> Float {
        let l = 8*a + 3, r = 8*b
        let energy = min(64, abs(Int(rows[l]) - Int(rows[r])))
        let tilt = min(64, abs(Int(rows[l+1]) - Int(rows[r+1])))
        let turn = min(64, abs(Int(rows[l+2]) + Int(rows[r+2]) - 256))
        let x = SIMD4<Float>(Float(energy), Float(tilt), Float(turn), 1)
        return min(3, max(0, (coefficients * x).sum()))
    }
}
