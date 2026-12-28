import Foundation
import SynthDSP
import SynthText

/// voicebuild: offline tools that turn a speech corpus into a voice.
/// Commands: align, voice, say, lts, pitch.

func printUsage() {
    print("""
    usage: voicebuild align <corpus dir> <cmudict.dict> <lts.plist> <out dir> [--train-every N]
      Trains a phone HMM aligner on every Nth utterance (default 4), aligns all.
    usage: voicebuild voice <corpus dir> <alignments.tsv> <out voice dir>
      Cuts aligned utterances into diphone units; writes units.bin and pool.pcm.
    usage: voicebuild say <voice dir> <cmudict.dict> <lts.plist> <text> -o <out.wav> [--verbose]
      Synthesizes text with unit selection.
    usage: voicebuild batch <voice dir> <cmudict.dict> <lts.plist> <sentences.txt> <out dir>
      Synthesizes one numbered WAV per line, loading the voice once.
    usage: voicebuild gop <acoustic-model.plist> <out.tsv> --real <corpus dir> <alignments.tsv> <ids.txt>
      Scores pronunciation for the selected recordings and their phones.
    usage: voicebuild lts <cmudict.dict> <out.plist>
      Trains letter-to-sound rules, prints held-out accuracy, saves the model.
    usage: voicebuild pitch [--reaper] [--frames] [--epochs] <audio file>...
      --reaper  track with the REAPER epoch tracker port instead of YIN
      --frames  also print every frame: time, F0 (or "unvoiced"), aperiodicity
      --epochs  with --reaper, also print each voiced epoch: "epoch <sample> <seconds>"
      Tracks F0 (YIN by default) and prints one summary line per file:
      duration, voiced fraction, median/p5/p95 F0 of voiced frames, and analysis speed.
    """)
}

func percentile(_ sorted: [Double], _ p: Double) -> Double {
    sorted[min(sorted.count - 1, Int(Double(sorted.count - 1) * p))]
}

func pitch(_ paths: [String], printFrames: Bool, useReaper: Bool, printEpochs: Bool) throws {
    let tracker = YINPitchTracker()
    let epochTracker = EpochTracker()
    var totalAudio = 0.0, totalElapsed = 0.0
    for path in paths {
        let audio = try MonoAudio(contentsOf: URL(filePath: path))
        let clock = ContinuousClock()
        var frames: [YINPitchTracker.Frame] = []
        var epochs: [Int] = []
        let elapsed = clock.measure {
            if useReaper {
                let result = epochTracker.track(audio)
                frames = result.frames
                epochs = result.epochs
            } else {
                frames = tracker.track(audio)
            }
        }
        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        totalAudio += audio.duration
        totalElapsed += seconds
        let voiced = frames.compactMap(\.frequency).sorted()
        let name = URL(filePath: path).lastPathComponent
        let fraction = frames.isEmpty ? 0 : Double(voiced.count) / Double(frames.count)
        var line = String(format: "%@  %.2fs  voiced %.0f%%", name, audio.duration, fraction * 100)
        if voiced.isEmpty {
            line += "  F0 unavailable"
        } else {
            line += String(format: "  F0 median %.1f Hz  p5 %.1f  p95 %.1f",
                           percentile(voiced, 0.5), percentile(voiced, 0.05), percentile(voiced, 0.95))
        }
        print(line + String(format: "  (%.0fx real time)", audio.duration / max(seconds, 1e-9)))
        if printFrames {
            for frame in frames {
                let f0 = frame.frequency.map { String(format: "%.2f", $0) } ?? "unvoiced"
                print(String(format: "%.3f\t%@\t%.3f", frame.time, f0, frame.aperiodicity))
            }
        }
        if printEpochs {
            for epoch in epochs {
                print(String(format: "epoch %d %.6f", epoch, Double(epoch) / audio.sampleRate))
            }
        }
    }
    if paths.count > 1 {
        print(String(format: "total %.1fs of audio in %.2fs: %.0fx real time",
                     totalAudio, totalElapsed, totalAudio / max(totalElapsed, 1e-9)))
    }
}

