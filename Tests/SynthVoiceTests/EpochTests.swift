import Foundation
import Testing
@testable import SynthText
@testable import SynthVoice

@Suite("Epochs")
struct EpochTests {
    @Test func fileRoundTrips() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "epochs-\(UUID()).bin")
        defer { try? FileManager.default.removeItem(at: url) }
        let epochs: [UInt32] = [3, 90, 4_000_000_000]
        try EpochFile.write(epochs, to: url)
        #expect(try EpochFile.read(url) == epochs)
    }

    @Test func badFilesAreErrors() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "epochs-\(UUID()).bin")
        defer { try? FileManager.default.removeItem(at: url) }
        try EpochFile.write([5, 9], to: url)
        let good = try Data(contentsOf: url)
        try good.prefix(good.count - 2).write(to: url)
        #expect(throws: EpochFile.FormatError.truncated) { try EpochFile.read(url) }
        var bad = good
        bad[0] ^= 0xFF
        try bad.write(to: url)
        #expect(throws: EpochFile.FormatError.badMagic) { try EpochFile.read(url) }
        try EpochFile.write([9, 5], to: url)
        #expect(throws: EpochFile.FormatError.unsorted) { try EpochFile.read(url) }
    }

    @Test func rangeLookupIsHalfOpen() {
        var database = ToyVoice.make()
        database.epochs = [10, 20, 30, 40]
        #expect(Array(database.epochs(in: 20..<40)) == [20, 30])
        #expect(Array(database.epochs(in: 0..<10)).isEmpty)
        #expect(Array(database.epochs(in: 41..<99)).isEmpty)
    }

    @Test func contiguousRenderingCarriesEpochsThrough() {
        var database = ToyVoice.make()
        database.epochs = stride(from: 0, to: 16_000, by: 80).map(UInt32.init)
        let rendering = Concatenator(database: database).renderDetailed([0, 1, 2])
        let start = database.units[0].start
        let expected = database.epochs.map(Int.init).filter { $0 >= start && $0 < database.units[2].end }.map { $0 - start }
        #expect(rendering.epochs == expected)
        #expect(rendering.unitStarts == [0, 1_500, 3_000])
        #expect(rendering.unitBoundaries == [750, 2_250, 3_750])
    }

    @Test func joinedRenderingKeepsEpochsSortedAndInside() {
        var database = ToyVoice.make()
        // Offset so one epoch falls in the crossfade's incoming half.
        database.epochs = stride(from: 60, to: 16_000, by: 80).map(UInt32.init)
        // sil-M, M-AA from utterance 0, then AA-M from utterance 1: one join.
        let rendering = Concatenator(database: database).renderDetailed([0, 1, 6])
        // The fade starts at 3000 and lasts one 80-sample period; the incoming
        // unit's epoch at pool 12060 lands in its second half (the aligner may
        // shift the unit by part of a period).
        #expect(rendering.epochs.contains { (3_040..<3_080).contains($0) }, "\(rendering.epochs.filter { $0 > 2_900 && $0 < 3_200 })")
        #expect(rendering.epochs == rendering.epochs.sorted())
        #expect(rendering.epochs.allSatisfy { $0 >= 0 && $0 < rendering.samples.count })
        // No period is doubled or halved by the join.
        let gaps = zip(rendering.epochs.dropFirst(), rendering.epochs).map { $0 - $1 }
        #expect(gaps.allSatisfy { $0 > 40 && $0 < 160 }, "\(gaps)")
    }
}
