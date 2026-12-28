import Foundation
import Testing
@testable import SynthVoice
import SynthText

@Suite("Light decay reduction")
struct DecayControlTests {
    func apply(_ input: [Float], _ strength: Float, edges: [Int] = [0,3200,4800,6400]) -> [Float] {
        var result = input
        Synthesizer.reduceDecay(&result, phones: [Phone.AH, .V, .sil].map { TargetPhone(phone: $0) },
                                edges: edges, rate: 16000, strength: strength)
        return result
    }

    @Test func fadeOnly() {
        let x = (0..<6400).map { i in
            Float(sin(Double(i) * Double.pi / 40)) * (i < 1600 ? 0.2 : 0.025)
        }
        let y = apply(x, 0.26)
        #expect(x.count == y.count)
        #expect(x[..<480] == y[..<480])
        #expect(x[3200...] == y[3200...])
        #expect(y[1920..<2400].map(abs).max()! < 0.023)
        #expect(apply(x, 0) == x)
        #expect(apply(x, 0.3, edges: [0,300,100,6400]) == x)
    }

    @Test func steadySpeechAndSilence() {
        let x = (0..<6400).map { Float(sin(Double($0) * Double.pi / 40)) * 0.2 }
        let y = apply(x, 0.26)
        #expect(zip(x,y).allSatisfy { abs($0-$1) < 0.0001 })
        let zero = [Float](repeating: 0, count: 6400)
        #expect(apply(zero, 0.26) == zero)
    }
}
