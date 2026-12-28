import Foundation
import SynthDSP
import SynthText
import SynthVoice

/// voicebuild voice <corpus dir> <alignments.tsv> <out voice dir> [--pitch yin|reaper] [--pitch-floor Hz]
/// Cuts every aligned utterance into diphone units and writes units.bin and
/// pool.pcm (16-bit PCM of all source audio, in utterance order). Edge F0
/// comes from YIN unless --pitch reaper is given; --pitch-floor sets
/// REAPER's lowest F0 in Hz.
func voiceCommand(_ arguments: [String]) throws {
    var arguments = arguments
    var tracking = VoiceBuilder.PitchTracking.yin(YINPitchTracker())
    if let flag = arguments.firstIndex(of: "--pitch") {
        guard flag + 1 < arguments.count else { throw UsageError() }
        switch arguments[flag + 1] {
        case "yin": break
        case "reaper": tracking = .reaper(EpochTracker())
        default: throw UsageError()
        }
        arguments.removeSubrange(flag...(flag + 1))
    }
    if let flag = arguments.firstIndex(of: "--pitch-floor") {
        guard flag + 1 < arguments.count, let floor = Float(arguments[flag + 1]), floor > 0,
              case .reaper(var tracker) = tracking else { throw UsageError() }
        tracker.configuration.minimumFrequency = floor
        tracking = .reaper(tracker)
        arguments.removeSubrange(flag...(flag + 1))
    }
    guard arguments.count == 3 else { throw UsageError() }
    let wavs = URL(filePath: arguments[0]).appending(path: "wavs")
    let (utterances, badLines) = AlignedUtterance.parse(try String(contentsOf: URL(filePath: arguments[1]), encoding: .utf8))
    guard badLines.isEmpty else {
        FileHandle.standardError.write(Data("alignments: \(badLines.count) malformed lines, first at \(badLines[0])\n".utf8))
        exit(1)
    }
    let output = URL(filePath: arguments[2])
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    guard let extractor = MFCCExtractor(configuration: .init(sampleRate: 22_050)) else { throw UsageError() }
    var builder = VoiceBuilder(extractor: extractor)
    builder.pitch = tracking

    let poolURL = output.appending(path: "pool.pcm")
    FileManager.default.createFile(atPath: poolURL.path, contents: nil)
    let pool = try FileHandle(forWritingTo: poolURL)
    defer { try? pool.close() }
    var poolOffset = 0
    var units: [DiphoneUnit] = []
    var skipped: [String] = []
    let clock = ContinuousClock(), start = clock.now
    let batch = 256
    for batchStart in stride(from: 0, to: utterances.count, by: batch) {
        let range = batchStart..<min(batchStart + batch, utterances.count)
        let audio = Slots<MonoAudio>(count: range.count)
        DispatchQueue.concurrentPerform(iterations: range.count) { k in
            audio.set(k, try? MonoAudio(contentsOf: wavs.appending(path: utterances[range.lowerBound + k].id + ".wav")))
        }
        // Offsets depend on order, so compute them before the parallel cut.
        var offsets: [Int] = []
        var running = poolOffset
        for k in 0..<range.count { offsets.append(running); running += audio.values[k]?.samples.count ?? 0 }
        let cut = Slots<[DiphoneUnit]>(count: range.count)
        DispatchQueue.concurrentPerform(iterations: range.count) { k in
            guard let a = audio.values[k] else { return }
            let index = range.lowerBound + k
            cut.set(k, builder.units(for: utterances[index], audio: a, utteranceIndex: Int32(index), poolOffset: offsets[k]))
        }
        for k in 0..<range.count {
            guard let a = audio.values[k] else { skipped.append(utterances[range.lowerBound + k].id); continue }
            units += cut.values[k] ?? []
            let pcm = a.samples.map { Int16(max(-32_768, min(32_767, ($0 * 32_768).rounded()))) }
            try pool.write(contentsOf: pcm.withUnsafeBytes { Data($0) })
        }
        poolOffset = running
        print("\(range.upperBound) of \(utterances.count) utterances, \(units.count) units, \(clock.now - start)")
    }
    let database = UnitDatabase(sampleRate: 22_050, units: units, pool: PCMPool(samples: []))
    try VoiceFile.write(database, units: output.appending(path: "units.bin"))
    let pairs = Set(units.map { UnitDatabase.pairKey($0.left, $0.right) }).count
    print("wrote \(units.count) units covering \(pairs) diphone types, pool \(poolOffset) samples (\(String(format: "%.1f", Double(poolOffset) / 22_050 / 3600)) h); skipped \(skipped.count)")
}

