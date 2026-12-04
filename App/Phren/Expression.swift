import Foundation
import Observation
import PhrenCore
import simd

// Body language: how the creature's inner weather and the phone's live senses show, every frame,
// in its pulse, posture, tentacles, colour and a language of light. A view of the creature, never
// part of it: nothing here writes creature state, and none of the live signals is stored.
//
// Shared with the offscreen harness in `App/Snapshot`, so it stays free of UIKit and hardware.

// MARK: What the phone feels, live

/// Something that happened at a moment: a count that goes up each time, and how strong it was.
struct Impulse: Equatable, Sendable {
    var count = 0
    var level = 0.0

    mutating func fire(_ level: Double) {
        count &+= 1
        self.level = level
    }
}

/// A rhythm heard or felt: a music beat, or footsteps.
struct Rhythm: Equatable, Sendable {
    /// Beats (or steps) per minute.
    var bpm: Double
    /// A moment a beat fell on.
    var anchor: Date
    /// 0 (unsure) to 1 (clear and steady).
    var confidence: Double

    /// Where in the beat `date` falls, 0 to 1.
    func phase(at date: Date) -> Double {
        let beats = date.timeIntervalSince(anchor) * bpm / 60
        return beats - beats.rounded(.down)
    }
}

/// What the phone feels right now, from `SensorHub`'s live values, as plain numbers: the body never
/// sees Core Motion, ARKit or the microphone. View only; none of it becomes creature state.
struct Ambient: Sendable {
    /// Gravity in device coordinates, in g; zero when unknown.
    var gravity = SIMD3<Double>()
    /// How hard the person moves the phone, in g.
    var shake = 0.0
    /// Loudness around the phone, 0...1.
    var loudness = 0.0
    /// A face in front of the screen.
    var face = false

    // Hearing
    /// A sudden loud sound.
    var startle = Impulse()
    /// The beat of music nearby, when there is one.
    var beat: Rhythm?
    /// Voices nearby, and music, 0...1.
    var voice = 0.0
    var music = 0.0

    // A face, from the TrueDepth camera where there is one
    /// Where on the screen the person looks, x right and y up in -1...1; nil when unknown.
    var gaze: SIMD2<Double>?
    /// Smiling, surprised (brows up, jaw open), blinking: 0...1.
    var smile = 0.0
    var surprise = 0.0
    var blink = 0.0

    // The phone in the hand
    var faceDown = false
    var lifted = Impulse()
    /// A sharp shake of the phone.
    var jolt = Impulse()
    /// Footsteps while walking, when the phone feels them.
    var steps: Rhythm?
    /// A gentle rocking, 0...1.
    var rocking = 0.0

    // Its surroundings
    /// Air pressure trend in hPa per hour; negative is falling.
    var pressureTrend = 0.0
    /// Metres climbed (or, negative, descended) over the last minute or so.
    var climb = 0.0
    /// Compass heading in degrees, when known.
    var heading: Double?
    var screenBrightness = 0.5
    var lowPower = false
    /// 0 cool, 1 the phone is very hot.
    var thermal = 0.0
    var headphones = false
    var charging = false
}

// MARK: Feelings

/// A continuous blend of how it is, computed from its state and the moment. Names are for us; it
/// never shows them as labels. Each is 0...1 and they overlap freely.
struct Feelings: Equatable, Sendable {
    var calm = 1.0
    var excited = 0.0
    var afraid = 0.0
    var sleepy = 0.0
    var joyful = 0.0
    var curious = 0.0
    var shy = 0.0
    var content = 0.0

    static let names = ["calm", "excited", "afraid", "sleepy", "joyful", "curious", "shy", "content"]

    var values: [Double] { [calm, excited, afraid, sleepy, joyful, curious, shy, content] }

    /// Weights summing to 1, for blending per-feeling qualities.
    var weights: [Double] {
        let v = values
        let sum = max(v.reduce(0, +), 1e-6)
        return v.map { $0 / sum }
    }

    /// Blends one quality per feeling, in `names` order.
    func blend(_ q: [Double]) -> Double {
        zip(weights, q).reduce(0) { $0 + $1.0 * $1.1 }
    }

