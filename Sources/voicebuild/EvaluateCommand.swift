import Foundation
import SynthDSP
import SynthText
import SynthVoice

/// voicebuild evaluate <voice dir> <cmudict.dict> <lts.plist> <corpus dir> <alignments.tsv> <out.tsv>
///     [--every N | --questions] [--limit N] [--keep-held-out] [--audio <dir> <alignments.tsv>] [--set name=value]...
/// Holds out every Nth corpus utterance (default 64th), removes its units
/// from the voice so it cannot be copied, synthesizes its text, and scores
/// the result against the real recording: word timing, per-word pitch,
/// MFCC distance after time warping, and pitch jumps. One row per sentence
/// in out.tsv; means on stdout.
func evaluateCommand(_ arguments: [String]) throws {
    var arguments = arguments
    let overrides = try takeOverrides(&arguments)
    func option(_ name: String, default value: Int) throws -> Int {
        guard let i = arguments.firstIndex(of: name) else { return value }
        guard i + 1 < arguments.count, let v = Int(arguments[i + 1]), v > 0 else { throw UsageError() }
        arguments.removeSubrange(i...(i + 1))
        return v
    }
    let every = try option("--every", default: 64)
    // --offset N holds out utterances N, N + every, ... (default every / 2),
    // so several offsets give disjoint held-out folds.
    let offset = try option("--offset", default: every / 2) % every
    let limit = try option("--limit", default: Int.max)
    // Sanity check: keep the held-out units, so synthesis can copy the
    // original recording and every distance should collapse toward zero.
    let keepHeldOut = arguments.contains("--keep-held-out")
    arguments.removeAll { $0 == "--keep-held-out" }
    // Hold out every question (text with "?") instead of every Nth utterance.
    let questions = arguments.contains("--questions")
    arguments.removeAll { $0 == "--questions" }
    // Score rendered audio from elsewhere (a reference voice) instead of
    // synthesizing: <dir>/wavs/<id>.wav, with word timings from its alignments.
    var external: (wavs: URL, words: [String: [ReferenceComparison.TimedWord]])?
    if let i = arguments.firstIndex(of: "--audio") {
        guard i + 2 < arguments.count else { throw UsageError() }
        let text = try String(contentsOf: URL(filePath: arguments[i + 2]), encoding: .utf8)
        external = (URL(filePath: arguments[i + 1]).appending(path: "wavs"), timedWords(text) { _ in true })
        arguments.removeSubrange(i...(i + 2))
    }
    // Write each synthesized sentence to <dir>/NNN.wav (1-based, in scoring
    // order) and its text to <dir>/refs.txt, for a recognition test.
    var save: URL?
    if let i = arguments.firstIndex(of: "--save") {
        guard i + 1 < arguments.count else { throw UsageError() }
        save = URL(filePath: arguments[i + 1])
        arguments.removeSubrange(i...(i + 1))
    }
    // --save-rate R speeds the saved audio up by R with the speech
    // extension's time stretcher (VoiceOver sends 1.6), so fast speech can be
    // recognised; the metrics still use the unstretched audio.
    var saveRateOption = 1.0
    if let i = arguments.firstIndex(of: "--save-rate") {
        guard i + 1 < arguments.count, let r = Double(arguments[i + 1]), r > 0 else { throw UsageError() }
        saveRateOption = r
        arguments.removeSubrange(i...(i + 1))
    }
    // --pause-share P (with --save-rate) first removes share P of every
    // pause inside the sentence, then stretches the rest by whatever rate
    // keeps the total at 1 / R of the original: pauses shrink more than speech.
    var pauseShareOption = 0.0
    if let i = arguments.firstIndex(of: "--pause-share") {
        guard i + 1 < arguments.count, let p = Double(arguments[i + 1]), (0..<1).contains(p) else { throw UsageError() }
        pauseShareOption = p
        arguments.removeSubrange(i...(i + 1))
    }
    // --consonant-rate C (with --save-rate R) speeds consonants up by only
    // C and vowels and pauses by whatever keeps the sentence at 1 / R of
    // its length (MACH1-style nonuniform compression).
    var consonantRateOption = 0.0
    if let i = arguments.firstIndex(of: "--consonant-rate") {
        guard i + 1 < arguments.count, let c = Double(arguments[i + 1]), c >= 1 else { throw UsageError() }
        consonantRateOption = c
        arguments.removeSubrange(i...(i + 1))
    }
    // --suspect <gop.tsv.phones> <percentile> <weight>: penalise units whose
    // source phones scored below that percentile in their own recording.
    var suspect: (url: URL, percentile: Double, weight: Float)?
    if let i = arguments.firstIndex(of: "--suspect") {
        guard i + 3 < arguments.count, let p = Double(arguments[i + 2]), let w = Float(arguments[i + 3]) else { throw UsageError() }
        suspect = (URL(filePath: arguments[i + 1]), p, w)
        arguments.removeSubrange(i...(i + 3))
    }
    let stretcher = TimeStretcher()
    let (saveRate, consonantRate, pauseShare) = (saveRateOption, consonantRateOption, pauseShareOption)
    @Sendable func nonuniform(_ audio: MonoAudio, phones: [Phone], edges: [Int]) -> MonoAudio {
        let n = audio.samples.count
        let isConsonant = phones.map { !$0.isVowel && $0 != .sil }
        var consonant = 0
        for k in phones.indices where isConsonant[k] && k + 1 < edges.count { consonant += edges[k + 1] - edges[k] }
        let target = Double(n) / saveRate, rest = Double(n - consonant)
        let restOut = target - Double(consonant) / consonantRate
        guard restOut > 0, rest / restOut >= 1 else { return stretcher.stretch(audio, rate: saveRate) }
        let restRate = rest / restOut
        var anchors: [(input: Int, output: Int)] = [(0, 0)]
        var out = 0.0
        for k in phones.indices where k + 1 < edges.count {
            let a = min(edges[k], n), b = min(edges[k + 1], n)
            guard b > a else { continue }
            out += Double(b - a) / (isConsonant[k] ? consonantRate : restRate)
            anchors.append((b, Int(out.rounded())))
        }
        if let last = anchors.last, last.input < n { anchors.append((n, Int((out + Double(n - last.input) / restRate).rounded()))) }
        return stretcher.stretch(audio, anchors: anchors)
    }
    @Sendable func saved(_ audio: MonoAudio, inner: [Range<Int>] = []) -> MonoAudio {
        guard saveRate != 1 else { return audio }
        guard pauseShare > 0, !inner.isEmpty else { return stretcher.stretch(audio, rate: saveRate) }
        var kept: [Float] = []
        var from = 0
        for span in inner.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            let cut = Int(Double(span.count) * pauseShare), start = span.lowerBound + (span.count - cut) / 2
            guard cut > 0, start >= from else { continue }
            kept += audio.samples[from..<start]; from = start + cut
        }
        kept += audio.samples[from...]
        let target = Double(audio.samples.count) / saveRate
        let rate = max(1, Double(kept.count) / target)
        return stretcher.stretch(MonoAudio(samples: kept, sampleRate: audio.sampleRate), rate: rate)
    }
    guard arguments.count == 6 else { throw UsageError() }
    let corpus = URL(filePath: arguments[3])

    var texts: [String: String] = [:]
    for line in try String(contentsOf: corpus.appending(path: "metadata.csv"), encoding: .utf8).split(separator: "\n") {
        let f = line.split(separator: "|", omittingEmptySubsequences: false)
        if f.count >= 3 { texts[String(f[0])] = String(f[2]) }
    }
    // Held-out utterances, by alignment index (the units' utterance number).
    let alignmentText = try String(contentsOf: URL(filePath: arguments[4]), encoding: .utf8)
    var order: [String] = []
    for line in alignmentText.split(separator: "\n") where !line.hasPrefix("#") {
        let id = String(line.prefix { $0 != "\t" })
        if order.last != id { order.append(id) }
    }
    let isHeldOut = { (i: Int) in questions ? (texts[order[i]]?.contains("?") ?? false) : i % every == offset }
    let words = timedWords(alignmentText) { isHeldOut($0) }
    let ids = order
    let heldOut = Set(ids.indices.filter(isHeldOut).map(Int32.init))
    let realPhones = alignedPhones(alignmentText)

    var (synthesizer, _) = try VoiceLoader.load(voice: URL(filePath: arguments[0]), lexicon: URL(filePath: arguments[1]),
                                                letterToSound: URL(filePath: arguments[2]))
    let full = synthesizer.selector.database
    let reduced = full.filtered { keepHeldOut || !heldOut.contains($0.utterance) }
    synthesizer.selector = UnitSelector(database: reduced)
    synthesizer.concatenator = Concatenator(database: reduced)
    try apply(overrides, to: &synthesizer)
    if let suspect {
        synthesizer.selector.unitPenalty = SuspectUnits.penalties(database: synthesizer.selector.database,
            gopPhones: try String(contentsOf: suspect.url, encoding: .utf8),
            alignments: try String(contentsOf: URL(filePath: arguments[4]), encoding: .utf8), percentile: suspect.percentile, weight: suspect.weight)
        let n = synthesizer.selector.unitPenalty.filter { $0 > 0 }.count
        print("suspect units: \(n) of \(synthesizer.selector.unitPenalty.count)")
    }
    print("held out \(heldOut.count) utterances; voice keeps \(reduced.units.count) of \(full.units.count) units")

    let rate = full.sampleRate
    guard let mfcc = MFCCExtractor(configuration: .init(sampleRate: rate)) else { throw UsageError() }
    let stride = mfcc.configuration.featureCount, cepstra = mfcc.configuration.cepstra
    var trackerConfiguration = EpochTracker.Configuration()
    trackerConfiguration.minimumFrequency = 60
    let tracker = EpochTracker(configuration: trackerConfiguration)
    func f0(_ audio: MonoAudio) -> [(time: Double, hz: Double?)] {
        tracker.track(audio).frames.map { (time: $0.time, hz: $0.frequency) }
    }

    let chosen = Array(ids.enumerated().filter { heldOut.contains(Int32($0.offset)) }.map(\.element).prefix(limit))
    if let save {
        try FileManager.default.createDirectory(at: save, withIntermediateDirectories: true)
        try (chosen.map { texts[$0] ?? "" }.joined(separator: "\n") + "\n").write(to: save.appending(path: "refs.txt"), atomically: true, encoding: .utf8)
    }
    let rows = Slots<String>(count: chosen.count)
    let scores = Slots<ReferenceComparison.Scores>(count: chosen.count)
    // Spectral steps by phone: across our joins, and mid-phone in the real recording.
    let joinSteps = Slots<[(phone: String, step: Double)]>(count: chosen.count)
    // Per sentence: each word's text and the (phone, step) of joins inside it.
    let wordJoins = Slots<[(text: String, joins: [(phone: String, step: Double)])]>(count: chosen.count)
    let naturalSteps = Slots<[(phone: String, step: Double)]>(count: chosen.count)
    let controlSteps = Slots<[(phone: String, step: Double)]>(count: chosen.count)
    // Per join: its phone key, step, and the distance between the mean
    // vowel spectra of the two units' chapters (recording sessions).
    let chapterJoins = Slots<[(phone: String, step: Double, chapters: Double)]>(count: chosen.count)
    let chapterOf: [Int32: String] = Dictionary(uniqueKeysWithValues: ids.enumerated().map { (Int32($0.offset), String($0.element.prefix { $0 != "-" })) })
    var chapterMeans: [String: [Double]] = [:]
    do {
        var sums: [String: [Double]] = [:], counts: [String: Double] = [:]
        for u in full.units where u.left.isVowel {
            guard let c = chapterOf[u.utterance] else { continue }
            var v = sums[c] ?? [Double](repeating: 0, count: JoinFeatures.cepstrumCount)
            for k in v.indices { v[k] += Double(u.startJoin.cepstrum[k]) }
            sums[c] = v; counts[c, default: 0] += 1
        }
        for (c, v) in sums { chapterMeans[c] = v.map { $0 / (counts[c] ?? 1) } }
    }
    let means = chapterMeans
    let voiceUnits = reduced.units
    // Pitch steps (semitones, absolute) across joins and mid-phone in real speech.
    let joinPitchSteps = Slots<[Double]>(count: chosen.count)
    let naturalPitchSteps = Slots<[Double]>(count: chosen.count)
    @Sendable func pitchStep(_ frames: [(time: Double, hz: Double?)], at seconds: Double) -> Double? {
        let voiced = frames.compactMap { f in f.hz.map { (time: f.time, hz: $0) } }
        guard let a = ReferenceComparison.medianF0(voiced, from: seconds - 0.025, to: seconds - 0.005),
              let b = ReferenceComparison.medianF0(voiced, from: seconds + 0.005, to: seconds + 0.025) else { return nil }
        return abs(12 * log2(b / a))
    }
    let hop = mfcc.configuration.hop, stepSpan = 2
    DispatchQueue.concurrentPerform(iterations: chosen.count) { k in
        let id = chosen[k]
        guard let text = texts[id], let realWords = words[id],
              let real = try? MonoAudio(contentsOf: corpus.appending(path: "wavs/\(id).wav")) else { return }
        var spoken: [ReferenceComparison.TimedWord] = []
        let audio: MonoAudio
        if let external {
            guard let a = try? MonoAudio(contentsOf: external.wavs.appending(path: "\(id).wav")), let w = external.words[id] else { return }
            audio = a; spoken = w
            if let save { try? saved(audio).write(to: save.appending(path: String(format: "%03d.wav", k + 1))) }
        } else {
            let result = synthesizer.synthesize(text)
            for (w, word) in result.words.enumerated() {
                guard let first = result.phones.firstIndex(where: { $0.word == w }),
                      let last = result.phones.lastIndex(where: { $0.word == w }) else { continue }
                spoken.append(.init(text: word.text, start: result.phoneEdges[first], end: result.phoneEdges[last + 1]))
            }
            audio = result.audio
            if let save {
                let inner = result.phones.indices.dropFirst().dropLast()
                    .filter { result.phones[$0].phone == .sil && $0 + 1 < result.phoneEdges.count }
                    .map { result.phoneEdges[$0]..<result.phoneEdges[$0 + 1] }
                let fast = consonantRate > 0 && saveRate != 1
                    ? nonuniform(audio, phones: result.phones.map(\.phone), edges: result.phoneEdges) : saved(audio, inner: inner)
                try? fast.write(to: save.appending(path: String(format: "%03d.wav", k + 1)))
                try? writeTimings(result, to: save, number: k + 1)
            }
            let frames = mfcc.features(audio)
            let edges = result.phoneEdges
            // Joins moved to a phone's end are keyed "S|" and compared with
            // natural steps at the ends of that phone.
            let units = result.selection.units
            let joinPairs = units.indices.dropFirst().filter { !voiceUnits[Int(units[$0])].follows(voiceUnits[Int(units[$0 - 1])]) }
            chapterJoins.set(k, zip(joinPairs, result.joins.indices).compactMap { j, n in
                guard n < result.joinPhones.count,
                      let ca = chapterOf[voiceUnits[Int(units[j - 1])].utterance], let cb = chapterOf[voiceUnits[Int(units[j])].utterance],
                      let ma = means[ca], let mb = means[cb],
                      let d = ReferenceComparison.spectralStep(frames, stride: stride, count: cepstra, hop: hop, at: result.joins[n], span: stepSpan) else { return nil }
                let atBoundary = n < result.joinAtBoundary.count && result.joinAtBoundary[n]
                let distance = (1..<ma.count).map { (ma[$0] - mb[$0]) * (ma[$0] - mb[$0]) }.reduce(0, +).squareRoot()
                return (result.joinPhones[n].rawValue + (atBoundary ? "|" : ""), d, distance)
            })
            joinSteps.set(k, result.joins.indices.compactMap { n in
                guard n < result.joinPhones.count,
                      let d = ReferenceComparison.spectralStep(frames, stride: stride, count: cepstra, hop: hop, at: result.joins[n], span: stepSpan) else { return nil }
                let atBoundary = n < result.joinAtBoundary.count && result.joinAtBoundary[n]
                return (result.joinPhones[n].rawValue + (atBoundary ? "|" : ""), d)
            })
            if save != nil {
                var steps: [(phone: String, step: Double, at: Int)] = []
                for n in result.joins.indices where n < result.joinPhones.count {
                    guard let d = ReferenceComparison.spectralStep(frames, stride: stride, count: cepstra, hop: hop, at: result.joins[n], span: stepSpan) else { continue }
                    let atBoundary = n < result.joinAtBoundary.count && result.joinAtBoundary[n]
                    steps.append((result.joinPhones[n].rawValue + (atBoundary ? "|" : ""), d, result.joins[n]))
                }
                wordJoins.set(k, spoken.map { w in
                    (w.text, steps.filter { $0.at >= w.start && $0.at < w.end }.map { ($0.phone, $0.step) })
                })
            }
            // Control: middles of our phones that no join falls in.
            let joinedPhones = Set(result.joins.compactMap { t in edges.indices.dropLast().last(where: { edges[$0] <= t }) })
            controlSteps.set(k, result.phones.indices.compactMap { j in
                guard !joinedPhones.contains(j), result.phones[j].phone != .sil, j + 1 < edges.count,
                      let d = ReferenceComparison.spectralStep(frames, stride: stride, count: cepstra, hop: hop,
                                                               at: (edges[j] + edges[j + 1]) / 2, span: stepSpan) else { return nil }
                return (result.phones[j].phone.rawValue, d)
            })
            let syntheticPitch = f0(audio), realPitch = f0(real)
            joinPitchSteps.set(k, result.joins.compactMap { pitchStep(syntheticPitch, at: Double($0) / rate) })
            naturalPitchSteps.set(k, (realPhones[id] ?? []).compactMap { p in
                pitchStep(realPitch, at: Double((p.start + p.end) * 221 / 2) / rate)
            })
            let realFrames = mfcc.features(real)
            naturalSteps.set(k, (realPhones[id] ?? []).flatMap { p -> [(phone: String, step: Double)] in
                let name = String(p.phone.prefix { $0.isLetter })
                // Alignment frames are 221 samples; frames are centred on multiples of the hop.
                let middle = ReferenceComparison.spectralStep(realFrames, stride: stride, count: cepstra, hop: hop,
                                                              at: (p.start + p.end) * 221 / 2, span: stepSpan).map { (name, $0) }
                let end = ReferenceComparison.spectralStep(realFrames, stride: stride, count: cepstra, hop: hop,
                                                           at: p.end * 221 - 110, span: stepSpan).map { (name + "|", $0) }
                return [middle, end].compactMap { $0 }
            })
        }
        guard let s = ReferenceComparison.score(synthetic: spoken, real: realWords, sampleRate: rate,
                                                syntheticF0: f0(audio), realF0: f0(real),
                                                syntheticCepstra: mfcc.features(audio), realCepstra: mfcc.features(real),
                                                cepstrumStride: stride, cepstra: cepstra) else { return }
        scores.set(k, s)
        let fmt = { (v: Double?) in v.map { String(format: "%.4f", $0) } ?? "nan" }
        rows.set(k, [id, String(s.words), String(realWords.count), fmt(s.durationError), fmt(s.durationCorrelation),
                     fmt(s.pitchError), fmt(s.pitchCorrelation), fmt(s.melCepstralDistortion),
                     fmt(s.jumpsPerSecond), fmt(s.realJumpsPerSecond)].joined(separator: "\t"))
    }
    var out = "id\tmatched\twords\tduration_error\tduration_corr\tpitch_error\tpitch_corr\tmfcc_distance\tjumps_per_s\treal_jumps_per_s\n"
    for r in rows.values.compactMap({ $0 }) { out += r + "\n" }
    try out.write(to: URL(filePath: arguments[5]), atomically: true, encoding: .utf8)

    let all = scores.values.compactMap { $0 }
    func mean(_ v: [Double]) -> String { v.isEmpty ? "nan" : String(format: "%.3f", v.reduce(0, +) / Double(v.count)) }
    let matched = all.map(\.words).reduce(0, +), total = chosen.compactMap { words[$0]?.count }.reduce(0, +)
    print("scored \(all.count) of \(chosen.count) sentences, \(matched) of \(total) words matched")
    print("duration error (RMS log2) \(mean(all.map(\.durationError))), correlation \(mean(all.compactMap(\.durationCorrelation)))")
    print("pitch error (semitones) \(mean(all.compactMap(\.pitchError))), correlation \(mean(all.compactMap(\.pitchCorrelation)))")
    print("MFCC distance \(mean(all.compactMap(\.melCepstralDistortion)))")
    let spreads = all.compactMap(\.pitchSpreadRatio).sorted()
    if !spreads.isEmpty { print(String(format: "pitch spread, synthetic over real per-word pitch: median %.2f", spreads[spreads.count / 2])) }
    // Joins whose step exceeds 95% of natural mid-phone steps for that phone
    // (all phones pooled where a phone has fewer than 30 natural samples).
    let natural = naturalSteps.values.compactMap { $0 }.flatMap { $0 }
    let joined = joinSteps.values.compactMap { $0 }.flatMap { $0 }
    if !natural.isEmpty, !joined.isEmpty {
        func p95(_ v: [Double]) -> Double { let s = v.sorted(); return s[min(s.count - 1, Int(Double(s.count) * 0.95))] }
        let middles = natural.filter { !$0.phone.hasSuffix("|") }
        let pooled = p95(middles.map(\.step))
        var byPhone: [String: Double] = [:]
        for (phone, group) in Dictionary(grouping: natural, by: \.phone) where group.count >= 30 { byPhone[phone] = p95(group.map(\.step)) }
        let rough = joined.filter { $0.step > (byPhone[$0.phone] ?? pooled) }.count
        let control = controlSteps.values.compactMap { $0 }.flatMap { $0 }
        let controlRough = control.filter { $0.step > (byPhone[$0.phone] ?? pooled) }.count
        print(String(format: "control (our non-join phone middles): %.2f dB, rough %.1f%%",
                     control.map(\.step).reduce(0, +) / Double(max(1, control.count)), 100 * Double(controlRough) / Double(max(1, control.count))))
        var controlPhone: [String: (n: Int, rough: Int)] = [:]
        for j in control { controlPhone[j.phone, default: (0, 0)].n += 1; if j.step > (byPhone[j.phone] ?? pooled) { controlPhone[j.phone, default: (0, 0)].rough += 1 } }
        print("control rough by phone: " + controlPhone.sorted { $0.value.rough > $1.value.rough }.prefix(8).map { "\($0.key) \($0.value.rough)/\($0.value.n)" }.joined(separator: ", "))
        var classes: [String: (n: Int, rough: Int)] = [:]
        for j in joined {
            let p = Phone(rawValue: String(j.phone.prefix { $0.isLetter }))
            let c = p.map { $0.isVowel ? "vowel" : [.M, .N, .NG, .L, .R, .W, .Y].contains($0) ? "sonorant" : "obstruent" } ?? "other"
            classes[c, default: (0, 0)].n += 1
            if j.step > (byPhone[j.phone] ?? pooled) { classes[c, default: (0, 0)].rough += 1 }
        }
        var perPhone: [String: (n: Int, rough: Int)] = [:]
        for j in joined { perPhone[j.phone, default: (0, 0)].n += 1; if j.step > (byPhone[j.phone] ?? pooled) { perPhone[j.phone, default: (0, 0)].rough += 1 } }
        print("rough joins by phone: " + perPhone.sorted { $0.value.rough > $1.value.rough }.prefix(14).map { "\($0.key) \($0.value.rough)/\($0.value.n)" }.joined(separator: ", "))
        let cj = chapterJoins.values.compactMap { $0 }.flatMap { $0 }.sorted { $0.chapters < $1.chapters }
        if cj.count >= 3 {
            let third = cj.count / 3
            let parts = [cj[..<third], cj[third..<(2 * third)], cj[(2 * third)...]]
            print("rough joins by chapter distance (near, middle, far third): " + parts.map { part in
                let rough = part.filter { $0.step > (byPhone[$0.phone] ?? pooled) }.count
                return String(format: "%.1f%% (distance %.2f-%.2f)", 100 * Double(rough) / Double(part.count), part.first!.chapters, part.last!.chapters)
            }.joined(separator: ", "))
        }
        print("rough joins by class: " + classes.sorted { $0.key < $1.key }.map { String(format: "%@ %d/%d (%.1f%%)", $0.key, $0.value.rough, $0.value.n, 100 * Double($0.value.rough) / Double($0.value.n)) }.joined(separator: ", "))
        print(String(format: "join step %.2f dB over %d joins (natural mid-phone %.2f); rough joins %.1f%% (%d)",
                     joined.map(\.step).reduce(0, +) / Double(joined.count), joined.count,
                     middles.map(\.step).reduce(0, +) / Double(middles.count),
                     100 * Double(rough) / Double(joined.count), rough))
    }
    // Per word, for relating recognition errors to joins: sentence, word,
    // joins, rough joins (over the phone's natural 95th percentile).
    if let save, !natural.isEmpty {
        func p95(_ v: [Double]) -> Double { let s = v.sorted(); return s[min(s.count - 1, Int(Double(s.count) * 0.95))] }
        let pooled = p95(natural.filter { !$0.phone.hasSuffix("|") }.map(\.step))
        var byPhone: [String: Double] = [:]
        for (phone, group) in Dictionary(grouping: natural, by: \.phone) where group.count >= 30 { byPhone[phone] = p95(group.map(\.step)) }
        var lines = ["sentence\tword\tjoins\trough"]
        for k in chosen.indices {
            for w in wordJoins.values[k] ?? [] {
                lines.append("\(k + 1)\t\(w.text)\t\(w.joins.count)\t\(w.joins.filter { $0.step > (byPhone[$0.phone] ?? pooled) }.count)")
            }
        }
        try (lines.joined(separator: "\n") + "\n").write(to: save.appending(path: "words.tsv"), atomically: true, encoding: .utf8)
    }
    let jp = joinPitchSteps.values.compactMap { $0 }.flatMap { $0 }, np = naturalPitchSteps.values.compactMap { $0 }.flatMap { $0 }.sorted()
    if !jp.isEmpty, !np.isEmpty {
        let p95 = np[min(np.count - 1, Int(Double(np.count) * 0.95))]
        print(String(format: "join pitch step %.2f st over %d voiced joins (natural mid-phone %.2f, 95th pct %.2f); above it %.1f%%",
                     jp.reduce(0, +) / Double(jp.count), jp.count, np.reduce(0, +) / Double(np.count), p95,
                     100 * Double(jp.filter { $0 > p95 }.count) / Double(jp.count)))
    }
    print("pitch jumps per voiced second \(mean(all.map(\.jumpsPerSecond))) (real recordings \(mean(all.map(\.realJumpsPerSecond))))")
}

/// Words with sample spans, per utterance, from an alignments.tsv, for the
/// utterances whose position in the file `include` accepts.
func timedWords(_ text: String, include: (Int) -> Bool) -> [String: [ReferenceComparison.TimedWord]] {
    let hop = 221
    var words: [String: [ReferenceComparison.TimedWord]] = [:]
    var index = -1, last = ""
    for line in text.split(separator: "\n") where !line.hasPrefix("#") {
        let f = line.split(separator: "\t", omittingEmptySubsequences: false)
        guard f.count == 8, let start = Int(f[4]), let end = Int(f[7]) else { continue }
        let id = String(f[0])
        if id != last { index += 1; last = id }
        guard include(index), f[1] != "-", let w = Int(f[1]) else { continue }
        var list = words[id, default: []]
        if list.count == w { list.append(.init(text: String(f[2]), start: start * hop, end: end * hop)) }
        else if list.count == w + 1 { list[w].end = end * hop }
        else { continue }
        words[id] = list
    }
    return words
}