/// voicebuild say <voice dir> <cmudict.dict> <lts.plist> <text> -o <out.wav> [--verbose]
func sayCommand(_ arguments: [String]) throws {
    var arguments = arguments
    let overrides = try takeOverrides(&arguments)
    guard arguments.count >= 6, let o = arguments.firstIndex(of: "-o"), o + 1 < arguments.count else { throw UsageError() }
    let clock = ContinuousClock(), start = clock.now
    var (synthesizer, timing) = try VoiceLoader.load(voice: URL(filePath: arguments[0]), lexicon: URL(filePath: arguments[1]),
                                                     letterToSound: URL(filePath: arguments[2]))
    try apply(overrides, to: &synthesizer)
    let loaded = clock.now
    print("load: units \(timing.units), lexicon \(timing.lexicon), letter-to-sound \(timing.letterToSound), total \(timing.total)")
    let result = synthesizer.synthesize(arguments[3])
    let active = synthesizer.selector(for: result.timing)
    let database = active.database
    let done = clock.now
    try result.audio.write(to: URL(filePath: arguments[o + 1]))
    let joins = zip(result.selection.units.dropFirst(), result.selection.units).filter { pair in
        !database.units[Int(pair.0)].follows(database.units[Int(pair.1)])
    }.count
    print(String(format: "%.2fs of audio, %d units, %d joins, cost %.1f; load %@, synthesis %@",
                 result.audio.duration, result.selection.units.count, joins, result.selection.cost,
                 "\(loaded - start)", "\(done - loaded)"))
    for d in result.selection.diagnostics { print("diagnostic: \(d)") }
    if arguments.contains("--verbose") {
        print(result.words.map { "\($0.text)[\($0.phones.map(\.description).joined(separator: " "))\($0.source == .lexicon ? "" : "*")]" }.joined(separator: " "))
        // Phrasing as synthesized: "/" after a predicted or punctuated minor break, "//" after a major one.
        print(synthesizer.phrased(synthesizer.phonemizer.phonemize(arguments[3])).map { phrase in
            phrase.words.map(\.text).joined(separator: " ") + (phrase.ending == .minor ? " /" : phrase.ending == .none ? "" : " //")
        }.joined(separator: " "))
    }
    if arguments.contains("--prosody") {
        // One line per phone: length before and after modification, and the
        // measured F0 (from epoch spacing) with the mean planned shift.
        var renderer = synthesizer.concatenator
        renderer.database = database
        let rendering = renderer.renderDetailed(result.selection.units)
        var planner = synthesizer.modification
        planner.enabled = true
        if let plan = planner.plan(rendering, phones: result.phones, contour: active.contour,
                                     durations: active.durations, sampleRate: database.sampleRate) {
            let edges = [0] + rendering.unitBoundaries + [rendering.samples.count]
            let ms = { (samples: Int) in Int((Double(samples) / database.sampleRate * 1000).rounded()) }
            var stretched = 0, shifted = 0
            for (k, phone) in result.phones.enumerated() {
                let inside = plan.marks.indices.filter { plan.marks[$0].voiced && plan.marks[$0].sample >= edges[k] && plan.marks[$0].sample < edges[k + 1] }
                let periods = zip(inside.dropFirst(), inside).compactMap { a, b in a == b + 1 ? plan.marks[a].sample - plan.marks[b].sample : nil }.sorted()
                let f0 = periods.isEmpty ? "-" : String(Int(database.sampleRate / Double(periods[periods.count / 2])))
                let shift = inside.isEmpty ? 0 : inside.map { 12 * log2(plan.factors[$0]) }.reduce(0, +) / Double(inside.count)
                let (before, after) = plan.lengths[k]
                if before != after { stretched += 1 }
                if abs(shift) > 0.05 { shifted += 1 }
                let target = k < rendering.unitStarts.count ? phone.position.flatMap { active.contour.target($0, riseScale: planner.questionRiseScale) }.map { String(Int($0)) } ?? "-" : "-"
                print("\(phone.phone)\(phone.stress.map(String.init) ?? "")\t\(ms(before))->\(ms(after)) ms\tF0 \(f0) target \(target)\tshift \(String(format: "%+.1f", shift)) st")
            }
            print("prosody: \(stretched) of \(result.phones.count) phones change length, \(shifted) shift pitch")
        }
    }
    if arguments.contains("--units") {
        // One line per selected unit: diphone, source utterance and position,
        // millisecond length of each half, edge F0s, and "+" when it follows
        // its predecessor in the corpus (no join).
        let ms = { (samples: Int) in Int((Double(samples) / database.sampleRate * 1000).rounded()) }
        let hz = { (f: Float?) in f.map { String(Int($0.rounded())) } ?? "-" }
        var previous: DiphoneUnit?
        let targets = DiphoneTarget.sequence(result.phones)
        let contour = active.contour
        for (k, index) in result.selection.units.enumerated() {
            let u = database.units[Int(index)]
            let joined = previous.map { u.follows($0) } ?? false
            var line = "\(joined ? "+" : " ") \(u.left)-\(u.right)\tutt \(u.utterance) pos \(u.position)\t\(ms(u.boundary - u.start))+\(ms(u.end - u.boundary)) ms\tF0 \(hz(u.startJoin.f0))->\(hz(u.endJoin.f0))"
            if targets.count == result.selection.units.count {
                let t = targets[k]
                line += "\ttarget \(hz(t.leftPosition.flatMap { contour.target($0) }))->\(hz(t.rightPosition.flatMap { contour.target($0) }))\(t.rightPosition?.question == true ? " ?" : "")"
            }
            print(line)
            previous = u
        }
    }
}

/// Removes every `--set name=value` from the arguments and returns them.
func takeOverrides(_ arguments: inout [String]) throws -> [(String, Float)] {
    var overrides: [(String, Float)] = []
    while let w = arguments.firstIndex(of: "--set"), w + 1 < arguments.count {
        let parts = arguments[w + 1].split(separator: "=")
        guard parts.count == 2, let value = Float(parts[1]) else { throw UsageError() }
        overrides.append((String(parts[0]), value))
        arguments.removeSubrange(w...(w + 1))
    }
    return overrides
}

enum HybridTimingError: Error { case missingTables, missingDryPool }