    /// "joyful 0.6 · curious 0.3": the strongest few, for the inspector.
    var summary: String {
        let pairs: [(String, Double)] = Array(zip(Self.names, values))
        let strong: [(String, Double)] = pairs.filter { $0.1 > 0.12 }.sorted { $0.1 > $1.1 }
        let words: [String] = strong.prefix(3).map { String(format: "%@ %.2f", $0.0, $0.1) }
        return words.joined(separator: " · ")
    }
}

// MARK: Its song

/// A short motif from the genome, the same for its whole life: notes for the voice and, in step
/// with them, places on the bell for the light. Derived on the fly, never stored.
struct Song: Equatable, Sendable {
    struct Note: Equatable, Sendable {
        /// Semitones above the base pitch.
        var semitone: Int
        /// Length in beats.
        var beats: Double
    }

    var base: Double
    var breathiness: Double
    var notes: [Note]
    /// Beats per second.
    var tempo: Double
    var hue: Double

    var duration: Double { notes.reduce(0) { $0 + $1.beats } / tempo }

    init(_ genome: Genome) {
        var rng = SplitMix(state: genome.seed ^ 0x5048_5245_4E53_4F4E)
        func unit() -> Double { Double(rng.next() >> 11) / Double(1 << 53) }
        // Hummed an octave below its speaking pitch, so the song stays soft.
        base = min(max(genome.voice.pitch, 250), 900) / 2
        breathiness = min(max(genome.voice.breathiness, 0), 1)
        let step = genome.voice.interval
        // A small scale within one octave, built on its favourite interval.
        let scale = Array(Set([0, min(step, 12 - step), max(step, 12 - step), 12])).sorted()
        let count = 4 + Int(unit() * 3.99)
        var notes: [Note] = []
        var last = 0
        for i in 0..<count {
            var pick = scale[Int(unit() * Double(scale.count)) % scale.count]
            if i == 0 { pick = 0 }
            if pick == last && i > 0 { pick = scale[(scale.firstIndex(of: pick)! + 1) % scale.count] }
            let beats = [1.0, 1.0, 0.5, 2.0, 1.5][Int(unit() * 4.99)]
            notes.append(Note(semitone: pick, beats: i == count - 1 ? max(beats, 2) : beats))
            last = pick
        }
        self.notes = notes
        tempo = 2.2 + 1.4 * unit()
        hue = genome.body.hues.last ?? 0.5
    }

    /// The note playing `t` seconds into the song, and how far through it (0...1); nil after it ends.
    func note(at t: Double) -> (index: Int, through: Double)? {
        guard t >= 0 else { return nil }
        var start = 0.0
        for (i, n) in notes.enumerated() {
            let len = n.beats / tempo
            if t < start + len { return (i, (t - start) / len) }
            start += len
        }
        return nil
    }
}

// MARK: What the body does with it

/// How the feelings shape the body this frame. Read by `BodyModel`'s pulse, steering and chains.
struct Pose: Sendable {
    /// Pulse rate multiplier, amplitude multiplier.
    var rate = 1.0
    var amplitude = 1.0
    /// Joy: a second, smaller contraction inside each beat.
    var doublePulse = 0.0
    /// Sleepiness: the chance of a long rest after a beat.
    var pause = 0.0
    /// How strongly the pulse locks to the music's beat.
    var beatLock = 0.0
    /// Fleeing: jets away from the person.
    var flee: Float = 0
    /// Rising (curious, alert, basking) or sinking (shy, sulking, sleepy), in world units.
    var rise: Float = 0
    /// Toward the glass (+) or back into the water (-), in world units.
    var depth: Float = 0
    /// Bell height: taller (+) or squashed (-), a fraction.
    var stretch: Float = 0
    /// Turning its face toward the screen, 0...1.
    var attend: Float = 0
    /// Tentacles and oral arms: curled in tight, trailing long, twisting in spirals; 0...1.
    var curl: Float = 0
    var trail: Float = 0
    var spiral: Float = 0
    /// Overall speed of movement (heat slows it).
    var speed: Float = 1
    /// Restless: it picks new places more often.
    var restless: Float = 0
    /// Swaying side to side with footsteps, world units, signed.
    var sway: Float = 0
    /// A slow lean toward the compass heading, in world x and z.
    var drift = SIMD2<Float>()
}

