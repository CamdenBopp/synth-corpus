import Foundation
import SynthText

/// Speaker-specific spectral predictions at the two phone centres of a diphone.
/// Learn only from intact runs. Smooth a sparse triphone towards its left and
/// right contexts and the stress-specific phone mean. All sums are accumulated
/// in database order. No dictionary iteration influences a prediction.
struct AcousticTargets: Sendable {
    typealias Vector = SIMD16<Float>
    static let width = JoinFeatures.cepstrumCount

    static func vector(_ c: Cepstrum) -> Vector {
        var v = Vector.zero
        for k in 0..<width { v[k] = c[k] }
        return v
    }

    struct Mean: Sendable {
        var sum = Vector.zero
        var n: Float = 0
        mutating func add(_ v: Vector) { sum += v; n += 1 }
        func smooth(_ prior: Vector, _ strength: Float) -> Vector {
            (sum + prior * strength) / (n + strength)
        }
    }

    struct Key: Hashable, Sendable {
        let phone: Int, before: Int, after: Int
        init(_ p: Int, _ a: Int = -1, _ b: Int = -1) {
            phone = p; before = a; after = b
        }
    }

    // Some voiced fricatives retain detectable pitch while their audible
    // friction has already decayed into a stop closure. Keep a sparse table
    // of weak outgoing halves, relative to this speaker's own V distribution.
    private(set) var weakCoda: [Int: Float] = [:]
    // One ambiguity penalty per half, indexed like the unit database.
    // Filled lazily so earlier presets keep their original load time.
    private(set) var ambiguity: [SIMD2<Float>] = []
    private var means = [Key: Mean]()
    private var stress = [Mean](repeating: Mean(), count: Phone.allCases.count * 4)
    private var scale = [Vector](repeating: .zero, count: Phone.allCases.count)

    init(_ db: UnitDatabase, phoneScales: [[Float]]) {
        let units = db.units
        var squares = scale
        var friction = [(index: Int, power: Float)]()
        for i in units.indices.dropFirst() {
            let u = units[i], previous = units[i-1]
            guard u.follows(previous), u.left == previous.right, u.left != .sil else { continue }
            if u.left == .V, u.boundary > u.start + 8, u.boundary <= db.pool.count {
                let x = db.pool.floats(u.start..<u.boundary)
                var energy: Float = 0
                for j in x.indices.dropFirst() {
                    let d = x[j] - x[j-1]
                    energy += d * d
                }
                friction.append((i, energy / Float(x.count - 1)))
            }
            let p = u.left.index, a = previous.left.index, b = u.right.index
            let v = Self.vector(u.startJoin.cepstrum)
            means[Key(p), default: Mean()].add(v)
            means[Key(p, a), default: Mean()].add(v)
            means[Key(p, -1, b), default: Mean()].add(v)
            means[Key(p, a, b), default: Mean()].add(v)
            stress[DurationModel.stressKey(u.left, u.context.leftStress)].add(v)
            squares[p] += v * v
        }
        if friction.count >= 20 {
            let median = friction.map { $0.power }.sorted()[friction.count / 2]
            let floor = median * 0.125
            for (index, power) in friction where power < floor {
                weakCoda[index] = min(1, log2(floor / max(power, 1e-12)) / 4)
            }
        }
        // Residual variance within recorded triphones, pooled by centre phone.
        // Shrink toward the overall variance to keep rare contexts well behaved.
        var explained = scale
        var bins = [Int](repeating: 0, count: scale.count)
        for key in means.keys.sorted(by: { ($0.phone,$0.before,$0.after) < ($1.phone,$1.before,$1.after) })
            where key.before >= 0 && key.after >= 0 {
            guard let m = means[key] else { continue }
            explained[key.phone] += m.sum * (m.sum / m.n)
            bins[key.phone] += 1
        }
        for p in scale.indices {
            let n = (means[Key(p)]?.n ?? 0) - Float(bins[p])
            guard n > 8 else { continue }
            for k in 0..<Self.width {
                let prior = max(0.001, phoneScales[p][k])
                let variance = max(0, squares[p][k] - explained[p][k]) / n
                let sigma = sqrt(0.35 * prior * prior + 0.65 * variance)
                scale[p][k] = (k == 0 ? 0.65 : 1) / sigma
            }
        }
    }