/// Overrides selector weights for tuning; an unknown name is a usage error.
func apply(_ overrides: [(String, Float)], to synthesizer: inout Synthesizer, rate: Double = 1) throws {
    for (name, value) in overrides {
        switch name {
        case "decayReduction":
            guard (0...1).contains(value) else { throw UsageError() }
            synthesizer.decayReduction = value
        case "preset":
            if value == 13 { synthesizer.useCadenceSettings(rate: rate) }
            else if value == 12 { synthesizer.useFlowSettings() }
            else if value == 11 { synthesizer.useClaritySettings() }
            else if value == 10 {
                guard synthesizer.useFocusedSettings() else { throw HybridTimingError.missingDryPool }
            } else if value == 9 {
                guard synthesizer.useDrySettings() else { throw HybridTimingError.missingDryPool }
            } else if value == 8 {
                guard synthesizer.useRefinedSettings() else { throw HybridTimingError.missingTables }
            } else if value == 7 {
                guard synthesizer.useHybridSettings() else { throw HybridTimingError.missingTables }
            } else if value == 6 { synthesizer.useConnectedSettings() }
            else if value == 5 { synthesizer.useContextualSettings() }
            else if value == 4 { synthesizer.useBalancedSettings() }
            else if value == 3 { synthesizer.useSmoothSettings() }
            else if value == 2 { synthesizer.useFluentSettings() }
            else if value != 0 { synthesizer.useApprovedSettings() }
        case "adaptiveConsonants": synthesizer.adaptiveConsonants = value != 0
        case "onsetContext": synthesizer.selector.weights.onsetContext = value
        case "liquidTiming": synthesizer.selector.weights.liquidTiming = value
        case "protectFricativeOnsets": synthesizer.concatenator.protectFricativeOnsets = value != 0
        case "recordedRun": synthesizer.selector.weights.recordedRun = value
        case "groupedProsody": synthesizer.groupedProsody = value != 0
        case "unitQuality": synthesizer.selector.weights.unitQuality = value
        case "learnedJoin": synthesizer.selector.weights.learnedJoin = value
        case "phoneticContext": synthesizer.selector.weights.phoneticContext = value
        case "phoneticContextManner": synthesizer.selector.weights.phoneticContextManner = value
        case "pitch": synthesizer.selector.weights.pitch = value
        case "pitchTolerance": synthesizer.selector.weights.pitchTolerance = value
        case "questionRiseWeight": synthesizer.selector.weights.questionRiseWeight = value
        case "questionTolerance": synthesizer.selector.weights.questionTolerance = value
        case "unvoicedPitchMiss": synthesizer.selector.weights.unvoicedPitchMiss = value
        case "duration": synthesizer.selector.weights.duration = value
        case "durationTolerance": synthesizer.selector.weights.durationTolerance = value
        case "intonation":
            guard value == 0 || synthesizer.intonation != nil else { throw UsageError() }
            synthesizer.useIntonationModel = value != 0
        case "continuity": synthesizer.selector.weights.continuity = value != 0
        case "join": synthesizer.selector.weights.join = value
        case "joinContext":
            synthesizer.selector.weights.joinContext = value
            if value > 0, synthesizer.selector.joinContext == nil { synthesizer.selector.joinContext = JoinContext.compute(synthesizer.selector.database) }
        case "phoneScaledJoin": synthesizer.selector.weights.phoneScaledJoin = value != 0
        case "fricativeBoundaryJoins":
            synthesizer.concatenator.boundaryJoinPhones = value == 0 ? [] : value == 2 ? [.S, .SH, .F, .TH, .P, .T, .K] : value == 3 ? [.S, .SH, .F, .TH, .HH] : value == 4 ? [.S, .SH, .F, .TH, .M, .N, .NG] : [.S, .SH, .F, .TH]
        case "coupling": synthesizer.concatenator.couplingSearchSeconds = Double(value)
        case "joinLocation": synthesizer.selector.weights.joinLocation = value
        case "tailPitch": synthesizer.selector.weights.tailPitch = value
        case "silenceEdges": synthesizer.silenceEdges = value != 0
        case "joinGainMatch": synthesizer.joinGainMatch = value
        case "clarityRate": synthesizer.clarityRate = Double(value)
        case "codaVoicing": synthesizer.selector.weights.codaVoicing = value
        case "codaStopGain": synthesizer.codaStopGainDB = value
        case "codaSet":
            // 1: D T (default); 2: every stop; 3: every stop and S Z; 4: D T S Z.
            let stops: Set<Phone> = [.P, .B, .T, .D, .K, .G]
            switch value {
            case 2: synthesizer.codaGainPhones = stops
            case 3: synthesizer.codaGainPhones = stops.union([.S, .Z])
            case 4: synthesizer.codaGainPhones = [.D, .T, .S, .Z]
            default: synthesizer.codaGainPhones = [.D, .T]
            }
        case "otherWord": synthesizer.selector.weights.otherWord = value
        case "outerContext": synthesizer.selector.weights.outerContext = value
        case "outerContext3": synthesizer.selector.weights.outerContext3 = value
        case "laxVowelJoin": synthesizer.selector.weights.laxVowelJoin = value
        case "measuredJoinLocation": synthesizer.selector.weights.measuredJoinLocation = value
        case "silenceInnerPauses": synthesizer.silenceInnerPauses = value != 0
        case "tailFall": synthesizer.selector.weights.tailFall = value
        case "tailFallTarget": synthesizer.selector.weights.tailFallTarget = value
        case "joinNucleusOnly": synthesizer.selector.weights.joinLocationNucleusOnly = value != 0
        case "smoothJoins": synthesizer.modification.smoothJoinPitch = value != 0
        case "morphology": synthesizer.phonemizer.morphology = value != 0
        case "spellVowelless": synthesizer.phonemizer.spellVowelless = value != 0
        case "nucleusGuard": synthesizer.phonemizer.letterToSound.nucleusGuard = value != 0
        case "theBeforeVowel": synthesizer.phonemizer.theBeforeVowel = value != 0
        case "spectralSmoothing":   // half-width in ms; 0 = off
            synthesizer.joinSmoother = value > 0 ? JoinSmoother(halfWidth: Int(Double(value) / 1000 * synthesizer.selector.database.sampleRate)) : nil
        case "intonationSpread": synthesizer.intonationSpread = value
        case "interpolateGrains": synthesizer.modification.interpolateGrains = value != 0
        case "unshiftedAboveHz": synthesizer.modification.unshiftedAboveHz = value > 0 ? Double(value) : nil
        case "padSilence": synthesizer.padTrailingSilence = value != 0
        case "phraseBreaks": synthesizer.usePhraseBreaks = value != 0
        case "breakThreshold": synthesizer.phraseBreaks?.threshold = value
        case "breakPause": synthesizer.phraseBreaks?.pauseSeconds = Double(value)
        case "durationModel": synthesizer.useDurationPredictor = value != 0
        case "voicedVoiceless": synthesizer.selector.weights.voicedVoiceless = value
        case "fricativeVoicing": synthesizer.selector.weights.fricativeVoicing = value
        case "vVoiceBarTarget": synthesizer.selector.weights.vVoiceBarTarget = value
        case "zVoiceBarTarget": synthesizer.selector.weights.zVoiceBarTarget = value
        case "obstruentJoin": synthesizer.selector.weights.obstruentJoin = value
        case "spectralTarget", "spectralJoin":
            if value > 0 { synthesizer.selector.prepareAcousticTargets() }
            if name == "spectralTarget" { synthesizer.selector.weights.spectralTarget = value }
            else { synthesizer.selector.weights.spectralJoin = value }
        case "wordEdges": synthesizer.selector.weights.wordEdges = value
        case "articulation": synthesizer.selector.weights.articulation = value
        case "contrast":
            if value > 0 { synthesizer.selector.prepareContrast() }
            synthesizer.selector.weights.contrast = value
        case "shortNucleus": synthesizer.selector.weights.shortNucleus = value
        case "longVowel": synthesizer.selector.weights.longVowel = value
        case "unvoicedVowelJoin": synthesizer.selector.weights.unvoicedVowelJoin = value
        case "splice": synthesizer.selector.weights.splice = value
        case "bridgePitch": synthesizer.selector.weights.bridgePitch = value
        case "joinPitch": synthesizer.selector.weights.joinPitch = value
        case "beam": synthesizer.selector.beam = Int(value)
        case "uvCrossfade": synthesizer.concatenator.unvoicedCrossfadeSeconds = Double(value)
        case "uvEqualPower": synthesizer.concatenator.equalPowerUnvoiced = value != 0
        case "levelMatch": synthesizer.concatenator.levelMatch = value
        case "wordPitchSmoothing": synthesizer.wordPitchSmoothing = Double(value)
        case "bidirectionalSearch": synthesizer.concatenator.bidirectionalSearch = value != 0
        case "phonemeFades": synthesizer.concatenator.phonemeFades = value != 0
        case "adaptiveFade": synthesizer.concatenator.adaptiveFade = value != 0
        case "crossfade": synthesizer.concatenator.crossfadePeriods = Double(value)
        case "modify": synthesizer.modification.enabled = value != 0
        case "modPitchTolerance": synthesizer.modification.pitchToleranceSemitones = value
        case "modMaxShift": synthesizer.modification.maximumShiftSemitones = value
        case "modDurationTolerance": synthesizer.modification.durationToleranceOctaves = value
        case "modMaxStretch": synthesizer.modification.maximumStretchOctaves = value
        case "selectModelPitch": synthesizer.selector.weights.modelPitch = value != 0
        case "modPitchEverywhere": synthesizer.modification.pitchOnlyInQuestionEndings = value == 0
        case "modRiseScale": synthesizer.modification.questionRiseScale = value
        case "modSmoothing": synthesizer.modification.smoothingMarks = Int(value)
        default: throw UsageError()
        }
    }
}