/// The light language, as the bell shader reads it (`ExpressionLight` in Renderer.metal; layout
/// must match). Eight float4s.
struct ExpressionLight: Sendable, Equatable {
    /// greeting level, greeting age (s), joy sparkle, curiosity sweep
    var a = SIMD4<Float>()
    /// sweep angle, fear strobe (0...1 now), contented wave, wave phase
    var b = SIMD4<Float>()
    /// sleepy ember, song level, song angle, song hue
    var c = SIMD4<Float>()
    /// first-flash level, first age (s), beat shimmer, blink (margin dims)
    var d = SIMD4<Float>()
    /// thought level, thought pattern (24 bits), thought tone (-1...1), thought turn
    var e = SIMD4<Float>()
    /// warm (+) or cool (-), desaturate, light gain (flicker and dimming), inner glow
    var f = SIMD4<Float>(0, 0, 1, 0)
    /// eye-contact glow, song note brightness, 0, 0
    var g = SIMD4<Float>()
    /// a dream (`DreamCue.encode`): level, clock (s), tone, packed motifs and shape; with
    /// `g.z` (which moment, and how far through) and `g.w` (seed)
    var h = SIMD4<Float>()
}

/// Moments the body wants felt or heard. Drained each frame by the view (haptics, voice).
enum Cue: Equatable, Sendable {
    /// A contraction began: its strength, and whether a finger is holding it.
    case pulse(strength: Double, held: Bool)
    case greet
    case startle(Double)
    /// A note of its song: semitones above its base pitch, seconds.
    case sing(semitone: Int, seconds: Double)
    case first
    case touched(Touch.Kind)
    /// The phone was shaken hard.
    case jolt(Double)
}

/// An `.imagined` thought, as the light shows it.
struct ThoughtCue: Equatable, Sendable {
    var memoryRefs: [Int64]
    var tone: Double
    /// When it was thought, in creature ticks.
    var tick: Int64
    /// While the thought plays as a dream (`DreamLight.swift`).
    var dream: DreamCue? = nil
}

/// What the body knows that the engine needs this frame.
struct BodyContext: Sendable {
    /// A finger resting on it, a finger stroking it: 0...1.
    var hold: Float = 0
    var stroke: Float = 0
    /// The person's gaze is on it.
    var eyeContact: Float = 0
}

// MARK: The engine

/// Turns state, genome and the live senses into `Feelings`, a `Pose` and an `ExpressionLight`, a
/// frame at a time. Every quality eases continuously; transient reactions (a startle, a greeting,
/// a song) decay on their own clocks. It has its own randomness and never writes creature state.
@MainActor
final class ExpressionEngine {
    private(set) var feelings = Feelings()
    private(set) var pose = Pose()
    private(set) var light = ExpressionLight()
    /// The live reactions, for the inspector: what made it react last.
    private(set) var lastReaction = ""

    private var rng: SplitMix
    private var time = 0.0
    private var song: Song?
    private var songSeed: UInt64?

    // Transients, each 0...1 and decaying.
    private var startle = 0.0
    private var alert = 0.0
    private var surprise = 0.0
    private var smileGlow = 0.0
    private var habituation = 1.0

    private var greetAge = 100.0
    private var greetLevel = 0.0
    private var firstAge = 100.0
    private var songStart: Double?
    private var songNote = -1
    private var nextSong = 20.0
    private var sweep = 0.0
    private var wavePhase = 0.0
    private var strobeClock = 0.0
    private var flickerTarget = 1.0
    private var flicker = 1.0
    private var beatEnvelope = 0.0
    private var lastBeatIndex: Int?
    private var blinkDim = 0.0
    private var lastBlink = 0.0
    private var drift = SIMD2<Float>()
    private var smoothedHeading: Double?
    private var dreamBody = DreamBody()
    private var dream: DreamCue?

    // Edges.
    private var seen: (startle: Int, lifted: Int, jolt: Int)?
    private var lastFace = false
    private var faceAwaySince = 0.0
    private var lastPresent: Bool?
    private var firsts: Int?
    private var lastSurprise = 0.0

