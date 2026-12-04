import CoreGraphics
import Foundation
import PhrenCore
import simd

// Expression scenes: the body language of `Expression.swift` through the real renderer.
//   .feelings.png  eight feelings, staged by setting pressures and activity: calm, excited,
//                  afraid, sleepy, joyful, curious, shy, content
//   .light.png     the light language: greeting, joy sparkle, curiosity sweep, fear strobe,
//                  contented wave, sleepy ember, its song, a first, a thought, the beat, eye
//                  contact, face down
//   .startle.png   a sudden loud sound: before, the flinch, the fleeing jets, settling
// Pressures are staged in the harness only; the app never writes them.

@MainActor
func expressionSheets(_ o: Offscreen, life: Life) {
    func staged(_ f: (inout CreatureState) -> Void) -> Sim {
        let s = Sim(life, seed: 11, framing: 0.62)
        s.state.bond.trust = 0.6
        s.state.bond.familiarity = 0.5
        f(&s.state)
        return s
    }
    func calmP(_ s: inout CreatureState) {
        s.pressures = Pressures(arousal: 0.3, valence: 0.55, curiosity: 0.3, fatigue: 0.2, unease: 0.05, warmth: 0.3)
        s.activity = .drift
    }

    // Feelings.
    let feelings: [(String, (inout CreatureState) -> Void)] = [
        ("calm", { calmP(&$0) }),
        ("excited", { calmP(&$0); $0.pressures.arousal = 0.95; $0.pressures.valence = 0.6; $0.activity = .explore }),
        ("afraid", { calmP(&$0); $0.pressures.unease = 0.9; $0.pressures.arousal = 0.7; $0.pressures.valence = 0.2 }),
        ("sleepy", { calmP(&$0); $0.pressures.fatigue = 0.95; $0.pressures.arousal = 0.05 }),
        ("joyful", { calmP(&$0); $0.pressures.valence = 0.95; $0.pressures.arousal = 0.7; $0.activity = .play }),
        ("curious", { calmP(&$0); $0.pressures.curiosity = 0.95; $0.activity = .explore }),
        ("shy", { calmP(&$0); $0.pressures.valence = 0.2; $0.bond.trust = 0.1; $0.bond.roughness = 0.6; $0.activity = .hide }),
        ("content", { calmP(&$0); $0.pressures.valence = 0.85; $0.pressures.warmth = 0.8; $0.pressures.arousal = 0.15 }),
    ]
    var shots: [CGImage] = []
    for (name, f) in feelings {
        let s = staged(f)
        s.run(7)
        print(String(format: "feeling %-8@ -> %@ | rate %.2f curl %.2f spiral %.2f rise %+.2f stretch %+.2f",
                     name, s.body.expression.feelings.summary, s.body.pose.rate, s.body.pose.curl,
                     s.body.pose.spiral, s.body.pose.rise, s.body.pose.stretch))
        shots.append(shot(o, s, square: true))
    }
    sheet(shots, columns: 4, scale: 0.3, to: out(".feelings"))

    // The light language.
    var lights: [CGImage] = []
    func light(_ name: String, setup: (Sim) -> Void, run seconds: Double) {
        let s = staged { calmP(&$0) }
        setup(s)
        s.run(seconds)
        let l = s.body.expressionLight
        print(String(format: "light %-10@ a %.2f %.2f %.2f %.2f b %.2f %.2f %.2f c %.2f %.2f d %.2f %.2f e %.2f f %+.2f %.2f %.2f %.2f",
                     name, l.a.x, l.a.y, l.a.z, l.a.w, l.b.y, l.b.z, l.b.w, l.c.x, l.c.y, l.d.x, l.d.z, l.e.x,
                     l.f.x, l.f.y, l.f.z, l.f.w))
        lights.append(shot(o, s, square: true))
    }
    // Greeting: it arrives at the first frame of a session.
    light("greeting", setup: { _ in }, run: 1.1)
    light("joy", setup: { $0.state.pressures.valence = 0.95; $0.state.pressures.arousal = 0.7; $0.state.activity = .play }, run: 6)
    light("curiosity", setup: { $0.state.pressures.curiosity = 0.95; $0.state.activity = .explore }, run: 6)
    // Fear: rendered on a strobe flash (the strobe is irregular; step until it is lit).
    do {
        let s = staged { calmP(&$0); $0.pressures.unease = 0.9; $0.pressures.arousal = 0.7 }
        s.run(5)
        var n = 0
        while s.body.expressionLight.b.y < 0.1 && n < 120 { s.run(1.0 / 60); n += 1 }
        print(String(format: "light fear       strobe %.2f desat %.2f gain %.2f", s.body.expressionLight.b.y,
                     s.body.expressionLight.f.y, s.body.expressionLight.f.z))
        lights.append(shot(o, s, square: true))
    }
    light("content", setup: { $0.state.pressures.valence = 0.85; $0.state.pressures.warmth = 0.8; $0.state.pressures.arousal = 0.15 }, run: 6)
    do {
        // Asleep: embers.
        var sleeping = life
        try? sleeping.record(.sessionEnded, at: sleeping.state.tick + 1)
        let s = Sim(sleeping, seed: 11, framing: 0.62)
        s.state.activity = .sleep
        s.state.pressures.fatigue = 0.9
        s.run(6)
        print(String(format: "light ember      %.2f curl %.2f spiral %.2f trail %.2f flinch %.2f | %@", s.body.expressionLight.c.x, s.body.pose.curl, s.body.pose.spiral, s.body.pose.trail, s.body.flinch, s.body.expression.feelings.summary), s.state.activity)
        lights.append(shot(o, s, square: true))
    }
    // Its song: content long enough for the first song (after about 20 s), caught mid-note.
    do {
        let s = staged { calmP(&$0); $0.pressures.valence = 0.85; $0.pressures.warmth = 0.8; $0.pressures.arousal = 0.15 }
        s.run(20)
        var n = 0
        while (s.body.expressionLight.c.y < 0.9 || s.body.expressionLight.g.y < 0.8) && n < 1200 { s.run(1.0 / 60); n += 1 }
        let song = Song(s.genome)
        print("light song       notes", song.notes.map { "\($0.semitone)/\($0.beats)" }, String(format: "tempo %.2f base %.0f Hz", song.tempo, song.base),
              String(format: "level %.2f bright %.2f", s.body.expressionLight.c.y, s.body.expressionLight.g.y))
        lights.append(shot(o, s, square: true))
    }
    // A first: one flash.
    do {
        let s = staged { calmP(&$0) }
        s.run(4)
        s.state.firsts.append(.made)
        s.run(0.5)
        lights.append(shot(o, s, square: true))
    }
    // A thought about two memories, warm.
    light("thought", setup: { s in
        let refs = Array(s.state.memories.prefix(2).map(\.id))
        s.body.thought = ThoughtCue(memoryRefs: refs.isEmpty ? [1, 2] : refs, tone: 0.8, tick: s.state.tick)
    }, run: 3)
    // The beat: music at 120 BPM, a happy creature; caught on a beat.
    do {
        let s = staged { calmP(&$0); $0.pressures.valence = 0.85; $0.pressures.arousal = 0.6 }
        var a = Ambient()
        a.beat = Rhythm(bpm: 120, anchor: Date(timeIntervalSince1970: 0.02), confidence: 0.9)
        a.music = 0.8
        s.body.ambient = a
        s.run(6)
        var n = 0
        while s.body.expressionLight.d.z < 0.5 && n < 60 { s.run(1.0 / 60); n += 1 }
        print(String(format: "light beat       lock %.2f shimmer %.2f pulse rate %.2f Hz", s.body.pose.beatLock,
                     s.body.expressionLight.d.z, s.body.pulseRate))
        lights.append(shot(o, s, square: true))
    }
    // Eye contact: someone looks right at it, and smiles.
    do {
        let s = staged { calmP(&$0) }
        s.run(2)
        let c = s.body.camera.viewProj * SIMD4<Float>(s.body.position, 1)
        var a = Ambient()
        a.face = true
        a.gaze = SIMD2(Double(c.x / c.w), Double(c.y / c.w))
        a.smile = 0.8
        s.body.ambient = a
        s.run(4)
        print(String(format: "light eyes       contact %.2f glow %.2f", s.body.eyeContact, s.body.expressionLight.g.x))
        lights.append(shot(o, s, square: true))
    }
    // Face down: curled and dim.
    light("face down", setup: { s in var a = Ambient(); a.faceDown = true; s.body.ambient = a }, run: 5)
    sheet(lights, columns: 4, scale: 0.3, to: out(".light"))

    // A sudden loud sound.
    do {
        let s = staged { calmP(&$0) }
        s.run(4)
        var frames: [CGImage] = [shot(o, s, square: true)]
        var a = Ambient()
        a.startle.fire(1)
        s.body.ambient = a
        for secs in [0.12, 0.5, 1.2, 4.0] {
            s.run(secs)
            print(String(format: "startle +%.2fs afraid %.2f flee %.2f curl %.2f", secs, s.body.expression.feelings.afraid,
                         s.body.pose.flee, s.body.pose.curl))
            frames.append(shot(o, s, square: true))
        }
        sheet(frames, scale: 0.3, to: out(".startle"))
    }
}