/// Writes NNN.phones.tsv (phone, word index, start and end in seconds)
/// and NNN.joins.txt (join times in seconds) for one synthesized file.
func writeTimings(_ result: Synthesizer.Result, to directory: URL, number: Int) throws {
    let rate = result.audio.sampleRate
    let rows = result.phones.indices.compactMap { k -> String? in
        guard k + 1 < result.phoneEdges.count else { return nil }
        return "\(result.phones[k].phone.rawValue)\t\(result.phones[k].word.map(String.init) ?? "-")\t\(Double(result.phoneEdges[k]) / rate)\t\(Double(result.phoneEdges[k + 1]) / rate)"
    }
    try rows.joined(separator: "\n").write(to: directory.appending(path: String(format: "%03d.phones.tsv", number)), atomically: true, encoding: .utf8)
    try result.joins.map { String(Double($0) / rate) }.joined(separator: "\n")
        .write(to: directory.appending(path: String(format: "%03d.joins.txt", number)), atomically: true, encoding: .utf8)
}

/// voicebuild batch <voice dir> <cmudict.dict> <lts.plist> <sentences.txt> <out dir> [--set weight=value]...
/// Synthesizes one numbered WAV per non-empty line (001.wav, ...), loading the voice once.
func batchCommand(_ arguments: [String]) throws {
    var arguments = arguments
    let overrides = try takeOverrides(&arguments)
    let reportEndings = arguments.contains("--endings")
    arguments.removeAll { $0 == "--endings" }
    // --phones writes NNN.phones.tsv beside each file: phone, word index,
    // start and end in seconds.
    // Trace one row per selected diphone back to the alignment file.
    let trace = arguments.contains("--trace")
    arguments.removeAll { $0 == "--trace" }
    let writePhones = arguments.contains("--phones")
    arguments.removeAll { $0 == "--phones" }
    // --rate R stretches each file the way the speech extension does for a
    // request's rate (VoiceOver sends 160%), so fast speech can be scored.
    var speakingRate = 1.0
    if let r = arguments.firstIndex(of: "--rate"), r + 1 < arguments.count {
        guard let value = Double(arguments[r + 1]), value > 0 else { throw UsageError() }
        speakingRate = value
        arguments.removeSubrange(r...(r + 1))
    }
    let showTiming = arguments.contains("--timing")
    arguments.removeAll { $0 == "--timing" }
    guard arguments.count == 5 else { throw UsageError() }
    var (synthesizer, _) = try VoiceLoader.load(voice: URL(filePath: arguments[0]), lexicon: URL(filePath: arguments[1]),
                                                letterToSound: URL(filePath: arguments[2]))
    try apply(overrides, to: &synthesizer, rate: speakingRate)
    var deviations: [Float] = []
    var durationDeviations: [Float] = []
    var vowelEdges = 0, unvoicedVowelEdges = 0
    let output = URL(filePath: arguments[4])
    try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
    let lines = try String(contentsOf: URL(filePath: arguments[3]), encoding: .utf8).split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    let clock = ContinuousClock()
    var audioSeconds = 0.0, joins = 0, units = 0
    var diagnostics: [String] = []
    let elapsed = try clock.measure {
        for (i, line) in lines.enumerated() {
            let result = synthesizer.synthesize(String(line), includeRateGuide: speakingRate != 1)
            let active = synthesizer.selector(for: result.timing)
            let database = active.database
            if showTiming { print(i+1, result.timing.rawValue) }
            let audio = synthesizer.audio(result, atRate: speakingRate)
            try audio.write(to: output.appending(path: String(format: "%03d.wav", i + 1)))
            if trace {
                var rows = ["leftIndex\tutterance\tposition\tleft\tright\tcontinued\tleftWord\trightWord"]
                func word(_ i: Int) -> String {
                    guard result.phones.indices.contains(i), let w = result.phones[i].word,
                          result.words.indices.contains(w) else { return "-" }
                    return result.words[w].text
                }
                var previous: DiphoneUnit?
                for (k, index) in result.selection.units.enumerated() {
                    let u = database.units[Int(index)]
                    let continued = previous.map { u.follows($0) } ?? false
                    rows.append("\(k)\t\(u.utterance)\t\(u.position)\t\(u.left)\t\(u.right)\t\(continued)\t\(word(k))\t\(word(k + 1))")
                    previous = u
                }
                try rows.joined(separator: "\n").write(to: output.appending(path: String(format: "%03d.units.tsv", i + 1)),
                                                      atomically: true, encoding: .utf8)
            }
            if writePhones { try writeTimings(result, to: output, number: i + 1) }
            audioSeconds += result.audio.duration
            units += result.selection.units.count
            joins += zip(result.selection.units.dropFirst(), result.selection.units).filter { !database.units[Int($0.0)].follows(database.units[Int($0.1)]) }.count
            diagnostics += result.selection.diagnostics.map { "\(i + 1): \($0)" }
            deviations += active.pitchDeviations(result.selection.units, DiphoneTarget.sequence(result.phones))
            durationDeviations += active.durationDeviations(result.selection.units, DiphoneTarget.sequence(result.phones))
            if reportEndings {
                print(String(format: "ending %+.1f st\t%@", endingMovement(result, database), String(line)))
                print(String(format: "audio ending %+.1f st\t%@", audioEndingMovement(result.audio), String(line)))
            }
            for index in result.selection.units {
                let u = database.units[Int(index)]
                for (phone, f0) in [(u.left, u.startJoin.f0), (u.right, u.endJoin.f0)] where phone.isVowel {
                    vowelEdges += 1
                    if f0 == nil { unvoicedVowelEdges += 1 }
                }
            }
        }
    }
    print(String(format: "%d sentences, %.1fs of audio in %@, %d units, %d joins (%.0f%% of unit boundaries)",
                 lines.count, audioSeconds, "\(elapsed)", units, joins, 100 * Double(joins) / Double(max(units - lines.count, 1))))
    if !deviations.isEmpty {
        let mean = deviations.map { abs($0) }.reduce(0, +) / Float(deviations.count)
        let far = deviations.filter { abs($0) > 6 }.count
        print(String(format: "pitch vs contour: %d voiced edges, mean |deviation| %.2f st, beyond 6 st %.1f%%; vowel edges with no pitch %.1f%%",
                     deviations.count, mean, 100 * Double(far) / Double(deviations.count),
                     100 * Double(unvoicedVowelEdges) / Double(max(vowelEdges, 1))))
    }
    if !durationDeviations.isEmpty {
        let n = Double(durationDeviations.count)
        let long = durationDeviations.filter { $0 > 1 }.count, short = durationDeviations.filter { $0 < -1 }.count
        print(String(format: "duration vs model: %d unit halves, more than twice expected %.1f%%, under half %.1f%%",
                     durationDeviations.count, 100 * Double(long) / n, 100 * Double(short) / n))
    }
    for d in diagnostics { print("diagnostic \(d)") }
}