    private(set) var cues: [Cue] = []

    /// How startled it is right now, 0...1.
    var startled: Double { startle }

    init(seed: UInt64) {
        rng = SplitMix(state: seed ^ 0x4558_5052_4553_5321)
    }

    private func random(_ lo: Double, _ hi: Double) -> Double { Double.random(in: lo...hi, using: &rng) }

    func takeCues() -> [Cue] {
        defer { cues.removeAll(keepingCapacity: true) }
        return cues
    }

    private func cue(_ c: Cue) {
        if cues.count > 32 { cues.removeFirst() }
        cues.append(c)
    }

    /// One frame.
    func step(dt: Double, date: Date, state: CreatureState, genome: Genome, ambient a: Ambient, body: BodyContext,
              thought: ThoughtCue?) {
        time += dt
        if songSeed != genome.seed {
            songSeed = genome.seed
            song = Song(genome)
        }
        let s = state
        let t = genome.temperament
        let asleep = s.activity == .sleep

        // Live edges: startles, being lifted, a hard shake, a face arriving, a first.
        habituation += (1 - habituation) * min(dt / 45, 1)
        if let seen {
            if a.startle.count != seen.startle && !asleep {
                // Bolder creatures flinch less, and repeated sounds matter less and less.
                let response = a.startle.level * (1.15 - 0.7 * t.boldness) * habituation
                habituation *= 0.55
                if response > 0.1 {
                    startle = max(startle, min(response, 1))
                    cue(.startle(response))
                    lastReaction = String(format: "startled %.2f", response)
                }
            }
            if a.lifted.count != seen.lifted {
                alert = max(alert, 0.6 + 0.4 * a.lifted.level)
                lastReaction = "picked up"
            }
            if a.jolt.count != seen.jolt {
                startle = max(startle, 0.8 * a.jolt.level + 0.2)
                cue(.jolt(a.jolt.level))
                lastReaction = "shaken"
            }
        }
        seen = (a.startle.count, a.lifted.count, a.jolt.count)

        // A greeting when you arrive: the session beginning, or your face back after a while.
        let present = s.userPresent
        var arrived = false
        if let lastPresent, present && !lastPresent { arrived = true }
        if lastPresent == nil && present { arrived = true }
        lastPresent = present
        if a.face && !lastFace && time - faceAwaySince > 20 { arrived = true }
        if !a.face && lastFace { faceAwaySince = time }
        lastFace = a.face
        if arrived && !asleep {
            greetAge = 0
            greetLevel = 0.35 + 0.65 * min(s.bond.familiarity + s.bond.trust, 1)
            cue(.greet)
            lastReaction = "greeted you"
        }
        if let firsts, s.firsts.count > firsts {
            firstAge = 0
            cue(.first)
            lastReaction = "a first: \(s.firsts.last?.rawValue ?? "")"
        }
        firsts = s.firsts.count

        // The face: a smile brightens it, surprise startles it playfully, blinks are echoed.
        smileGlow += (min(a.smile * 1.4, 1) - smileGlow) * min(dt * 3, 1)
        if a.surprise > 0.55 && lastSurprise <= 0.55 && !asleep {
            surprise = 1
            startle = max(startle, 0.3)
            lastReaction = "surprised with you"
        }
        lastSurprise = a.surprise
        if a.blink > 0.6 && time - lastBlink > 0.4 && body.eyeContact > 0.3 {
            lastBlink = time
            blinkDim = 1
        }

        let decay = { (x: inout Double, rate: Double) in x = max(x - dt * rate, 0) }
        decay(&startle, 0.7)
        decay(&alert, 0.12)
        decay(&surprise, 0.8)
        greetAge += dt
        firstAge += dt
        blinkDim = max(blinkDim - dt * 5, 0)

        dream = thought?.dream
        dreamBody.step(dt: dt, cue: dream) { self.random(0, 1) }
        feelings = Self.feelings(state: s, genome: genome, ambient: a, body: body, startle: startle,
                                 alert: alert, smile: smileGlow, surprise: surprise, previous: feelings, dt: dt)
        pose = makePose(state: s, ambient: a, body: body, date: date, dt: dt)
        light = makeLight(state: s, ambient: a, body: body, date: date, dt: dt, thought: thought)
    }

