import Foundation
import Testing
@testable import SynthVoice

@Suite("Room reduction")
struct RoomReductionTests {
    @Test func quietAndShort() {
        for length in [0, 128, 512, 40123] {
            var x = [Float](repeating: 0, count: length)
            RoomReduction.apply(&x)
            RoomReduction.apply(&x, focused: true)
            #expect(x.count == length && x.allSatisfy { $0 == 0 })
        }
    }

    @Test func attenuatesDelayedEnergyAndPreservesLevel() {
        // A reproducible burst of broadband noise and its delayed copy.
        var rng: UInt32 = 73
        var x = [Float](repeating: 0, count: 50123)
        for i in 22700..<23800 {
            rng = rng &* 1664525 &+ 1013904223
            x[i] = Float(Int32(bitPattern: rng)) / Float(Int32.max) * 0.25
            x[i+1700] = 0.08*x[i]
        }
        let original = x
        RoomReduction.apply(&x)
        func energy(_ a: ArraySlice<Float>) -> Float { a.reduce(0) { $0 + $1*$1 } }
        #expect(x.count == original.count)
        #expect(x.allSatisfy { $0.isFinite && abs($0) <= 1 })
        #expect(abs(energy(x[...])/energy(original[...]) - 1) < 0.0001)
        #expect(energy(x[24400..<25500]) < 0.9 * energy(original[24400..<25500]))
        #expect(x[..<22000].allSatisfy { $0 == 0 })
    }

    @Test func dryRequiresPoolAndResetsAllTables() throws {
        var s = ApprovedSettingsTests().synthesizer()
        let missing = s.useDrySettings()
        let noFocus = s.useFocusedSettings()
        #expect(!noFocus && !s.focusDecay)
        #expect(!missing && !s.dryEnabled)
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        s.selector.database.sampleRate = 22050
        s.selector.database.pool = PCMPool(samples: [100, 200])
        for name in ["early.bin", "onsets.bin"] {
            try VoiceFile.write(s.selector.database, units: dir.appending(path: name))
        }
        s.hybridTiming = try HybridTiming(directory: dir, original: s.selector.database)
        s.dryPool = PCMPool(samples: [0])
        let truncated = s.useDrySettings()
        #expect(!truncated && !s.dryEnabled)
        s.dryPool = PCMPool(samples: [0, 0])
        let enabled = s.useDrySettings()
        #expect(enabled && s.refineVoice && s.dryEnabled)
        for table in [Synthesizer.TimingChoice.original, .early, .onsets] {
            #expect(s.selector(for: table).database.pool.floats(0..<2) == [0, 0])
        }
        let focused = s.useFocusedSettings()
        #expect(focused && s.focusDecay && s.dryEnabled)
        s.useDrySettings()
        #expect(!s.focusDecay && s.dryEnabled)
        s.useRefinedSettings()
        #expect(!s.dryEnabled)
        for table in [Synthesizer.TimingChoice.original, .early, .onsets] {
            #expect(s.selector(for: table).database.pool.floats(0..<2).first != 0)
        }
    }
}

extension RoomReductionTests {
    @Test func additionalReductionIsBandLimited() {
        func difference(_ frequency: Double) -> Double {
            // A short tone with a weak delayed copy across a block boundary.
            var x = [Float](repeating: 0, count: 30000)
            for j in 0..<860 {
                let fade = min(1, Double(min(j,859-j))/100)
                let v = Float(0.2*fade*sin(2*Double.pi*frequency*Double(j)/22050))
                x[23000+j] = v
                x[24400+j] = v * 0.11
            }
            var y = x
            RoomReduction.apply(&x)
            RoomReduction.apply(&y, focused: true)
            #expect(x.count == y.count)
            #expect(y.allSatisfy { $0.isFinite && abs($0) <= 1 })
            func ratio(_ samples: [Float]) -> Double {
                func energy(_ start: Int) -> Double {
                    samples[start..<(start+860)].reduce(0.0) { $0 + Double($1*$1) }
                }
                return energy(24400)/energy(23000)
            }
            return 10*log10(ratio(y)/ratio(x))
        }
        #expect(difference(750) < -0.1)
        #expect(abs(difference(5600)) < 0.01)
    }
}