/// voicebuild contour <voice dir>
/// Fits the phrase pitch contour on 90% of utterances and reports how well it
/// predicts the other 10%, against a flat line at the training median.
func contourCommand(_ arguments: [String]) throws {
    guard arguments.count == 1 else { throw UsageError() }
    let database = try VoiceFile.load(directory: URL(filePath: arguments[0]))
    let heldOut = { (u: Int32) in u % 10 == 0 }
    let contour = PitchContour(units: database.units, include: { !heldOut($0) })
    let observations = PitchContour.observations(database.units)
    let training = observations.filter { !heldOut($0.utterance) }.map(\.f0).sorted()
    guard !training.isEmpty else { throw UsageError() }
    let flat = training[training.count / 2]
    func semitones(_ a: Float, _ b: Float) -> Float { 12 * log2(a / b) }
    var flatError: Float = 0, contourError: Float = 0, count = 0
    var byPlace: [String: (Float, Float, Int)] = [:]
    for o in observations where heldOut(o.utterance) {
        guard let target = contour.target(o.position) else { continue }
        let f = semitones(o.f0, flat), c = semitones(o.f0, target)
        flatError += f * f; contourError += c * c; count += 1
        let place = o.position.fromEnd < PitchContour.endBins ? "end-\(o.position.fromEnd)" : "body"
        let key = "\(place)\(o.position.utteranceFinal ? " final" : "")"
        let e = byPlace[key, default: (0, 0, 0)]
        byPlace[key] = (e.0 + f * f, e.1 + c * c, e.2 + 1)
    }
    print(String(format: "held-out phones %d: RMS error flat %.2f st, contour %.2f st", count,
                 (flatError / Float(max(count, 1))).squareRoot(), (contourError / Float(max(count, 1))).squareRoot()))
    for key in byPlace.keys.sorted() {
        let (f, c, n) = byPlace[key] ?? (0, 0, 0)
        print(String(format: "  %-16@ n %6d  flat %.2f  contour %.2f", key as NSString, n, (f / Float(n)).squareRoot(), (c / Float(n)).squareRoot()))
    }
    print("targets (Hz), rows by place, columns: phrase / phrase stressed / final phrase / final stressed")
    for place in 0..<(PitchContour.endBins + PitchContour.slices) {
        let name = place < PitchContour.endBins ? "end-\(place)" : "slice \(place - PitchContour.endBins)"
        let row = (0..<4).map { String(format: "%5.0f", contour.targets[place * 4 + $0]) }.joined(separator: " ")
        print("  \(name.padding(toLength: 8, withPad: " ", startingAt: 0)) \(row)")
    }
}