    // MARK: Feelings

    private static func smooth(_ e0: Double, _ e1: Double, _ x: Double) -> Double {
        let t = min(max((x - e0) / (e1 - e0), 0), 1)
        return t * t * (3 - 2 * t)
    }

    /// Targets from state and the moment, eased at each feeling's own pace: fear arrives fast and
    /// leaves slowly; sleep comes slowly.
    static func feelings(state s: CreatureState, genome: Genome, ambient a: Ambient, body: BodyContext,
                         startle: Double, alert: Double, smile: Double, surprise: Double,
                         previous: Feelings, dt: Double) -> Feelings {
        let p = s.pressures
        let act = s.activity
        let asleep = act == .sleep
        let held = Double(body.hold), stroked = Double(body.stroke)
        let soothing = max(a.rocking, a.charging ? 0.5 : 0, held * 0.6)
        let restless = smooth(0.4, 2.0, -a.pressureTrend)

        var target = Feelings()
        target.sleepy = asleep ? 1 : smooth(0.5, 0.9, p.fatigue) * (1 - 0.6 * p.arousal)
        target.sleepy = max(target.sleepy, a.faceDown ? 0.7 : 0)
        target.afraid = max(smooth(0.35, 0.8, p.unease) + (act == .hide ? 0.35 : 0), startle)
        target.afraid = min(target.afraid * (1 - 0.5 * soothing), 1)
        target.excited = smooth(0.55, 0.9, p.arousal) * (1 - target.sleepy) + alert * 0.6 + restless * 0.2
        target.joyful = smooth(0.58, 0.85, p.valence) * (0.4 + 0.6 * p.arousal) + (act == .play ? 0.5 : 0)
            + smile * 0.7 + surprise * 0.4 + stroked * 0.3
        target.curious = smooth(0.45, 0.85, p.curiosity) + (act == .explore ? 0.35 : 0) + alert * 0.4
            + a.voice * 0.25 + (a.headphones ? 0.15 : 0)
        let wary = smooth(0.45, 0.15, s.bond.trust) * 0.5 + min(s.bond.roughness, 1) * 0.5
        target.shy = wary + (act == .hide ? 0.5 : 0) + smooth(0.42, 0.15, p.valence) * 0.5
        target.content = smooth(0.5, 0.75, p.valence) * (1 - p.arousal * 0.6) * (1 - p.unease)
            + p.warmth * 0.35 + soothing * 0.6
        let lowPowerCalm = a.lowPower ? 0.3 : 0
        target.calm = 0.25 + lowPowerCalm + (1 - p.arousal) * 0.3
        if asleep {
            target.excited = 0; target.joyful = 0; target.curious = 0
            target.afraid *= 0.3
        }
        // Clamp, then ease.
        func ease(_ old: Double, _ new: Double, up: Double, down: Double) -> Double {
            let n = min(max(new, 0), 1)
            let k = n > old ? up : down
            return old + (n - old) * min(dt * k, 1)
        }
        var f = previous
        f.calm = ease(f.calm, target.calm, up: 0.4, down: 0.4)
        f.excited = ease(f.excited, target.excited, up: 1.2, down: 0.4)
        f.afraid = ease(f.afraid, target.afraid, up: 8, down: 0.35)
        f.sleepy = ease(f.sleepy, target.sleepy, up: 0.25, down: 0.6)
        f.joyful = ease(f.joyful, target.joyful, up: 1.5, down: 0.35)
        f.curious = ease(f.curious, target.curious, up: 0.8, down: 0.3)
        f.shy = ease(f.shy, target.shy, up: 0.6, down: 0.2)
        f.content = ease(f.content, target.content, up: 0.3, down: 0.3)
        return f
    }

    // MARK: Pose

