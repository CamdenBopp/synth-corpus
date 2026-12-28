import Foundation
import SynthDSP
import SynthText

extension Synthesizer {
    /// A light reduction of lingering energy in synthesized speech, before
    /// rate conversion. This is an envelope estimate, not room deconvolution.
    static func reduceDecay(_ samples: inout [Float], phones: [TargetPhone],
                            edges: [Int], rate: Double, strength: Float) {
        guard strength.isFinite, strength > 0, rate >= 8000, rate <= 96000,
              edges.count == phones.count + 1, edges.first == 0,
              edges.last == samples.count, !samples.isEmpty,
              zip(edges, edges.dropFirst()).allSatisfy({ $0 <= $1 }) else { return }
        // Leave high-frequency articulation alone. Separate low harmonics
        // from formants so a disappearing vowel cannot pull down both bands.
        let low = BandSplit(cutoffHz: 900, taps: 49).split(samples, sampleRate: rate).low
        let body = BandSplit(cutoffHz: 2900, taps: 31).split(samples, sampleRate: rate).low
        let mid = zip(body, low).map { $0 - $1 }
        let hop = Int((rate * 0.005).rounded())
        let fade = max(1, Int(rate * 0.008))
        let amount = min(1, strength)
        // Isolate each continuous stretch of voiced speech. Reset at
        // consonant releases and pauses so the next attack starts clean.
        var i = 0
        func eligible(_ p: Phone) -> Bool { p.isVowel || UnitSelector.sonorants.contains(p) }
        while i < phones.count {
            guard eligible(phones[i].phone) else { i += 1; continue }
            let start = edges[i]
            repeat { i += 1 } while i < phones.count && eligible(phones[i].phone)
            let end = edges[i]
            guard end - start > 8*hop else { continue }
            func attenuation(_ band: [Float]) -> [Float] {
                // Overlapping 15 ms windows. Compare each to a decaying
                // envelope delayed 30 ms. Release before a new onset.
                var energy = [Float]()
                for t in stride(from: start, to: end, by: hop) {
                    let a = max(start, t-hop), b = min(end, t+2*hop)
                    var sum: Float = 0
                    for k in a..<b { sum += band[k]*band[k] }
                    energy.append(sum / Float(b-a))
                }
                var gain = [Float](repeating: 0, count: energy.count + 1)
                var history: Float = 0
                for j in 6..<energy.count {
                    history = max(history*0.80, energy[j-6])
                    let present = max(energy[j], energy[min(j+1, energy.count-1)])
                    let ratio = present / max(history, 1e-10)
                    let tail = max(0, min(1, (0.48-ratio)/0.44))
                    let confidence = min(1, history/0.001)
                    let desired = amount * confidence * tail
                    gain[j] = gain[j-1] + (desired - gain[j-1]) * (desired > gain[j-1] ? 0.42 : 0.8)
                }
                return gain
            }
            let bass = attenuation(low), presence = attenuation(mid)
            // Linear interpolation can anticipate a change by one hop.
            // Protect the full initial 30 ms, then ease in over one hop.
            let onset = start + 6*hop
            for k in onset..<end {
                let j = (k-start)/hop, w = Float((k-start)%hop)/Float(hop)
                let taper = Float(min(fade, end-1-k))/Float(fade) * Float(min(hop, k-onset))/Float(hop)
                let a = bass[j] + w*(bass[j+1]-bass[j])
                let b = presence[j] + w*(presence[j+1]-presence[j])
                let correction = taper * (a*low[k] + 0.75*b*mid[k])
                samples[k] = min(1, max(-1, samples[k]-correction))
            }
        }
    }
}
