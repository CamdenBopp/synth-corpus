import Foundation

/// A diagonal-covariance Gaussian mixture over fixed-length feature vectors.
public struct GaussianMixture: Sendable, Codable, Equatable {
    public var dimension: Int
    public var logWeights: [Float]
    /// Component-major: `components * dimension`.
    public var means: [Float]
    public var variances: [Float]
    // Derived, recomputed by `refresh()`.
    var inverseVariances: [Float] = []
    var logConstants: [Float] = []

    public var components: Int { logWeights.count }

    static let log2Pi = Float(log(2 * Double.pi))

    public init(mean: [Float], variance: [Float]) {
        dimension = mean.count
        logWeights = [0]
        means = mean
        variances = variance
        refresh()
    }

    init(dimension: Int, logWeights: [Float], means: [Float], variances: [Float]) {
        self.dimension = dimension
        self.logWeights = logWeights
        self.means = means
        self.variances = variances
        refresh()
    }

    mutating func refresh() {
        inverseVariances = variances.map { 1 / $0 }
        logConstants = (0..<components).map { c in
            var sumLogVar: Float = 0
            for d in 0..<dimension { sumLogVar += log(variances[c * dimension + d]) }
            return logWeights[c] - 0.5 * (Float(dimension) * Self.log2Pi + sumLogVar)
        }
    }

    /// Per-component joint log densities log(w_c N(x; mu_c, Sigma_c)).
    @inline(__always)
    func componentLogDensities(_ x: UnsafePointer<Float>, into out: UnsafeMutablePointer<Float>) {
        means.withUnsafeBufferPointer { mu in
            inverseVariances.withUnsafeBufferPointer { iv in
                for c in 0..<components {
                    var sum: Float = 0
                    let base = c * dimension
                    for d in 0..<dimension {
                        let diff = x[d] - mu[base + d]
                        sum += diff * diff * iv[base + d]
                    }
                    out[c] = logConstants[c] - 0.5 * sum
                }
            }
        }
    }

    public func logLikelihood(_ x: UnsafePointer<Float>) -> Float {
        withUnsafeTemporaryAllocation(of: Float.self, capacity: components) { buffer in
            componentLogDensities(x, into: buffer.baseAddress!)
            return Self.logSumExp(buffer)
        }
    }

    static func logSumExp(_ values: UnsafeMutableBufferPointer<Float>) -> Float {
        var peak = -Float.infinity
        for v in values where v > peak { peak = v }
        guard peak > -.infinity else { return peak }
        var sum: Float = 0
        for v in values { sum += exp(v - peak) }
        return peak + log(sum)
    }

    /// Doubles the component count by nudging each mean +/- `offset` standard
    /// deviations (HTK's mixture splitting).
    func split(offset: Float = 0.2) -> GaussianMixture {
        var newWeights: [Float] = [], newMeans: [Float] = [], newVariances: [Float] = []
        for c in 0..<components {
            let base = c * dimension
            for sign: Float in [1, -1] {
                newWeights.append(logWeights[c] - log(2))
                for d in 0..<dimension {
                    newMeans.append(means[base + d] + sign * offset * variances[base + d].squareRoot())
                    newVariances.append(variances[base + d])
                }
            }
        }
        return GaussianMixture(dimension: dimension, logWeights: newWeights, means: newMeans, variances: newVariances)
    }
}

/// Sufficient statistics for re-estimating one mixture from frames assigned
/// to it. Accumulated in Double so summing millions of frames stays exact
/// enough to be order-independent within a chunk.
struct MixtureStatistics {
    var dimension: Int
    var occupancy: [Double]
    var sums: [Double]
    var squares: [Double]

    init(components: Int, dimension: Int) {
        self.dimension = dimension
        occupancy = .init(repeating: 0, count: components)
        sums = .init(repeating: 0, count: components * dimension)
        squares = .init(repeating: 0, count: components * dimension)
    }

    /// Adds one frame, split across components by posterior responsibility.
    mutating func add(_ x: UnsafePointer<Float>, mixture: GaussianMixture, scratch: UnsafeMutablePointer<Float>) {
        let k = mixture.components
        mixture.componentLogDensities(x, into: scratch)
        let total = GaussianMixture.logSumExp(UnsafeMutableBufferPointer(start: scratch, count: k))
        for c in 0..<k {
            let r = Double(exp(scratch[c] - total))
            guard r > 1e-8 else { continue }
            occupancy[c] += r
            let base = c * dimension
            for d in 0..<dimension {
                let v = Double(x[d])
                sums[base + d] += r * v
                squares[base + d] += r * v * v
            }
        }
    }

    mutating func merge(_ other: MixtureStatistics) {
        for i in occupancy.indices { occupancy[i] += other.occupancy[i] }
        for i in sums.indices { sums[i] += other.sums[i]; squares[i] += other.squares[i] }
    }

    var totalOccupancy: Double { occupancy.reduce(0, +) }

    /// New mixture from the statistics. Components with too little data keep
    /// their previous parameters rather than collapsing.
    func reestimate(previous: GaussianMixture, varianceFloor: [Float], minimumOccupancy: Double) -> GaussianMixture {
        let total = totalOccupancy
        guard total >= minimumOccupancy else { return previous }
        var result = previous
        for c in 0..<previous.components {
            let n = occupancy[c]
            guard n >= minimumOccupancy else { continue }
            result.logWeights[c] = Float(log(n / total))
            let base = c * dimension
            for d in 0..<dimension {
                let mean = sums[base + d] / n
                let variance = squares[base + d] / n - mean * mean
                result.means[base + d] = Float(mean)
                result.variances[base + d] = max(Float(variance), varianceFloor[d])
            }
        }
        result.refresh()
        return result
    }
}