    private func makePose(state s: CreatureState, ambient a: Ambient, body: BodyContext, date: Date, dt: Double) -> Pose {
        let f = feelings
        var q = Pose()
        //                 calm  excit afraid sleepy joy  curious shy  content
        q.rate = f.blend([0.85, 1.7, 2.3, 0.45, 1.25, 1.1, 0.8, 0.72])
        q.amplitude = f.blend([1.0, 1.1, 1.25, 0.75, 1.05, 1.0, 0.8, 0.95])
        // The phone around it: heat and low power slow and calm it; rocking soothes; face down it
        // curls up and nearly rests.
        q.rate *= (1 - 0.35 * a.thermal) * (a.lowPower ? 0.85 : 1) * (1 - 0.3 * a.rocking)
        q.rate *= a.faceDown ? 0.45 : 1
        q.doublePulse = min(f.joyful * 1.2, 1) * (1 - f.afraid)
        q.pause = f.sleepy
        q.flee = Float(max(f.afraid - 0.35, 0) / 0.65)

        let walking = (a.steps?.confidence ?? 0) > 0.3
        let musicLift = max(f.joyful, f.content, f.excited)
        q.beatLock = (a.beat.map { Self.smooth(0.3, 0.6, $0.confidence) } ?? 0) * Self.smooth(0.2, 0.5, musicLift)
            * (1 - f.afraid) * (1 - f.sleepy) * (walking ? 0.5 : 1)

        let rise = 0.7 * f.curious + 0.5 * alert + (a.charging ? 0.4 : 0) - 0.9 * f.shy - 0.4 * f.sleepy + 0.08 * a.climb
        q.rise = Float(min(max(rise, -1.4), 1.2))
        let near = 0.5 * Double(body.eyeContact) + (a.headphones ? 0.5 : 0) + 0.3 * a.voice
        q.depth = Float(near - 0.9 * f.shy - 0.4 * f.afraid)
        q.stretch = Float(0.08 * f.curious + 0.05 * f.joyful - 0.12 * f.shy - 0.08 * f.sleepy - 0.1 * (a.faceDown ? 1 : 0))
        q.attend = Float(min(0.9 * a.voice + Double(body.eyeContact) + (a.headphones ? 0.3 : 0) + 0.4 * f.curious, 1.5))
            * Float(1 - f.afraid)
        q.curl = Float(min(f.afraid * 1.1 + f.shy * 0.4 + (a.faceDown ? 0.9 : 0) + startle * 0.6, 1))
        q.trail = Float(min(f.calm * 0.5 + f.content * 0.8 + f.sleepy * 0.4, 1)) * (1 - q.curl)
        q.spiral = Float(min(f.joyful * 0.9 + f.excited * 0.3, 1)) * (1 - q.curl)
        q.speed = Float(1 - 0.4 * a.thermal)
        q.restless = Float(Self.smooth(0.4, 2.0, -a.pressureTrend))

        // Walking: it sways across the water once every two steps.
        if let steps = a.steps, steps.confidence > 0.3 {
            let ph = steps.phase(at: date) * 0.5
            q.sway = Float(sin(2 * .pi * ph)) * 0.18 * Float(min(steps.confidence, 1))
        }
        // The compass: a very slow lean toward north as the phone turns.
        if let h = a.heading {
            let old = smoothedHeading ?? h
            var d = h - old
            d -= 360 * (d / 360).rounded()
            smoothedHeading = old + d * min(dt / 6, 1)
            let r = (smoothedHeading ?? h) * .pi / 180
            let want = SIMD2<Float>(Float(-sin(r)), Float(-cos(r))) * 0.18
            drift += (want - drift) * Float(min(dt / 4, 1))
        }
        q.drift = drift
        if let dream { dreamBody.apply(to: &q, cue: dream) }
        return q
    }

    // MARK: Light

