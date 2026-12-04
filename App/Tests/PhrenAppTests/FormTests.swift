import Foundation
import PhrenCore
import Testing

/// `Form` maps any genome, including out-of-range values, into the shapes the renderer can draw.
@Suite("Form bounds")
struct FormTests {
    /// Inclusive, with room for rounding at the ends.
    func within(_ x: Double, _ lo: Double, _ hi: Double) -> Bool { x >= lo - 1e-9 && x <= hi + 1e-9 }

    static func body(_ r: inout SplitMix, wild: Bool) -> Genome.Body {
        func v() -> Double { wild ? Double.random(in: -2...3, using: &r) : Double.random(in: 0...1, using: &r) }
        return Genome.Body(
            hues: [v()], saturation: v(), lightness: v(), size: v(), roundness: v(), translucency: v(),
            glow: v(), eyeSpacing: v(), eyeSize: v(), wobble: v(),
            ripplePhases: (0..<Int.random(in: 0...5, using: &r)).map { _ in min(max(v(), 0), 1) })
    }

    @Test(arguments: [false, true])
    func everyFieldStaysInItsRange(wild: Bool) {
        var r = SplitMix(state: wild ? 99 : 1)
        for _ in 0..<2000 {
            let f = Form(Self.body(&r, wild: wild))
            #expect(within(f.bellAspect, 0.4, 1.05))
            #expect(within(f.marginCut, -0.14, 0.18))
            #expect(within(f.wallTop, 0.24, 0.40))
            #expect(within(f.wallSide, 0.07, 0.13))
            #expect(within(f.radiusScale, 0.17, 0.26))
            #expect([8, 12, 16, 24].contains(f.tentacles))
            #expect(within(f.tentacleLength, 0.12, 0.32))
            #expect([4, 8, 16].contains(f.canals))
            #expect([8, 16].contains(f.scallops))
            #expect(within(f.scallopDepth, 0.02, 0.08))
            #expect(within(f.oralLength, 0.7, 2.0))
            #expect((0...1).contains(f.frill) && (0...1).contains(f.milk) && (0...1).contains(f.organGlow))
            #expect(within(f.gonadSize, 0.13, 0.20))
            #expect(within(f.jiggle, 0.2, 1.2))
        }
    }

    @Test func spreadIsClampedAndCentred() {
        #expect(Form.spread(0.5, mean: 0.5, amount: 0.2) == 0.5)
        #expect(Form.spread(-10, mean: 0.5, amount: 0.2) == 0)
        #expect(Form.spread(10, mean: 0.5, amount: 0.2) == 1)
    }

    @Test func hatchedGenomesGiveDifferentForms() {
        var forms: Set<String> = []
        for t in 0..<40 {
            let m = Moment(unixTime: 1_800_000_000 + Int64(t) * 7919, utcOffsetSeconds: 3600)
            let f = Form(GenomeDerivation.derive(from: m).body)
            forms.insert("\(f.tentacles)-\(f.canals)-\(f.scallops)-\(f.branched)")
        }
        #expect(forms.count > 3)
    }
}