let arguments = Array(CommandLine.arguments.dropFirst())
switch arguments.first {
case "pitch" where arguments.count > 1:
    var rest = Array(arguments.dropFirst())
    var printFrames = false, useReaper = false, printEpochs = false
    while let flag = rest.first, flag.hasPrefix("--") {
        switch flag {
        case "--frames": printFrames = true
        case "--reaper": useReaper = true
        case "--epochs": printEpochs = true
        default:
            FileHandle.standardError.write(Data("error: unknown pitch option \(flag)\n".utf8))
            exit(2)
        }
        rest.removeFirst()
    }
    if printEpochs && !useReaper {
        FileHandle.standardError.write(Data("error: --epochs needs --reaper (YIN has no epochs)\n".utf8))
        exit(2)
    }
    do { try pitch(rest, printFrames: printFrames, useReaper: useReaper, printEpochs: printEpochs) } catch {
        FileHandle.standardError.write(Data("error: \(error)\n".utf8))
        exit(1)
    }
case "align":
    do { try alignCommand(Array(arguments.dropFirst())) } catch {
        FileHandle.standardError.write(Data("error: \(error)\n".utf8))
        exit(1)
    }
case "voice":
    do { try voiceCommand(Array(arguments.dropFirst())) } catch {
        FileHandle.standardError.write(Data("error: \(error)\n".utf8))
        exit(1)
    }
case "say":
    do { try sayCommand(Array(arguments.dropFirst())) } catch {
        FileHandle.standardError.write(Data("error: \(error)\n".utf8))
        exit(1)
    }
case "batch":
    do { try batchCommand(Array(arguments.dropFirst())) } catch {
        FileHandle.standardError.write(Data("error: \(error)\n".utf8))
        exit(1)
    }
case "contour":
    do { try contourCommand(Array(arguments.dropFirst())) } catch {
        FileHandle.standardError.write(Data("usage: voicebuild contour <voice dir>\n".utf8))
        exit(1)
    }
case "durations":
    do { try durationsCommand(Array(arguments.dropFirst())) } catch {
        FileHandle.standardError.write(Data("usage: voicebuild durations <voice dir>\n".utf8))
        exit(1)
    }
case "epochs":
    do { try epochsCommand(Array(arguments.dropFirst())) } catch {
        FileHandle.standardError.write(Data("usage: voicebuild epochs <corpus dir> <alignments.tsv> <voice dir> [--pitch-floor Hz]\n".utf8))
        exit(1)
    }
case "duration-fit":
    do { try durationFitCommand(Array(arguments.dropFirst())) } catch {
        FileHandle.standardError.write(Data("usage: voicebuild duration-fit <cmudict.dict> <lts.plist> <out.plist> [--depth N] [--leaf N] [--every N] <corpus dir> <alignments.tsv>\n".utf8))
        exit(1)
    }
case "morph-eval":
    do { try morphEvalCommand(Array(arguments.dropFirst())) } catch {
        FileHandle.standardError.write(Data("usage: voicebuild morph-eval <cmudict.dict>\n".utf8))
        exit(1)
    }
case "break-fit":
    do { try breakFitCommand(Array(arguments.dropFirst())) } catch {
        FileHandle.standardError.write(Data("usage: voicebuild break-fit <cmudict.dict> <lts.plist> <out.plist> [--depth N] [--leaf N] <corpus dir> <alignments.tsv>\n".utf8))
        exit(1)
    }
case "chapters":
    do { try chaptersCommand(Array(arguments.dropFirst())) } catch {
        FileHandle.standardError.write(Data("usage: voicebuild chapters <voice dir> <alignments.tsv>\n".utf8))
        exit(1)
    }
case "gop":
    do { try gopCommand(Array(arguments.dropFirst())) } catch {
        FileHandle.standardError.write(Data("usage: voicebuild gop <acoustic-model.plist> <out.tsv> (<dir> [--ids eval.tsv] | --real <corpus dir> <alignments.tsv> <ids.txt>) (\(error))\n".utf8)); exit(2)
    }
case "word-keys":
    do { try wordKeysCommand(Array(arguments.dropFirst())) } catch {
        FileHandle.standardError.write(Data("usage: voicebuild word-keys <voice dir> <alignments.tsv> (\(error))\n".utf8))
        exit(1)
    }
case "voicing":
    do { try voicingCommand(Array(arguments.dropFirst())) } catch {
        FileHandle.standardError.write(Data("usage: voicebuild voicing <voice dir>\n".utf8))
        exit(1)
    }
case "evaluate":
    do { try evaluateCommand(Array(arguments.dropFirst())) } catch {
        FileHandle.standardError.write(Data("usage: voicebuild evaluate <voice dir> <cmudict.dict> <lts.plist> <corpus dir> <alignments.tsv> <out.tsv> [--every N] [--limit N] [--set name=value]...\n".utf8))
        exit(1)
    }
case "intonation-fit":
    do { try intonationFitCommand(Array(arguments.dropFirst())) } catch {
        FileHandle.standardError.write(Data("usage: voicebuild intonation-fit <cmudict.dict> <lts.plist> <out.plist> [--depth N] [--leaf N] [--lj-every N] <corpus dir> <alignments.tsv>...\n".utf8))
        exit(1)
    }
case "normalize":
    // Reads lines on stdin; prints each as the normalizer's spoken words.
    // Every word counts as known, so all-caps words are read, not spelled.
    let normalizer = Normalizer()
    while let line = readLine() {
        print(normalizer.normalize(line).flatMap(\.words).joined(separator: " "))
    }
case "lts":
    do { try ltsCommand(Array(arguments.dropFirst())) } catch {
        FileHandle.standardError.write(Data("error: \(error)\n".utf8))
        exit(1)
    }
default:
    printUsage()
    exit(arguments.isEmpty ? 0 : 2)
}
