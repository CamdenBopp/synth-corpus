import Foundation
import SynthText

extension Synthesizer {
    /// The fitted quality and seam terms are optional for older voice files.
    public mutating func useCadenceSettings(rate: Double = 1) {
        useFlowSettings()
        selector.weights.spectralTarget = 1.45
        selector.weights.unitQuality = 1.5
        // At higher playback rates, favor acoustic continuity at joins.
        // At conversational rates, favor longer runs of original speech.
        selector.weights.learnedJoin = rate >= 1.4 ? 0.65 : 0
        selector.weights.recordedRun = rate >= 1.4 ? 0 : 0.48
        selector.weights.onsetContext = 3
        selector.weights.liquidTiming = 28
        concatenator.protectFricativeOnsets = true
        adaptiveConsonants = true
    }

    /// Compare the strongest 5 ms release against a speech reference. A
    /// difference signal tracks fast bursts even in a mostly silent stop.
    static func shapeConsonants(_ samples: inout [Float], phones: [TargetPhone], edges: [Int],
                                rate: Double, maximumBoost: Float) {
        guard edges.count == phones.count + 1, edges.first == 0, edges.last == samples.count,
              zip(edges, edges.dropFirst()).allSatisfy({ $0 <= $1 }), rate > 0 else { return }
        let block = max(1, Int(rate * 0.005)), frame = block * 4
        guard samples.count >= frame, phones.contains(where: { $0.phone.isVowel }) else { return }
        func db(_ power: Float) -> Float { 10 * log10(max(1e-10, power)) }
        var levels = [Float]()
        for i in stride(from: 0, through: samples.count-frame, by: frame) {
            let energy = samples[i..<i+frame].reduce(Float.zero) { $0 + $1 * $1 }
            levels.append(db(energy / Float(frame)))
        }
        levels.sort()
        // In a short prompt one sustained consonant can dominate that
        // percentile. Bound it by the strongest voiced vowel frame.
        var vowelPeak: Float = -100
        for i in phones.indices where phones[i].phone.isVowel {
            let width = min(frame, edges[i+1] - edges[i])
            guard width >= block else { continue }
            for j in stride(from: edges[i], through: edges[i+1]-width, by: block) {
                let energy = samples[j..<j+width].reduce(Float.zero) { $0 + $1 * $1 }
                vowelPeak = max(vowelPeak, db(energy / Float(width)))
            }
        }
        let reference = min(levels[levels.count * 85 / 100], vowelPeak + 3)
        guard reference > -54 else { return }
        for i in phones.indices {
            let phone = phones[i].phone
            let final = i+1 == phones.count || phones[i].word != phones[i+1].word
            let stop = final && phones[i].word != nil && (phone == .D || phone == .T)
            guard stop || phone == .S || phone == .SH || phone == .Z || phone == .K ||
                    phone == .T || phone == .P else { continue }
            let span = edges[i]..<edges[i+1]
            guard span.count > block else { continue }
            var peak: Float = 0, power: Float = 0
            for j in span {
                let x = samples[j]
                peak = max(peak, abs(x))
                power += x*x
            }
            var maximum: Float = 0
            for j in stride(from: span.lowerBound, to: span.upperBound-block, by: max(1,block/2)) {
                var e: Float = 0
                for k in j..<(j+block) {
                    let d = samples[k+1]-samples[k]
                    e += d*d
                }
                maximum = max(maximum, e)
            }
            let relative = db(maximum / Float(block)) - reference
            let average = db(power / Float(span.count)) - reference
            // Only weak, audible stops get extra gain. Never amplify silence.
            var gain: Float = 0
            if stop && average > -35 && maximum > 0 {
                let headroom = 20 * log10(0.94 / max(peak, 1e-6))
                gain = max(0, min(maximumBoost, -12-average, 3-relative, headroom))
            }
            if relative > 7 { gain = -min(5, relative-7) }
            if abs(gain) > 0.05 {
                applyGain(&samples, spans: [span], db: gain, rampSeconds: 0.003, sampleRate: rate)
            }
        }
    }
}