/// Semitones from the sentence's median pitch to the median pitch of the
/// units chosen for the last four phones of its last phrase, read from the
/// units' own measured F0 at phone middles. Positive means the ending rises.
func endingMovement(_ result: Synthesizer.Result, _ database: UnitDatabase) -> Float {
    let targets = DiphoneTarget.sequence(result.phones)
    guard targets.count == result.selection.units.count else { return .nan }
    var all: [Float] = [], ending: [Float] = []
    for (index, t) in zip(result.selection.units, targets) {
        let u = database.units[Int(index)]
        for (f0, position) in [(u.startJoin.f0, t.leftPosition), (u.endJoin.f0, t.rightPosition)] {
            guard let f0, let position else { continue }
            all.append(f0)
            if position.utteranceFinal && position.fromEnd < 4 { ending.append(f0) }
        }
    }
    guard !all.isEmpty, !ending.isEmpty else { return .nan }
    let median = { (v: [Float]) in v.sorted()[v.count / 2] }
    return 12 * log2(median(ending) / median(all))
}

/// Semitones from the output's median F0 to the median over its last
/// `endingSeconds` of voicing, measured by REAPER on the audio itself (so it
/// sees prosody modification). The 100 Hz floor skips the speaker's creak.
func audioEndingMovement(_ audio: MonoAudio, endingSeconds: Double = 0.3) -> Float {
    var configuration = EpochTracker.Configuration()
    configuration.minimumFrequency = 100
    let voiced = EpochTracker(configuration: configuration).track(audio).frames.compactMap { f in f.frequency.map { (f.time, $0) } }
    guard let last = voiced.last?.0 else { return .nan }
    let all = voiced.map(\.1).sorted()
    let ending = voiced.filter { $0.0 > last - endingSeconds }.map(\.1).sorted()
    return Float(12 * log2(ending[ending.count / 2] / all[all.count / 2]))
}