    private func makeLight(state s: CreatureState, ambient a: Ambient, body: BodyContext, date: Date, dt: Double,
                           thought: ThoughtCue?) -> ExpressionLight {
        let f = feelings
        let p = s.pressures
        let asleep = s.activity == .sleep
        var L = ExpressionLight()

        // Greeting: rings running from the apex to the margin.
        let greet = greetAge < 4 ? greetLevel * max(1 - greetAge / 4, 0) : 0
        // Joy sparkle; curiosity's scanning sweep, faster when more curious.
        let joy = min(f.joyful * 0.9 + smileGlow * 0.5 + surprise * 0.6, 1)
        sweep += dt * (0.6 + 1.6 * f.curious + 0.8 * alert)
        let curiosity = min(f.curious * 0.9 + alert * 0.6, 1)
        L.a = SIMD4<Float>(Float(greet), Float(greetAge), Float(joy), Float(curiosity))

        // Fear: an irregular, low strobe, never faster than about 2.5 flashes a second and never
        // full brightness (photosensitivity: no rapid high-contrast flashing).
        strobeClock += dt * (1.6 + 0.9 * f.afraid) * (0.7 + 0.6 * random(0, 1))
        let strobePhase = strobeClock - strobeClock.rounded(.down)
        let strobe = (strobePhase < 0.35 ? 1.0 : 0.0) * min(f.afraid * 0.85, 0.85)
        // Contentment: one slow, wide band breathing down the bell.
        wavePhase += dt * (0.12 + 0.05 * f.content)
        L.b = SIMD4<Float>(Float(sweep.truncatingRemainder(dividingBy: 2 * .pi)), Float(strobe), Float(f.content),
                           Float(wavePhase.truncatingRemainder(dividingBy: 1)))

        // Its song, when content and awake; the voice sings the same notes.
        var songLevel = 0.0, songAngle = 0.0, noteBright = 0.0
        if let song {
            if songStart == nil && !asleep && time > nextSong && f.content + f.joyful > 0.45 && f.afraid < 0.2 {
                songStart = time
                songNote = -1
                lastReaction = "sang its song"
            }
            if let start = songStart {
                if let (i, through) = song.note(at: time - start) {
                    if i != songNote {
                        songNote = i
                        let n = song.notes[i]
                        cue(.sing(semitone: n.semitone, seconds: n.beats / song.tempo))
                    }
                    songLevel = min((time - start) * 3, 1)
                    let n = song.notes[i]
                    songAngle = Double(n.semitone) / 12 * 2 * .pi + Double(i) * 0.4
                    noteBright = sin(.pi * min(through * 1.15, 1))
                } else {
                    songStart = nil
                    nextSong = time + random(50, 160)
                }
            }
        }
        // Asleep: slow embers on the canals.
        let dreaming = dream?.level ?? 0
        let ember = (asleep ? 0.8 : f.sleepy * 0.6) * (1 - 0.6 * dreaming)
        L.c = SIMD4<Float>(Float(ember), Float(songLevel), Float(songAngle), Float(song?.hue ?? 0.5))

        // Firsts: one flash of everything.
        let first = firstAge < 3 ? 1 - firstAge / 3 : 0
        // The beat: a shimmer on each beat, when it is happy to dance.
        if let beat = a.beat, pose.beatLock > 0.05 {
            let beats = Int((date.timeIntervalSince(beat.anchor) * beat.bpm / 60).rounded(.down))
            if beats != lastBeatIndex { beatEnvelope = 1 }
            lastBeatIndex = beats
        }
        beatEnvelope = max(beatEnvelope - dt * 5, 0)
        L.d = SIMD4<Float>(Float(first), Float(firstAge), Float(beatEnvelope * pose.beatLock), Float(blinkDim))

        // A thought: a constellation from the memories it is about, warm or cool by its tone.
        if let thought, !thought.memoryRefs.isEmpty {
            let age = Double(s.tick - thought.tick)
            let level = age < 0 ? 0 : max(1 - age / 900, 0)
            var h = Fnv1a()
            for id in thought.memoryRefs.sorted() { h.add(id) }
            let bits = Float(h.value & 0xFF_FFFF)
            L.e = SIMD4<Float>(Float(level * (asleep ? 0.6 : 1) * (1 - dreaming)), bits, Float(thought.tone),
                               Float(time * 0.05))
        }

        // Colour: valence warms or cools; unease drains colour and makes it flicker; warmth and
        // being held glow from within; face down it dims.
        let warm = (p.valence - 0.5) * 0.9 + (p.warmth - 0.4) * 0.3 + (a.charging ? 0.25 : 0) - 0.5 * f.afraid
        let desat = min(max(p.unease - 0.3, 0) * 1.1 + f.shy * 0.25 + (a.faceDown ? 0.35 : 0), 0.8)
        if random(0, 1) < dt * (2 + 6 * f.afraid) {
            flickerTarget = 1 - random(0, 1) * (0.45 * f.afraid + 0.15 * Self.smooth(0.4, 2, -a.pressureTrend))
        }
        flicker += (flickerTarget - flicker) * min(dt * 9, 1)
        let gain = flicker * (1 + 0.35 * smileGlow + 0.15 * f.joyful) * (a.faceDown ? 0.4 : 1)
            * (1 - 0.15 * a.thermal)
        let chargeGlow = a.charging ? 0.35 + 0.15 * sin(time * 0.6) : 0
        // Above its ordinary warmth only, so a neutral mood keeps the body's own look.
        let glowRaw = max(p.warmth - 0.45, 0) + Double(body.hold) * 0.6 + chargeGlow + max(f.content - 0.4, 0) * 0.4
            + Double(body.eyeContact) * 0.25 + a.voice * 0.2
        let glow = min(glowRaw, 1.2)
        L.f = SIMD4<Float>(Float(min(max(warm, -1), 1)), Float(desat), Float(gain), Float(glow))
        L.g = SIMD4<Float>(Float(body.eyeContact) * Float(1 - f.afraid), Float(noteBright), 0, 0)
        // A dream: its constellations, over everything else (DreamLight.swift).
        dream?.encode(into: &L, gain: 1)
        return L
    }
}