extension UnitSelector {
    /// Add intact words and adjacent word pairs to the diphone lattice.
    /// An internal anchor can rescue the beginning of a run that lost the
    /// first shortlist. The search can still leave a run at any phone.
    func recordedRuns(_ targets: [DiphoneTarget]) -> [[Int32]] {
        let units = database.units
        var seeds = [[Int32]](repeating: [], count: targets.count)
        guard weights.recordedRun > 0, database.wordKeys.count == 2*units.count else { return seeds }
        func offer(_ start: Int, _ end: Int) {
            guard (2...14).contains(end-start) else { return }
            var anchor = start
            func candidates(_ i: Int) -> [Int32] {
                database.candidates(targets[i].left, targets[i].right)
            }
            for i in start+1..<end where candidates(i).count < candidates(anchor).count { anchor = i }
            var matches: [(Int, Float)] = []
            for index in candidates(anchor) {
                let first = Int(index) - (anchor-start)
                guard first >= 0, first + (end-start) <= units.count else { continue }
                var cost: Float = 0
                var valid = true
                for j in start..<end {
                    let t = targets[j], k = first + j - start
                    let u = units[k]
                    guard u.left == t.left, u.right == t.right,
                          u.context.wordBoundary == t.context.wordBoundary,
                          database.wordKeys[2*k] == t.leftWord, database.wordKeys[2*k+1] == t.rightWord,
                          k == first || u.follows(units[k-1]) else { valid = false; break }
                    cost += targetCost(Int32(k), t)
                }
                if valid { matches.append((first, cost)) }
            }
            matches.sort { $0.1 != $1.1 ? $0.1 < $1.1 : $0.0 < $1.0 }
            for (first, _) in matches.prefix(3) {
                for j in start..<end { seeds[j].append(Int32(first + j-start)) }
            }
        }
        var previousStart: Int?
        for start in targets.indices where targets[start].beginsWord && targets[start].left != .sil {
            var end = start
            while end < targets.count && !targets[end].context.wordBoundary && targets[end].right != .sil { end += 1 }
            offer(start, end)
            if let previousStart, start > 0, targets[start-1].left != .sil { offer(previousStart, end) }
            previousStart = start
        }
        return seeds
    }
}

extension IntonationModel {
    /// Keep separate baselines for sentences, clauses and words. Shrink
    /// unusually large changes of register across commas. Preserve the
    /// learned within-word contour and the renderer's yes/no end rule.
    func groupedTargets(_ phrases: [PhonemizedPhrase], spread: Float) -> [Float?] {
        var values = Self.features(phrases).map { tree.predict($0) }
        var cursor = 0
        var sentence = [Range<Int>]()
        var words = [Range<Int>]()
        func mean(_ range: Range<Int>) -> Float {
            let known = values[range].compactMap { $0 }
            return known.reduce(0,+) / Float(max(1, known.count))
        }
        for (i, phrase) in phrases.enumerated() {
            let start = cursor
            for word in phrase.words {
                let n = word.phones.filter { $0.phone.isVowel }.count
                if n > 0 { words.append(cursor..<cursor+n) }
                cursor += n
            }
            sentence.append(start..<cursor)
            guard phrase.ending != .minor || i == phrases.count-1 else { continue }
            let baseline = mean(sentence[0].lowerBound..<cursor)
            for clause in sentence {
                let center = mean(clause)
                let offset = max(-2, min(2, center-baseline))
                for word in words where clause.contains(word.lowerBound) {
                    let accent = mean(word)
                    let prominence = max(-3, min(3, spread*(accent-center)))
                    for j in word {
                        if let tone = values[j] {
                            values[j] = baseline + offset + prominence + (tone-accent)
                        }
                    }
                }
            }
            sentence.removeAll(keepingCapacity: true)
            words.removeAll(keepingCapacity: true)
        }
        return values.map { $0.map { referenceHz * pow(2, $0/12) } }
    }
}