/// voicebuild durations <voice dir>
/// Fits the duration model on 90% of utterances and reports how well it
/// predicts phone lengths in the other 10%, against one median per phone.
func durationsCommand(_ arguments: [String]) throws {
    guard arguments.count == 1 else { throw UsageError() }
    let database = try VoiceFile.load(directory: URL(filePath: arguments[0]))
    let heldOut = { (u: Int32) in u % 10 == 0 }
    let phones = CorpusPhone.all(database.units)
    let model = DurationModel(phones: phones, include: { !heldOut($0) })
    var base: Float = 0, fitted: Float = 0, n = 0
    var groups: [String: (Float, Float, Int)] = [:]
    for p in phones where heldOut(p.utterance) {
        guard let samples = p.samples, samples > 0, p.phone != .sil,
              let a = model.phoneOnly(p.phone), let b = model.samples(p.phone, stress: p.stress, finalSyllable: p.position.finalSyllable) else { continue }
        let x = log2(Float(samples))
        let eb = x - log2(a), ef = x - log2(b)
        base += eb * eb; fitted += ef * ef; n += 1
        let kind = p.phone.isVowel ? "vowel stress \(p.stress ?? -1)" : "consonant"
        let key = "\(kind)\(p.position.finalSyllable ? ", final syllable" : "")"
        let g = groups[key, default: (0, 0, 0)]
        groups[key] = (g.0 + eb * eb, g.1 + ef * ef, g.2 + 1)
    }
    print(String(format: "held-out phones %d: RMS log2 error, one median per phone %.3f, model %.3f", n,
                 (base / Float(max(n, 1))).squareRoot(), (fitted / Float(max(n, 1))).squareRoot()))
    for key in groups.keys.sorted() {
        let (b, f, c) = groups[key] ?? (0, 0, 0)
        print(String(format: "  %-34@ n %6d  per-phone %.3f  model %.3f", key as NSString, c, (b / Float(c)).squareRoot(), (f / Float(c)).squareRoot()))
    }
    let ms = { (v: Float?) in v.map { String(format: "%4.0f", $0 / Float(database.sampleRate) * 1000) } ?? "   -" }
    print("examples, ms: phone  unstressed/primary (mid-phrase)  unstressed/primary (final syllable)")
    for phone in [Phone.AA, .IY, .AH, .EH, .N, .S, .T, .D, .L] {
        let row = [(0, false), (1, false), (0, true), (1, true)].map { ms(model.samples(phone, stress: phone.isVowel ? $0.0 : nil, finalSyllable: $0.1)) }
        print("  \(phone)\t\(row.joined(separator: " "))")
    }
}

/// voicebuild epochs <corpus dir> <alignments.tsv> <voice dir> [--pitch-floor Hz]
/// Runs REAPER over every utterance in the voice's pool order and writes
/// epochs.bin (glottal closures as pool sample positions) into the voice
/// directory. Units are untouched. Checks that each utterance's audio sits
/// where it computes in pool.pcm before writing.
func epochsCommand(_ arguments: [String]) throws {
    var arguments = arguments
    var tracker = EpochTracker()
    if let flag = arguments.firstIndex(of: "--pitch-floor") {
        guard flag + 1 < arguments.count, let floor = Float(arguments[flag + 1]), floor > 0 else { throw UsageError() }
        tracker.configuration.minimumFrequency = floor
        arguments.removeSubrange(flag...(flag + 1))
    }
    guard arguments.count == 3 else { throw UsageError() }
    let wavs = URL(filePath: arguments[0]).appending(path: "wavs")
    let (utterances, badLines) = AlignedUtterance.parse(try String(contentsOf: URL(filePath: arguments[1]), encoding: .utf8))
    guard badLines.isEmpty else { throw UsageError() }
    let voice = URL(filePath: arguments[2])
    let pool = try PCMPool(mappedFrom: voice.appending(path: "pool.pcm"))
    var epochs: [UInt32] = []
    var poolOffset = 0
    var mismatched: [String] = []
    let clock = ContinuousClock(), start = clock.now
    let batch = 256
    for batchStart in stride(from: 0, to: utterances.count, by: batch) {
        let range = batchStart..<min(batchStart + batch, utterances.count)
        let audio = Slots<MonoAudio>(count: range.count)
        let marks = Slots<[Int]>(count: range.count)
        DispatchQueue.concurrentPerform(iterations: range.count) { k in
            guard let a = try? MonoAudio(contentsOf: wavs.appending(path: utterances[range.lowerBound + k].id + ".wav")) else { return }
            audio.set(k, a)
            marks.set(k, tracker.track(a).epochs)
        }
        for k in 0..<range.count {
            guard let a = audio.values[k] else { continue }
            // The pool stores 16-bit copies; compare a stretch from the middle.
            let probe = min(a.samples.count, 64), from = (a.samples.count - probe) / 2
            let stored = pool.floats((poolOffset + from)..<(poolOffset + from + probe))
            if zip(stored, a.samples[from..<(from + probe)]).contains(where: { abs($0 - $1) > 1.0 / 16_384 }) {
                mismatched.append(utterances[range.lowerBound + k].id)
            }
            for e in marks.values[k] ?? [] { epochs.append(UInt32(poolOffset + e)) }
            poolOffset += a.samples.count
        }
        print("\(range.upperBound) of \(utterances.count) utterances, \(epochs.count) epochs, \(clock.now - start)")
    }
    guard mismatched.isEmpty, poolOffset == pool.count else {
        FileHandle.standardError.write(Data("pool layout differs: \(mismatched.count) utterances mismatched (first \(mismatched.first ?? "-")), pool \(pool.count) samples, computed \(poolOffset)\n".utf8))
        exit(1)
    }
    try EpochFile.write(epochs, to: voice.appending(path: "epochs.bin"))
    print("wrote \(epochs.count) epochs")
}