// MARK: Settings and the inspector's readout

/// The owner's switches for the body's outputs, and a slow readout of its expression. Observable,
/// updated a few times a second at most, so SwiftUI never redraws at the frame rate.
@MainActor
@Observable
final class Expressive {
    var hapticsOn: Bool { didSet { defaults.set(hapticsOn, forKey: "expression.haptics") } }
    var voiceOn: Bool { didSet { defaults.set(voiceOn, forKey: "expression.voice") } }

    private(set) var feelings = ""
    private(set) var beat = ""
    private(set) var face = ""
    private(set) var phone = ""
    private(set) var reaction = ""

    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private var lastUpdate = Date.distantPast

    init() {
        hapticsOn = defaults.object(forKey: "expression.haptics") as? Bool ?? true
        voiceOn = defaults.object(forKey: "expression.voice") as? Bool ?? true
    }

    /// Called every frame; publishes at about four times a second.
    func observe(_ engine: ExpressionEngine, ambient a: Ambient, now: Date) {
        guard now.timeIntervalSince(lastUpdate) > 0.25 else { return }
        lastUpdate = now
        set(\.feelings, engine.feelings.summary)
        set(\.beat, a.beat.map { String(format: "%.0f bpm, %.0f%% sure, lock %.2f", $0.bpm, $0.confidence * 100, engine.pose.beatLock) }
            ?? (a.music > 0.3 ? "music, no clear beat" : "none"))
        let faceText: String
        if let g = a.gaze {
            faceText = String(format: "gaze %+.2f %+.2f · smile %.2f · surprise %.2f", g.x, g.y, a.smile, a.surprise)
        } else {
            faceText = a.face ? "a face (no gaze on this phone)" : "nobody"
        }
        set(\.face, faceText)
        var bits: [String] = []
        if a.faceDown { bits.append("face down") }
        if a.rocking > 0.1 { bits.append(String(format: "rocked %.1f", a.rocking)) }
        if let s = a.steps, s.confidence > 0.3 { bits.append(String(format: "walking %.0f spm", s.bpm)) }
        if a.charging { bits.append("charging") }
        if a.lowPower { bits.append("low power") }
        if a.headphones { bits.append("headphones") }
        if a.thermal > 0.3 { bits.append("warm phone") }
        if abs(a.pressureTrend) > 0.2 { bits.append(String(format: "pressure %+.1f hPa/h", a.pressureTrend)) }
        if let h = a.heading { bits.append(String(format: "heading %.0f°", h)) }
        set(\.phone, bits.isEmpty ? "–" : bits.joined(separator: " · "))
        set(\.reaction, engine.lastReaction)
    }

    private func set(_ key: ReferenceWritableKeyPath<Expressive, String>, _ value: String) {
        if self[keyPath: key] != value { self[keyPath: key] = value }
    }
}