    /// Compare an observed centre with competing phone classes in this
    /// speaker's cepstral space. Exclude energy so raising volume alone can
    /// never make a consonant more distinct. Ignore sparsely observed classes.
    mutating func prepareContrast(_ db: UnitDatabase, globalScale: [Float]) {
        guard ambiguity.isEmpty else { return }
        var weights = Vector.zero
        for k in 1..<Self.width { weights[k] = 1 / max(0.001, globalScale[k]) }
        let prototypes: [(Phone, Vector)] = Phone.allCases.compactMap { p in
            guard p != .sil, let m = means[Key(p.index)], m.n >= 40 else { return nil }
            return (p, m.sum * weights / m.n)
        }
        let centers = Dictionary(uniqueKeysWithValues: prototypes)
        func penalty(_ p: Phone, _ c: Cepstrum) -> Float {
            guard !p.isVowel, let center = centers[p] else { return 0 }
            let v = Self.vector(c) * weights
            let diff = center - v
            let own = (diff * diff).sum()
            var best = own
            for (q, prototype) in prototypes where q != p {
                let d = prototype - v
                best = min(best, (d*d).sum())
            }
            return min(2, (own - best) / Float(Self.width - 1))
        }
        ambiguity = db.units.map { u in
            SIMD2(penalty(u.left, u.startJoin.cepstrum), penalty(u.right, u.endJoin.cepstrum))
        }
    }

    struct Edge: Sendable {
        let mean, scale: Vector
        func residual(_ c: Cepstrum) -> Vector { (AcousticTargets.vector(c) - mean) * scale }
    }

    func predict(_ phone: Phone, _ stressDigit: Int?, _ before: Phone?, _ after: Phone?) -> Edge {
        let p = phone.index
        guard phone != .sil, let base = means[Key(p)] else { return Edge(mean: .zero, scale: .zero) }
        let center = base.sum / base.n
        let stressed = stress[DurationModel.stressKey(phone, stressDigit)].smooth(center, 20)
        let a = before?.index ?? -1, b = after?.index ?? -1
        let left = means[Key(p,a)]?.smooth(center, 12) ?? center
        let right = means[Key(p,-1,b)]?.smooth(center, 12) ?? center
        let broad = (left + right) * 0.5
        let local = means[Key(p,a,b)]?.smooth(broad, 10) ?? broad
        return Edge(mean: local + (stressed - center) * 0.5, scale: scale[p])
    }

    struct Pair: Sendable {
        let start, end: Edge
        func cost(_ u: DiphoneUnit) -> Float {
            let a = start.residual(u.startJoin.cepstrum), b = end.residual(u.endJoin.cepstrum)
            let delta = b - a
            // Penalize an atypical spectral transition as well as its endpoints.
            return (a*a + b*b + delta*delta*0.25).sum() / Float(AcousticTargets.width)
        }
    }
    func predict(_ t: DiphoneTarget) -> Pair {
        Pair(start: predict(t.left,t.context.leftStress,t.previous,t.right),
             end: predict(t.right,t.context.rightStress,t.left,t.next))
    }
    func seam(_ a: DiphoneUnit, _ b: DiphoneUnit) -> Float {
        guard a.right == b.left && a.right != .sil else { return 0 }
        let d = (Self.vector(a.endJoin.cepstrum) - Self.vector(b.startJoin.cepstrum)) * scale[a.right.index]
        // Two independent tokens have twice the within-context variance.
        return max(0, (d*d).sum() / Float(2 * Self.width) - 0.75)
    }
}