/// voicebuild voicing <voice dir>
/// Per phone, the share of unit cuts that have a pitch. Voiceless
/// consonants with pitch at their middle are usually alignment errors.
func voicingCommand(_ arguments: [String]) throws {
    guard arguments.count == 1 else { throw UsageError() }
    let database = try VoiceFile.load(directory: URL(filePath: arguments[0]))
    var counts: [Phone: (cuts: Int, voiced: Int)] = [:]
    for u in database.units {
        for (phone, join) in [(u.left, u.startJoin), (u.right, u.endJoin)] {
            counts[phone, default: (0, 0)].cuts += 1
            if join.f0 != nil { counts[phone, default: (0, 0)].voiced += 1 }
        }
    }
    for (phone, c) in counts.sorted(by: { $0.key < $1.key }) {
        print(String(format: "%@\t%d\t%.1f%%", phone.rawValue, c.cuts, 100 * Double(c.voiced) / Double(max(1, c.cuts))))
    }
    // Voice bar (energy share under 300 Hz) of fricative halves, every 7th unit.
    var bars: [Phone: [Float]] = [:]
    for i in stride(from: 0, to: database.units.count, by: 7) {
        let u = database.units[i]
        for (phone, left) in [(u.left, true), (u.right, false)] where [.Z, .S, .V, .F, .ZH, .SH].contains(phone) {
            bars[phone, default: []].append(UnitSelector.halfVoiceBar(u, database, left: left))
        }
    }
    for (phone, v) in bars.sorted(by: { $0.key < $1.key }) {
        let s = v.sorted(); let q = { (p: Double) in s[min(s.count - 1, Int(p * Double(s.count)))] }
        print(String(format: "bar %@\tn %d\tp10 %.4f\tp25 %.4f\tp50 %.4f\tp75 %.4f\tp90 %.4f", phone.rawValue, s.count, q(0.1), q(0.25), q(0.5), q(0.75), q(0.9)))
    }
}

/// voicebuild chapters <voice dir> <alignments.tsv>
/// Mean vowel-edge cepstrum per LJSpeech chapter (the id's prefix before
/// "-"), and how far each is from the overall mean in units of the
/// per-dimension spread: a channel or voice-quality drift between
/// recording sessions shows up as chapters far from the rest.
func chaptersCommand(_ arguments: [String]) throws {
    guard arguments.count == 2 else { throw UsageError() }
    let database = try VoiceFile.load(directory: URL(filePath: arguments[0]))
    var order: [String] = []
    for line in try String(contentsOf: URL(filePath: arguments[1]), encoding: .utf8).split(separator: "\n") where !line.hasPrefix("#") {
        let id = String(line.prefix { $0 != "\t" })
        if order.last != id { order.append(id) }
    }
    let d = JoinFeatures.cepstrumCount
    var sums: [String: [Double]] = [:], counts: [String: Double] = [:]
    var all = [Double](repeating: 0, count: d), squares = all, n = 0.0
    for u in database.units where u.left.isVowel {
        guard order.indices.contains(Int(u.utterance)) else { continue }
        let chapter = String(order[Int(u.utterance)].prefix { $0 != "-" })
        for k in 0..<d {
            let v = Double(u.startJoin.cepstrum[k])
            sums[chapter, default: [Double](repeating: 0, count: d)][k] += v
            all[k] += v; squares[k] += v * v
        }
        counts[chapter, default: 0] += 1; n += 1
    }
    let mean = all.map { $0 / n }
    let spread = (0..<d).map { k in max((squares[k] / n - mean[k] * mean[k]).squareRoot(), 1e-9) }
    for chapter in sums.keys.sorted() {
        let c = counts[chapter] ?? 1
        let z = (0..<d).map { k in (sums[chapter]![k] / c - mean[k]) / spread[k] }
        let rms = (z.dropFirst().map { $0 * $0 }.reduce(0, +) / Double(d - 1)).squareRoot()
        print(String(format: "%@\t%.0f\tc0 %+.2f\tc1-12 RMS %.3f\tc1 %+.2f c2 %+.2f", chapter, c, z[0], rms, z[1], z[2]))
    }
}

/// voicebuild word-keys <voice dir> <alignments.tsv>
/// Writes wordkeys.bin: the source word of each half of every unit, read
/// from the alignments the voice was built from (utterance index is the
/// alignment order, position the segment index, as in `voice`).
func wordKeysCommand(_ arguments: [String]) throws {
    guard arguments.count == 2 else { throw UsageError() }
    let directory = URL(filePath: arguments[0])
    let database = try VoiceFile.read(units: directory.appending(path: "units.bin"),
                                      pool: PCMPool(mappedFrom: directory.appending(path: "pool.pcm")))
    var words: [[String?]] = []
    var lastID = ""
    for line in try String(contentsOf: URL(filePath: arguments[1]), encoding: .utf8).split(separator: "\n") where !line.hasPrefix("#") {
        let f = line.split(separator: "\t", omittingEmptySubsequences: false)
        guard f.count == 8 else { continue }
        if String(f[0]) != lastID { words.append([]); lastID = String(f[0]) }
        words[words.count - 1].append(f[1] == "-" ? nil : String(f[2]))
    }
    var keys: [UInt32] = []
    keys.reserveCapacity(database.units.count * 2)
    var missing = 0
    for u in database.units {
        let utterance = Int(u.utterance), position = Int(u.position)
        guard words.indices.contains(utterance), position + 1 < words[utterance].count else {
            missing += 1; keys += [0, 0]; continue
        }
        keys.append(words[utterance][position].map(WordKeyFile.key) ?? 0)
        keys.append(words[utterance][position + 1].map(WordKeyFile.key) ?? 0)
    }
    try WordKeyFile.write(keys, unitCount: database.units.count, to: directory.appending(path: "wordkeys.bin"))
    print("\(database.units.count) units, \(missing) without a source position")
}
