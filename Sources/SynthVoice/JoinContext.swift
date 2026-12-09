import Foundation
import SynthDSP

/// Cepstra a little before and after each unit's two cuts, read from the
/// pool (which keeps whole recordings, so a unit's surroundings are there).
/// A join of A then B splices A's left context onto B's right one; how far
/// A's frame after its end is from B's frame after its start (and likewise
/// before) is how different the two tokens of the shared phone sound around
/// the splice, which one frame at the cut measures poorly in noise.
public struct JoinContext: Sendable {
    /// Greatest distance of the context frames from the cut; nearer in a
    /// phone shorter than twice that, so frames stay inside it.
    public static let offsetSeconds = 0.020
    public static let width = JoinFeatures.cepstrumCount
    /// Per unit, four frames of `width`: start-before, start-after,
    /// end-before, end-after.
    public var cepstra: [Float]

    public enum Frame: Int { case startBefore, startAfter, endBefore, endAfter }

    public init(cepstra: [Float]) { self.cepstra = cepstra }

    public func frame(_ unit: Int, _ which: Frame) -> ArraySlice<Float> {
        let base = (unit * 4 + which.rawValue) * Self.width
        return cepstra[base..<(base + Self.width)]
    }

    /// Computes the frames for every unit of `database`.
    public static func compute(_ database: UnitDatabase) -> JoinContext? {
        guard let extractor = MFCCExtractor(configuration: .init(sampleRate: database.sampleRate)) else { return nil }
        let offset = Int((offsetSeconds * database.sampleRate).rounded())
        let reach = offset + extractor.configuration.windowLength
        let minimumOffset = extractor.configuration.hop / 2
        let units = database.units
        let chunk = 4_096
        let chunks = (units.count + chunk - 1) / chunk
        var all = [Float](repeating: 0, count: units.count * 4 * width)
        all.withUnsafeMutableBufferPointer { buffer in
            // Each chunk writes only its own units' frames.
            nonisolated(unsafe) let out = buffer
            DispatchQueue.concurrentPerform(iterations: chunks) { c in
                for i in (c * chunk)..<min(units.count, (c + 1) * chunk) {
                    var k = i * 4 * width
                    // Half a phone's length from its cut to its edge, so frames
                    // stay inside the phone (the cut is near its middle).
                    let u = units[i]
                    for (cut, half) in [(u.start, u.boundary - u.start), (u.end, u.end - u.boundary)] {
                        let samples = database.pool.floats((cut - reach)..<(cut + reach))
                        let near = min(offset, max(minimumOffset, half / 2))
                        for centre in [reach - near, reach + near] {
                            for v in extractor.staticCepstrum(samples, centredOn: centre).prefix(width) { out[k] = v; k += 1 }
                        }
                    }
                }
            }
        }
        return JoinContext(cepstra: all)
    }
}
