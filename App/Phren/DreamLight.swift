import Foundation
import simd

// A dream, as the body shows it: each remembered moment becomes a constellation of light inside
// the bell, one after another, coloured by the dream's tone and moved by its shape, while the body
// twitches and the pulse changes as dreamers' do. A view of the creature only; nothing here
// writes creature state.
//
// Shared with the offscreen harness in `App/Snapshot` and the app tests, so it stays free of
// UIKit, FoundationModels and the store.

/// A dream playing now: what the expression engine needs each frame.
struct DreamCue: Equatable, Sendable {
    /// One motif per remembered moment, in the order they are dreamt (1 to 3).
    var motifs: [DreamMotif]
    var shape: DreamShape
    /// -1 (troubled) to 1 (warm).
    var tone: Double
    /// Seconds since the dream began to play.
    var clock: Double
    /// Places the constellations differently in each dream.
    var seed: UInt32

    static let fadeIn = 6.0
    static let fadeOut = 8.0

    /// How long a dream plays: every moment twice (a lone one three times), then it fades.
    static func duration(count: Int, shape: DreamShape) -> Double {
        let n = max(count, 1)
        let loops = n == 1 ? 3 : 2
        return Double(n * loops) * shape.segmentSeconds + fadeOut
    }

    var duration: Double { Self.duration(count: motifs.count, shape: shape) }
    var isOver: Bool { clock >= duration }

    /// 0 to 1: rises slowly at the start, falls slowly at the end.
    var level: Double {
        guard clock >= 0, !isOver else { return 0 }
        let rise = min(clock / Self.fadeIn, 1)
        let fall = min((duration - clock) / Self.fadeOut, 1)
        let x = min(rise, fall)
        return x * x * (3 - 2 * x)
    }

    /// Which moment holds the stage, and how far through it: `i + f`, `i` wrapping over the motifs.
    var segment: Double {
        let n = Double(max(motifs.count, 1))
        let s = max(clock, 0) / shape.segmentSeconds
        return s - n * (s / n).rounded(.down)
    }

    /// The motif on stage now.
    var current: DreamMotif {
        motifs.isEmpty ? .cluster : motifs[min(Int(segment), motifs.count - 1)]
    }

    /// Motifs (3 bits each), how many less one (2 bits) and the shape (3 bits), as an integer
    /// a float carries exactly. The shader unpacks it.
    var packed: Int {
        var bits = 0
        for (i, m) in motifs.prefix(3).enumerated() { bits |= m.rawValue << (3 * i) }
        bits |= (max(min(motifs.count, 3), 1) - 1) << 9
        bits |= shape.index << 11
        return bits
    }

    /// `ExpressionLight.h`: level, clock, tone, packed; and `g.z`, `g.w`: segment, seed.
    func encode(into L: inout ExpressionLight, gain: Double) {
        L.h = SIMD4<Float>(Float(level * gain), Float(clock), Float(tone), Float(packed))
        L.g.z = Float(segment)
        L.g.w = Float(seed & 0xFFFF)
    }
}

/// How a dream moves the body: twitches, a quicker and shallower pulse, a little sway with the
/// rocked moments. Its own randomness; view only.
struct DreamBody: Sendable {
    /// The current twitch, 1 at onset and decaying; signed side for the sway.
    private(set) var twitch = 0.0
    private(set) var side = 1.0
    private var next = 2.0

    /// One frame. `random` returns 0...1.
    mutating func step(dt: Double, cue: DreamCue?, random: () -> Double) {
        twitch = max(twitch - dt * 3.2, 0)
        guard let cue, cue.level > 0.2 else { return }
        next -= dt
        if next <= 0 {
            // Troubled dreams twitch more often.
            let calm = 0.5 + 0.5 * (cue.tone + 1) / 2
            next = (1.5 + 5 * random()) * calm
            twitch = 0.55 + 0.45 * random()
            side = random() < 0.5 ? -1 : 1
        }
    }

    /// Lays the dream over the waking pose.
    func apply(to q: inout Pose, cue: DreamCue) {
        let lv = cue.level
        guard lv > 0.001 else { return }
        let tw = twitch * lv
        // The pulse: fewer long rests, a shallow flutter riding each beat.
        q.pause *= 1 - 0.8 * lv
        q.amplitude *= 1 - 0.15 * lv + 0.35 * tw
        q.doublePulse = max(q.doublePulse, 0.35 * lv)
        // A twitch: the bell jerks taller, the tentacles flick in, it shifts aside.
        q.stretch += Float(0.07 * tw)
        q.curl = min(q.curl + Float(0.55 * tw), 1)
        var sway = 0.09 * tw * side
        if cue.current == .rocked { sway += 0.12 * lv * sin(cue.clock * 0.55) }
        if cue.current == .scare { q.curl = min(q.curl + Float(0.25 * lv), 1) }
        q.sway += Float(sway)
    }
}
