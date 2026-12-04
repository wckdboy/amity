import Foundation
import Testing

/// The beat detector on synthetic sound: clicks at a known tempo, silence, a sudden bang.
@Suite("Hearing")
struct HearingTests {
    static let rate = 44_100.0

    /// Short noise bursts every `60 / bpm` seconds, quiet noise in between.
    static func clicks(bpm: Double, seconds: Double) -> [Float] {
        var rng = SplitMix(state: 7)
        let n = Int(seconds * rate), period = Int(rate * 60 / bpm), click = Int(rate * 0.012)
        return (0..<n).map { i in
            let noise = Float.random(in: -1...1, using: &rng)
            return i % period < click ? noise * 0.8 : noise * 0.002
        }
    }

    static func feed(_ hearing: inout Hearing, _ samples: [Float]) -> Double? {
        var startle: Double?
        var i = 0
        while i < samples.count {
            let chunk = Array(samples[i..<min(i + 4096, samples.count)])
            if let s = chunk.withUnsafeBufferPointer({ hearing.feed($0) }) { startle = max(startle ?? 0, s) }
            i += 4096
        }
        return startle
    }

    @Test(arguments: [100.0, 120.0, 140.0])
    func findsTheTempoOfAClickTrack(bpm: Double) {
        var hearing = Hearing(sampleRate: Self.rate)
        _ = Self.feed(&hearing, Self.clicks(bpm: bpm, seconds: 10))
        let tempo = hearing.tempo
        #expect(tempo != nil, "no beat heard")
        #expect(tempo.map { abs($0.bpm - bpm) / bpm < 0.04 } == true, "heard \(String(describing: tempo))")
        #expect((tempo?.confidence ?? 0) > 0.2)
    }

    @Test func silenceHasNoBeat() {
        var hearing = Hearing(sampleRate: Self.rate)
        _ = Self.feed(&hearing, [Float](repeating: 0, count: Int(Self.rate * 8)))
        #expect(hearing.tempo == nil)
    }

    @Test func aSuddenBangStartlesAndQuietDoesNot() {
        var hearing = Hearing(sampleRate: Self.rate)
        var rng = SplitMix(state: 3)
        let quiet = (0..<Int(Self.rate * 2)).map { _ in Float.random(in: -1...1, using: &rng) * 0.001 }
        #expect(Self.feed(&hearing, quiet) == nil)
        let bang = (0..<Int(Self.rate * 0.1)).map { _ in Float.random(in: -1...1, using: &rng) * 0.9 }
        let s = Self.feed(&hearing, bang)
        #expect(s.map { $0 >= 0.2 && $0 <= 1 } == true)
    }
}
