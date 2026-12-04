import CoreGraphics
import Foundation
import PhrenCore
import simd

// Dream scenes: `DreamLight.swift` through the real renderer, on a sleeping creature.
//   .dreams.png         asleep with no dream, then each motif mid-dream: hatching (its palette swirling), a touch (a hand),
//                       held or rocked (a swaying wave), a reunion (two lights meeting), a scare
//                       (a dark flicker), a stroke, sleep (drifting embers), something made
//   .dreams.shapes.png  one dream (a touch, then a reunion) in each shape: returning, falling,
//                       warmth, chase, drifting, rain
//   .dreams.tone.png    the same touch, troubled (-1), neutral and warm (+1)
//   .dreams.strip.png   one whole dream, wide, every 7 s: it fades in, the camera pushes in, the
//                       moments pass, it fades out
//   .dreams.cell.png    the same motifs on a newly hatched cell
// The dream clock is driven by the harness as the app's DreamKeeper drives it.

@MainActor
func dreamSheets(_ o: Offscreen, life: Life) {
    var sleeping = life
    _ = try? sleeping.record(.sessionEnded, at: sleeping.state.tick + 1)

    /// A sleeping creature watching `cue` up to `until` seconds into the dream. The camera pushes
    /// in with the dream's level, as in the app.
    func dreaming(_ cue: DreamCue, until: Double, maturity: Double? = nil, framing: Float = 0.3) -> Sim {
        let s = Sim(sleeping, seed: 11, maturity: maturity, framing: framing)
        s.state.activity = .sleep
        s.state.pressures.fatigue = 0.9
        s.run(3)
        var c = cue
        let step = 1.0 / 30
        while c.clock < until {
            c.clock += step
            s.body.thought = ThoughtCue(memoryRefs: [1], tone: c.tone, tick: s.state.tick, dream: c)
            s.body.framing = framing + Float(0.5 * c.level) * (1 - framing) * 0.6
            s.run(step)
        }
        let l = s.body.expressionLight
        print(String(format: "dream %@ %@ t=%.0fs level %.2f seg %.2f | pause %.2f amp %.2f curl %.2f stretch %+.2f",
                     c.current.rawValue.description, c.shape.rawValue, c.clock, l.h.x, l.g.z, s.body.pose.pause,
                     s.body.pose.amplitude, s.body.pose.curl, s.body.pose.stretch))
        return s
    }
    func cue(_ motifs: [DreamMotif], _ shape: DreamShape = .returning, tone: Double = 0.5) -> DreamCue {
        DreamCue(motifs: motifs, shape: shape, tone: tone, clock: 0, seed: 1234)
    }

    // Each motif, halfway through its moment.
    // The first frame is the same creature asleep with no dream, for comparison.
    var motifs: [CGImage] = [shot(o, dreaming(cue([.hand]), until: 0), square: true)]
    for m in DreamMotif.allCases {
        let tone = m == .scare ? -0.7 : 0.6
        motifs.append(shot(o, dreaming(cue([m], tone: tone), until: 7), square: true))
    }
    sheet(motifs, columns: 3, scale: 0.3, to: out(".dreams"))

    // Each shape.
    var shapes: [CGImage] = []
    for sh in DreamShape.allCases {
        shapes.append(shot(o, dreaming(cue([.hand, .meeting], sh), until: sh.segmentSeconds * 0.55), square: true))
    }
    sheet(shapes, columns: 3, scale: 0.3, to: out(".dreams.shapes"))

    // Tone.
    var tones: [CGImage] = []
    for t in [-1.0, 0, 1] { tones.append(shot(o, dreaming(cue([.hand], .drifting, tone: t), until: 9), square: true)) }
    sheet(tones, scale: 0.3, to: out(".dreams.tone"))

    // One whole dream, wide.
    let whole = cue([.hatch, .hand, .rocked], .warmth, tone: 0.4)
    var strip: [CGImage] = []
    var at = 1.0
    while at < whole.duration {
        strip.append(shot(o, dreaming(whole, until: at, framing: 0)))
        at += 7
    }
    sheet(strip, columns: 7, scale: 0.16, to: out(".dreams.strip"))

    // A newly hatched cell.
    var cells: [CGImage] = []
    for m in [DreamMotif.hatch, .hand, .rocked, .meeting] {
        cells.append(shot(o, dreaming(cue([m]), until: 7, maturity: 0, framing: 0.85), square: true))
    }
    sheet(cells, scale: 0.3, to: out(".dreams.cell"))
}
