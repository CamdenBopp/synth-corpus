import Foundation
import SynthText

extension Synthesizer {
    /// Hybrid selection with gentle vowel leveling and selective treble control.
    @discardableResult
    public mutating func useRefinedSettings() -> Bool {
        guard useHybridSettings() else { return false }
        refineVoice = true
        selector.weights.codaVoicing = 6
        return true
    }

    /// Preserve a full prefix vowel before "read". Leave alternative user
    /// pronunciations alone. A weak AH here often sounds like "and read".
    static func clarifyPrefix(_ phrases: inout [PhonemizedPhrase]) {
        for i in phrases.indices {
            for j in phrases[i].words.indices where phrases[i].words[j].text == "unread" {
                let word = phrases[i].words[j]
                if word.phones == [StressedPhone(.AH, stress: 0), StressedPhone(.N),
                                   StressedPhone(.R), StressedPhone(.EH, stress: 1), StressedPhone(.D)] {
                    phrases[i].words[j].phones[0].stress = 2
                }
            }
        }
    }

    /// A symmetric low-pass and its complementary high band sum to the
    /// input with no delay. Keep bass intact when taming sharp consonants.
    static func balanceVoice(_ x: inout [Float], phones: [TargetPhone], edges: [Int], rate: Double) {
        guard edges.count == phones.count + 1, edges.first == 0, edges.last == x.count,
              rate >= 8000, x.count >= 5, zip(edges, edges.dropFirst()).allSatisfy({ $0 <= $1 }) else { return }
        let input = x
        let step = max(1, Int((rate / 22050).rounded()))
        func treble(_ i: Int) -> Float {
            guard i >= 2*step, i+2*step < input.count else { return 0 }
            let near = input[i-step] + input[i+step]
            let far = input[i-2*step] + input[i+2*step]
            return (10*input[i] - 4*near - far) / 16
        }
        var levels = [Float](repeating: -100, count: phones.count)
        var bright = levels
        var vowels = [Int]()
        for i in phones.indices {
            let span = edges[i]..<edges[i+1]
            guard !span.isEmpty else { continue }
            var energy: Float = 0, high: Float = 0
            for k in span {
                energy += input[k]*input[k]
                let h = treble(k)
                high += h*h
            }
            levels[i] = 10*log10(max(1e-10, energy/Float(span.count)))
            bright[i] = 10*log10(max(1e-10, high/Float(span.count)))
            if phones[i].phone.isVowel, levels[i] > -34, span.count >= Int(rate*0.025) {
                vowels.append(i)
            }
        }
        guard !vowels.isEmpty else { return }
        var gains = [Float](repeating: 0, count: phones.count)
        var cuts = gains
        for (index,i) in vowels.enumerated() {
            // Compare nuclei in the same phrase. Do not chase pitch pulses,
            // intentionally weak syllables, or the decay at a phrase end.
            let neighbors = vowels[max(0,index-4)...min(vowels.count-1,index+4)].filter { j in
                !phones[min(i,j)...max(i,j)].contains { $0.phone == .sil }
            }
            guard neighbors.count >= 3 else { continue }
            let median = neighbors.map { levels[$0] }.sorted()[neighbors.count/2]
            let delta = levels[i] - median
            if delta > 2 {
                gains[i] = -min(5.5, (delta-2)*0.56)
            } else if delta < -3, phones[i].stress != 0, phones[i].position?.finalSyllable != true {
                gains[i] = min(2.2, (-delta-3)*0.4)
            }
            // Attenuate unusually bright vowels without lifting breath noise.
            cuts[i] = min(2.8, max(0, (bright[i]-levels[i]+16)*0.45))
        }
        for i in phones.indices {
            let p = phones[i].phone
            switch p {
            case .S, .SH:
                cuts[i] = min(3.8, max(0, (bright[i]+32)*0.42))
            case .K, .T:
                let final = i+1 < phones.count && phones[i+1].word != phones[i].word
                cuts[i] = min(final ? 2.6 : 1.2, max(0, (bright[i]+49)*0.2))
                // A long closure hides the short release in average energy.
                if p == .K, final, phones[i+1].phone == .sil,
                   edges[i+1]-edges[i] > Int(0.10*rate), levels[i] > -48 {
                    cuts[i] = max(cuts[i], 2)
                    gains[i] = -1.2
                }
            case .V where i > 0 && phones[i-1].phone.isVowel && levels[i] > -48:
                gains[i] = min(3.5, max(0, (levels[i-1]-levels[i]-14)*0.5))
            default: break
            }
        }
        // Smooth across vowel boundaries. Keep sibilant and release changes
        // inside their own spans. Interpolate gain, never the waveform.
        let ramp = max(1, Int(rate * 0.022))
        for i in phones.indices {
            let span = edges[i]..<edges[i+1]
            guard !span.isEmpty else { continue }
            let vowel = phones[i].phone.isVowel
            let left = vowel && i > 0 && phones[i-1].phone.isVowel ? (gains[i-1]+gains[i])/2 : 0
            let right = vowel && i+1 < phones.count && phones[i+1].phone.isVowel ? (gains[i+1]+gains[i])/2 : 0
            guard gains[i] != 0 || cuts[i] != 0 || left != 0 || right != 0 else { continue }
            let fade = max(1, min(span.count/2, vowel ? ramp : Int(rate*0.007)))
            let gain = pow(10, gains[i]/20)
            let start = pow(10, left/20), end = pow(10, right/20)
            let removal = 1 - pow(10, -cuts[i]/20)
            for k in span {
                let a = k-span.lowerBound, b = span.upperBound-1-k
                let t = Float(min(fade, a, b))/Float(fade)
                let mix = t*t*(3-2*t)
                let edge = a < b ? start : end
                let y = (input[k]-removal*mix*treble(k)) * (edge + (gain-edge)*mix)
                x[k] = min(1, max(-1, y))
            }
        }
    }
}
