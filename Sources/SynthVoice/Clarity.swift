import SynthDSP
import SynthText

extension Synthesizer {
    /// Deterministic acoustic targets and a context-normalized seam cost.
    /// The statistical model is fitted once per selector, outside the audio callback.
    public mutating func useClaritySettings() {
        useConnectedSettings()
        selector.prepareAcousticTargets()
        selector.weights.spectralTarget = 1.05
        selector.weights.spectralJoin = 0.85
        selector.weights.shortNucleus = 16
        selector.weights.duration = 4
        selector.weights.durationTolerance = 0.4
        selector.weights.join = 1.2
        selector.weights.splice = 1.65
        selector.weights.otherWord = 3.5
        selector.weights.unvoicedPitchMiss = 7
        selector.weights.pitch = 8.5
        selector.weights.codaVoicing = 8
        selector.weights.questionRiseWeight = 2
        selector.weights.bridgePitch = 7
        selector.beam = 55
        intonationSpread = 1.1
        clarityRate = 1
    }

    /// Protect word boundaries and keep sentence spacing consistent.
    public mutating func useFlowSettings() {
        useClaritySettings()
        selector.prepareContrast()
        selector.weights.contrast = 5
        selector.weights.articulation = 1
        selector.weights.wordEdges = 4
        flowEnabled = true
    }

    /// CMUdict uses different stress for email and e-mail. Use the
    /// compound pattern (EE-mail) for both spellings and their inflections,
    /// leaving user pronunciations with different phones or stress alone.
    static func compoundStress(_ phrases: inout [PhonemizedPhrase]) {
        let plain = [StressedPhone(.IY, stress: 0), StressedPhone(.M),
                     StressedPhone(.EY, stress: 1), StressedPhone(.L)]
        for i in phrases.indices {
            for j in phrases[i].words.indices {
                let w = phrases[i].words[j]
                guard ["email","emails","emailed","emailing"].contains(w.text),
                      w.phones.starts(with: plain) else { continue }
                phrases[i].words[j].phones[0].stress = 1
                phrases[i].words[j].phones[2].stress = 2
            }
        }
    }

    /// At faster rates, borrow a little time from long pauses and sustained
    /// phones to retain short cues. The requested total duration is unchanged.
    static func clarityAnchors(phones: [TargetPhone], edges: [Int], sampleRate: Double,
                               rate: Double, strength: Double) -> [(input: Int, output: Int)]? {
        guard rate > 1, rate <= 3, strength > 0, sampleRate > 0, edges.first == 0,
              edges.count == phones.count + 1, let total = edges.last, total > 0 else { return nil }
        let length = Int((Double(total) / rate).rounded())
        let blend = min(1, strength * min(1, (rate - 1) / 0.6))
        var desired = [Double]()
        var sum = 0.0
        for i in phones.indices {
            let n = Double(edges[i+1] - edges[i])
            guard n > 0 else { return nil }
            let duration = n / sampleRate
            let weight: Double
            if phones[i].phone == .sil {
                weight = duration > 0.16 ? 0.60 : 0.90
            } else if duration < 0.070 {
                weight = phones[i].phone.isVowel ? 1.08 : 1.14
            } else {
                weight = duration > 0.145 ? 0.95 : 1
            }
            sum += n * (1 + blend * (weight - 1))
            desired.append(sum)
        }
        // With much more silence than speech, never expand a phone at a fast rate.
        guard Double(length) * (1 + 0.14 * blend) <= sum else { return nil }
        var anchors = [(input: 0, output: 0)]
        for i in desired.indices {
            let position = Int((desired[i] / sum * Double(length)).rounded())
            guard position > anchors[i].output else { return nil }
            anchors.append((edges[i+1], position))
        }
        return anchors
    }

    public func audio(_ result: Result, atRate rate: Double) -> MonoAudio {
        guard rate != 1 else { return result.audio }
        var stretcher = TimeStretcher()
        // A 20 ms frame can bridge most of a short unstressed syllable.
        // Advance in smaller steps and limit how far the correlation
        // search can move a release away from its duration anchor.
        if flowEnabled, rate > 1, rate <= 3 {
            stretcher.windowSeconds = 0.016
            stretcher.toleranceSeconds = 0.006
        }
        if result.phoneEdges.last == result.audio.samples.count,
           let anchors = Self.clarityAnchors(phones: result.phones, edges: result.phoneEdges,
                                             sampleRate: result.audio.sampleRate, rate: rate, strength: clarityRate) {
            return stretcher.stretch(result.audio, anchors: anchors)
        }
        return stretcher.stretch(result.audio, rate: rate, guide: result.rateGuide)
    }
}
