import CoreGraphics
import Foundation
import PhrenCore

/// How a genome is built, as the app reads it. The genome itself is untouched: this only decides
/// what its stored numbers look like as a comb jelly.
///
/// Most genome fields are jittered around a fixed mean at hatching (see `GenomeDerivation`), so
/// read raw they would give near-identical animals. Each field is first spread over its own
/// distribution (`spread`), so the whole range of shapes is actually used.
struct Form: Equatable, Sendable {
    /// Axial length over width: 1 is a sea gooseberry, near 2 a slender, Beroe-like spindle.
    var elongation: Double
    /// Narrowing toward the apical (aboral) end.
    var taper: Double
    /// How far the oral end widens into lobes, and how deep the cleft between them is.
    var flare: Double
    var cleft: Double
    /// Comb rows: 6 to 8, plates per row, plate width, and where the rows start and end along the
    /// axis (-1 apical pole, +1 mouth).
    var rows: Int
    var plates: Double
    var plateWidth: Double
    var rowStart: Double
    var rowEnd: Double
    /// Body radius as a fraction of the scene's smaller side.
    var radiusScale: Double
    /// Gelatinous jiggle, and how milky the jelly is.
    var jiggle: Double
    var milk: Double
    var organGlow: Double
    /// Organ layout in body units: pharynx length and width, stomach size and height, the
    /// tentacle bulbs' distance from the axis and height.
    var pharynxLength: Double
    var pharynxWidth: Double
    var stomachSize: Double
    var stomachAt: Double
    var bulbOut: Double
    var bulbAt: Double
    /// Tentacles: segment length in body radii, tentilla length in body radii, a tentillum every
    /// `fringeEvery` segments.
    var tentacleLength: Double
    var fringeLength: Double
    var fringeEvery: Int

    /// Maps a jittered genome field to [0, 1] over its own spread. `soft()` jitter has a standard
    /// deviation of a third of its amount, so this spreads roughly two deviations over the range.
    static func spread(_ x: Double, mean: Double, amount: Double) -> Double {
        min(max(0.5 + 0.75 * (x - mean) / amount, 0), 1)
    }

    static func smooth(_ e0: Double, _ e1: Double, _ x: Double) -> Double {
        let t = min(max((x - e0) / (e1 - e0), 0), 1)
        return t * t * (3 - 2 * t)
    }

    init(_ g: Genome.Body) {
        let round = Self.spread(g.roundness, mean: 0.85, amount: 0.1)
        let size = Self.spread(g.size, mean: 0.35, amount: 0.08)
        let wob = Self.spread(g.wobble, mean: 0.39, amount: 0.15)
        let clear = Self.spread(g.translucency, mean: 0.55, amount: 0.2)
        let glow = min(max((g.glow - 0.3) / 0.6, 0), 1)
        let spacing = Self.spread(g.eyeSpacing, mean: 0.5, amount: 0.2)
        let eye = Self.spread(g.eyeSize, mean: 0.7, amount: 0.15)
        let ph = g.ripplePhases + Array(repeating: 0.5, count: max(0, 4 - g.ripplePhases.count))

        elongation = 1.0 + 0.95 * (1 - round)
        taper = 0.02 + 0.2 * ph[1]
        // Soft, wobbly genomes grow lobes; firm ones stay closed.
        flare = 0.34 * Self.smooth(0.4, 1, wob)
        cleft = 0.26 * Self.smooth(0.55, 1, wob)
        rows = spacing < 0.2 ? 6 : (spacing < 0.42 ? 7 : 8)
        plates = 12 + 26 * eye
        plateWidth = 0.11 - 0.05 * eye
        rowStart = -0.9 + 0.12 * ph[3]
        rowEnd = 0.45 + 0.4 * ph[3]
        radiusScale = 0.15 + 0.12 * size
        jiggle = 0.2 + 1.2 * wob
        milk = 1 - clear
        organGlow = glow
        let layout = ph[2]
        pharynxLength = 0.28 + 0.3 * layout
        pharynxWidth = 0.18 - 0.07 * layout
        stomachSize = 0.26 - 0.1 * layout
        stomachAt = -0.18 - 0.14 * layout
        bulbOut = 0.3 + 0.24 * (1 - layout)
        bulbAt = -0.05 - 0.2 * ph[0]
        // Lobate forms carry short tentacles; closed ones trail long ones.
        tentacleLength = (0.12 + 0.17 * (1 - ph[3])) * (1 - 0.55 * Self.smooth(0.4, 1, wob))
        fringeLength = 0.05 + 0.07 * clear
        fringeEvery = clear > 0.5 ? 1 : 2
    }
}

/// A small seeded generator, so the snapshot harness can render the same motion every run.
struct SplitMix: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE5_E9B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// A spark of comb light thrown into the water by a touch. It flies out, hangs, then drains back
/// into the body. Scene points.
struct Spark: Sendable {
    var x: Double, y: Double
    var vx: Double, vy: Double
    var age: Double
    /// Seconds before it appears, so a burst unrolls instead of popping.
    var delay: Double
    /// When it turns home, and where on the body it goes back to (angle around the body).
    var turn: Double
    var home: Double
    var hue: Double
    var size: Double
    /// 0: spectral, 1: warm, 2: blue-green.
    var tone: Int
    var alpha = 0.0
}

/// The body's moment-to-moment motion: a view of the creature, never part of its identity.
/// It reads the life core's state and moves toward goals with simple physics, so movement shows
/// intention (approach, hesitation, retreat) without any canned animation.
/// It may use its own randomness; it never writes back into creature state.
///
/// Layout, for the physics work that follows: `intentForce` is what it wants, `dragForce` is the
/// water, `integrate` moves it, `Tentacle.step` runs the chains, and touch light is in `Touch light`.
@MainActor
final class BodyModel {
    /// Position in the scene, each coordinate in [0, 1].
    private(set) var position = CGPoint(x: 0.5, y: 0.62)
    private var velocity = CGVector.zero
    private var target = CGPoint(x: 0.5, y: 0.62)
    /// Where it is looking, as an offset in [-1, 1].
    private(set) var look = CGVector.zero
    private var lookTarget = CGVector.zero

    private(set) var breathPhase = 0.0
    private(set) var time = 0.0
    private(set) var blink = 1.0
    private var nextBlink = 2.0
    private var hesitateUntil = 0.0
    private var dwellUntil = 0.0
    private var lastActivity: Activity?
    private var lastDate: Date?
    private var rng: SplitMix

    /// Where the person's finger is, if touching, in scene coordinates.
    var finger: CGPoint?
    /// Short-lived reactions to touch: a squash or flinch, decaying to zero.
    private(set) var squash = 0.0
    private(set) var flinch = 0.0

    /// How far along its growth the body is drawn: 1 is the full comb-jelly larva; lower values
    /// fade the combs and tentacles toward a rounder, simpler body. Set by the view.
    var maturity = 1.0

    // Comb jelly: build, orientation, the comb rows' beat, the trailing tentacles.
    private(set) var form: Form?
    private var formSeed: UInt64?
    /// Screen-plane angle the oral pole points along (y down; pi/2 is straight down).
    private(set) var heading = Double.pi / 2
    /// How far the oral pole turns toward the person, in [-1, 1] (negative: turns its back).
    private(set) var tilt = 0.0
    /// Integrated phase of the metachronal wave along the comb rows. Integrated, so speed changes never jump.
    private(set) var combPhase = 0.0
    private(set) var combRate = 0.0
    /// Slow spin about its own axis.
    private(set) var spin = 0.0
    private var stallUntil = 0.0
    private var stallLevel = 0.0
    /// Scene size in points, set by the view; the body radius follows from it and the form.
    var sceneSize = CGSize(width: 393, height: 852)
    private(set) var radius = 90.0
    private(set) var tentacles: [Tentacle] = []
    /// How far the tentacles are paid out, in [0, 1].
    private(set) var reach = 1.0
    private(set) var velocityPoints = CGVector.zero

    // Touch light: a burst running along the rows from the touch point, rows knocked out of step
    // that find each other again, a coherent band under a stroking finger, and a slow pulse under a
    // still one.
    /// Burst origin in the body frame (points along the axis, points across), age and strength.
    private(set) var burstAlong = 0.0
    private(set) var burstAcross = 0.0
    private(set) var burstAge = 10.0
    private(set) var burstStrength = 0.0
    /// 0: spectral; 1: warm (after a hold).
    private(set) var burstWarm = 0.0
    /// How far the rows are out of step with each other; decays back to zero (re-sync).
    private(set) var scatter = 0.0
    private(set) var strokeAt = 0.0
    private(set) var strokeLevel = 0.0
    private(set) var strokePhase = 0.0
    private(set) var hold = 0.0
    private(set) var holdPulse = 0.0
    private var heartbeat = 0.0
    private var lastFinger: CGPoint?
    private var stillSince = 0.0
    private var stillAnchor = CGPoint.zero
    private var fingerOnBody = false
    private(set) var sparks: [Spark] = []
    private static let maxSparks = 180

    init(seed: UInt64? = nil) {
        var system = SystemRandomNumberGenerator()
        rng = SplitMix(state: seed ?? system.next())
    }

    private func random(_ lo: Double, _ hi: Double) -> Double {
        Double.random(in: lo...hi, using: &rng)
    }

    // MARK: Geometry

    /// Semi-axes in points: `a` along the axis, `c` across. Maturity rounds it.
    var axes: (a: Double, c: Double) {
        let e = 1 + ((form?.elongation ?? 1.1) - 1) * maturity
        let c = radius * 0.86 / pow(e, 0.4)
        return (c * e, c)
    }

    private var center: CGPoint {
        CGPoint(x: position.x * sceneSize.width, y: position.y * sceneSize.height)
    }

    /// A scene point in the body frame: points along the oral axis, points across it.
    private func bodyFrame(_ pt: CGPoint) -> (along: Double, across: Double) {
        let dx = pt.x - center.x, dy = pt.y - center.y
        let ch = cos(heading), sh = sin(heading)
        return (dx * ch + dy * sh, -dx * sh + dy * ch)
    }

    /// Normalized distance from the centre against the silhouette (1 on the outline).
    private func silhouette(_ along: Double, _ across: Double) -> Double {
        let (a, c) = axes
        let ct = cos(tilt * 1.2), st = sin(tilt * 1.2)
        let along2 = ((a * ct) * (a * ct) + (c * st) * (c * st)).squareRoot()
        let wn = min(max(along / max(along2, 1), -1), 1) * ct
        let f = form.map { 1 + $0.taper * wn + $0.flare * maturity * Form.smooth(0.2, 1, wn) } ?? 1
        let x = along / along2, y = across / (c * f)
        return (x * x + y * y).squareRoot()
    }

    // MARK: Touch

    func react(to kind: Touch.Kind) {
        let at = finger.map { CGPoint(x: $0.x * sceneSize.width, y: $0.y * sceneSize.height) } ?? center
        switch kind {
        case .poke:
            squash = 0.18
            burst(at: at, strength: 1, warm: 0, scatter: 1)
            throwSparks(from: at, count: 70, speed: 200, tone: 0)
        case .stroke:
            squash = max(squash, 0.06)
            burst(at: at, strength: 0.55, warm: 0, scatter: 0.2)
            throwSparks(from: at, count: 22, speed: 120, tone: 0)
        case .hold:
            // Letting go after a hold: a slow warm exhale.
            squash = max(squash, 0.1)
            burst(at: at, strength: 0.9, warm: 1, scatter: 0.35)
            throwSparks(from: at, count: 36, speed: 90, tone: 1)
        case .shake:
            flinch = 1
            scatter = 1.6
            burst(at: at, strength: 0.4, warm: 0, scatter: 1.6)
            throwSparks(from: at, count: 40, speed: 280, tone: 2)
        }
    }

    private func burst(at pt: CGPoint, strength: Double, warm: Double, scatter s: Double) {
        let f = bodyFrame(pt)
        burstAlong = f.along
        burstAcross = f.across
        burstAge = 0
        burstStrength = strength
        burstWarm = warm
        scatter = max(scatter, s)
    }

    private func throwSparks(from pt: CGPoint, count: Int, speed: Double, tone: Int) {
        let c = center
        let out = atan2(pt.y - c.y, pt.x - c.x)
        let rim = max(axes.a, axes.c)
        for i in 0..<count {
            if sparks.count >= Self.maxSparks { sparks.removeFirst() }
            // Out along the body from the touch, fanning round it like light running down the rows.
            let ang = out + random(-1.3, 1.3) + (i % 2 == 0 ? 0 : .pi * random(0, 0.25))
            let r = random(0.35, 1.0) * rim
            let sp = speed * random(0.4, 1.2)
            sparks.append(Spark(
                x: c.x + cos(ang) * r * 0.8, y: c.y + sin(ang) * r * 0.8,
                vx: cos(ang) * sp, vy: sin(ang) * sp,
                age: 0, delay: random(0, 0.22) * (1 + r / rim),
                turn: random(0.9, 1.8) + (tone == 1 ? 0.6 : 0),
                home: random(0, 2 * .pi), hue: random(0, 1), size: random(0.7, 1.8), tone: tone))
        }
    }

    /// Reads the finger as the body feels it: is it on the body, moving (stroke light) or still
    /// (hold light). Classification into events stays with the touch reader.
    private func feel(dt: Double) {
        guard let f = finger else {
            fingerOnBody = false
            lastFinger = nil
            strokeLevel = max(strokeLevel - dt * 1.4, 0)
            hold = max(hold - dt * 0.9, 0)
            return
        }
        let pt = CGPoint(x: f.x * sceneSize.width, y: f.y * sceneSize.height)
        let bf = bodyFrame(pt)
        let onBody = silhouette(bf.along, bf.across) < 1.25
        if lastFinger == nil {
            stillSince = time
            stillAnchor = pt
            if onBody {
                // Contact: a small flash under the fingertip straight away.
                burst(at: pt, strength: 0.35, warm: 0, scatter: 0)
            }
        }
        let moved = lastFinger.map { hypot(pt.x - $0.x, pt.y - $0.y) } ?? 0
        lastFinger = pt
        fingerOnBody = onBody
        let speed = moved / max(dt, 1e-3)

        if onBody && speed > 40 {
            strokeLevel = min(strokeLevel + dt * 5, 1)
            strokeAt = bf.along / max(axes.a * cos(tilt * 1.2), axes.a * 0.3)
            strokePhase += moved / radius * 0.6
            if random(0, 1) < dt * 22 { throwSparks(from: pt, count: 1, speed: 70, tone: 0) }
        } else {
            strokeLevel = max(strokeLevel - dt * 1.4, 0)
        }
        if hypot(pt.x - stillAnchor.x, pt.y - stillAnchor.y) > 14 {
            stillAnchor = pt
            stillSince = time
        }
        if onBody && time - stillSince > 0.45 {
            hold = min(hold + dt * 0.7, 1)
        } else {
            hold = max(hold - dt * 0.9, 0)
        }
    }

    private func stepTouchLight(dt: Double) {
        burstAge += dt
        scatter = max(scatter - dt * 0.55 * (1 + scatter), 0)
        // A slow heartbeat under a still finger, a little under one beat a second.
        heartbeat += dt * 0.8
        let beat = heartbeat - heartbeat.rounded(.down)
        holdPulse = beat < 0.12 ? beat / 0.12 : exp(-(beat - 0.12) * 5)

        let c = center
        let (a, cc) = axes
        var i = 0
        while i < sparks.count {
            var s = sparks[i]
            if s.delay > 0 {
                s.delay -= dt
                sparks[i] = s
                i += 1
                continue
            }
            s.age += dt
            if s.age < s.turn {
                // Out into the water, slowing, with a little drift.
                let drag = exp(-dt * 2.6)
                s.vx = s.vx * drag + random(-1, 1) * 30 * dt
                s.vy = s.vy * drag + random(-1, 1) * 30 * dt - 6 * dt
                s.alpha = min(s.alpha + dt * 8, 1)
            } else {
                // Drain back to its place on a comb row.
                let hx = c.x + cos(s.home) * cc * 0.75 * cos(heading) - sin(s.home) * a * 0.3 * sin(heading)
                let hy = c.y + cos(s.home) * cc * 0.75 * sin(heading) + sin(s.home) * a * 0.3 * cos(heading)
                let dx = hx - s.x, dy = hy - s.y
                let pull = min(s.age - s.turn, 1.5) * 9
                s.vx += (dx * pull - s.vx * 3.2) * dt
                s.vy += (dy * pull - s.vy * 3.2) * dt
                let d = (dx * dx + dy * dy).squareRoot()
                if d < cc * 0.9 { s.alpha -= dt * 2.4 }
                if s.age > s.turn + 3.5 { s.alpha -= dt * 2 }
            }
            s.x += s.vx * dt
            s.y += s.vy * dt
            if s.alpha <= 0 && s.age > 0.2 {
                sparks.remove(at: i)
            } else {
                sparks[i] = s
                i += 1
            }
        }
    }

    // MARK: Update

    func update(to date: Date, state: CreatureState, genome: Genome) {
        let dt = min(lastDate.map { date.timeIntervalSince($0) } ?? 0, 1.0 / 20)
        lastDate = date
        time += dt
        if formSeed != genome.seed {
            formSeed = genome.seed
            form = Form(genome.body)
        }
        radius = min(sceneSize.width, sceneSize.height) * (form?.radiusScale ?? 0.2)
        let p = state.pressures
        let activity = state.activity

        // A new activity: look first, then go. Hesitation reads as a mind deciding.
        if activity != lastActivity {
            lastActivity = activity
            pickTarget(for: activity, state: state)
            hesitateUntil = time + random(0.3, 1.2) * (0.6 + p.unease)
        }
        if time > dwellUntil && wanders(activity) {
            pickTarget(for: activity, state: state)
        }
        if let finger, activity == .watch || activity == .play || activity == .approach {
            target = activity == .watch ? target : finger
            lookTarget = CGVector(dx: (finger.x - position.x) * 3, dy: (finger.y - position.y) * 3)
        }

        feel(dt: dt)
        let force = intentForce(state: state)
        integrate(force: force + dragForce(state: state), state: state, dt: dt)

        // Eyes lead the body, with small saccades.
        if finger == nil {
            if random(0, 1) < dt * (0.8 + 2 * p.curiosity) {
                lookTarget = CGVector(
                    dx: (target.x - position.x) * 4 + random(-0.5, 0.5) * p.curiosity,
                    dy: (target.y - position.y) * 4 + random(-0.3, 0.3) * p.curiosity)
            }
        }
        lookTarget.dx = min(max(lookTarget.dx, -1), 1)
        lookTarget.dy = min(max(lookTarget.dy, -1), 1)
        let follow = min(dt * 14, 1)
        look.dx += (lookTarget.dx - look.dx) * follow
        look.dy += (lookTarget.dy - look.dy) * follow

        // Breathing follows arousal; asleep, it slows right down; held, it calms.
        let breathsPerSecond = activity == .sleep ? 0.13 : (0.2 + 0.45 * p.arousal) * (1 - 0.4 * hold)
        breathPhase += dt * breathsPerSecond * 2 * .pi

        // Blinks: irregular, more often when tired.
        if time > nextBlink {
            blink = 0
            nextBlink = time + random(1.5, 6) * (1.2 - p.fatigue * 0.6)
        }
        blink = min(blink + dt * 7, 1)

        squash = max(squash - dt * 0.9, 0)
        flinch = max(flinch - dt * 0.8, 0)
        guard dt > 0 else { return }
        orient(dt: dt, state: state)
        beat(dt: dt, state: state)
        stepTentacles(dt: dt, state: state)
        stepTouchLight(dt: dt)
    }

    // MARK: Forces, in scene units per second squared

    /// Where it wants to go: a spring toward its target, curving sideways so paths arc.
    private func intentForce(state: CreatureState) -> CGVector {
        let p = state.pressures
        guard time > hesitateUntil && state.activity != .sleep else { return .zero }
        let stiffness = (2.0 + 6.0 * p.arousal) * (1 - 0.7 * hold)
        let dx = target.x - position.x
        let dy = target.y - position.y
        let curve = sin(time * 0.7) * 0.35
        return CGVector(dx: dx * stiffness - dy * curve, dy: dy * stiffness + dx * curve)
    }

    /// The water: damping proportional to velocity, heavier while it rests or is held.
    private func dragForce(state: CreatureState) -> CGVector {
        let p = state.pressures
        let resting = time <= hesitateUntil || state.activity == .sleep
        let k = resting ? 3.0 : 2.2 * (2.0 + 6.0 * p.arousal).squareRoot()
        let kk = k * (1 + 2 * hold)
        return CGVector(dx: -velocity.dx * kk, dy: -velocity.dy * kk)
    }

    private func integrate(force: CGVector, state: CreatureState, dt: Double) {
        let p = state.pressures
        velocity.dx += force.dx * dt
        velocity.dy += force.dy * dt
        let speed = 0.15 + 0.5 * p.arousal + (state.activity == .play ? 0.4 : 0)
        let v = (velocity.dx * velocity.dx + velocity.dy * velocity.dy).squareRoot()
        if v > speed {
            velocity.dx *= speed / v
            velocity.dy *= speed / v
        }
        if flinch > 0 {
            velocity.dx += random(-1, 1) * flinch * 0.8 * dt * 60
            velocity.dy += random(-1, 1) * flinch * 0.8 * dt * 60
        }
        position.x = min(max(position.x + velocity.dx * dt, 0.08), 0.92)
        position.y = min(max(position.y + velocity.dy * dt, 0.18), 0.9)
        velocityPoints = CGVector(dx: velocity.dx * sceneSize.width, dy: velocity.dy * sceneSize.height)
    }

    // MARK: Orientation and beat

    private func orient(dt: Double, state: CreatureState) {
        let p = state.pressures
        let sleeping = state.activity == .sleep
        let W = sceneSize.width, H = sceneSize.height
        let vmag = (velocityPoints.dx * velocityPoints.dx + velocityPoints.dy * velocityPoints.dy).squareRoot()
        // Mouth first when swimming, toward the finger when attending, a slow sway at rest.
        var want = Double.pi / 2 + 0.35 * sin(time * 0.23) + look.dx * 0.5
        if vmag > 14 { want = atan2(velocityPoints.dy, velocityPoints.dx) }
        if let finger, !fingerOnBody || hold < 0.2 {
            let dx = (finger.x - position.x) * W, dy = (finger.y - position.y) * H
            if dx * dx + dy * dy > 100 { want = atan2(dy, dx) }
        }
        if sleeping { want = Double.pi / 2 - 1.15 + 0.08 * sin(breathPhase) }
        var dh = want - heading
        while dh > .pi { dh -= 2 * .pi }
        while dh < -.pi { dh += 2 * .pi }
        // Turning rate limited, so a fast turn sweeps instead of snapping.
        let turn = dh * min(dt * (sleeping ? 0.4 : 1.2 + 2 * p.arousal) * (1 - 0.6 * hold), 1)
        heading += min(max(turn, -3 * dt), 3 * dt)

        // Attention: the oral pole turns toward the person. Unease turns it away.
        var wantTilt = 0.0
        if finger != nil || state.activity == .approach { wantTilt = 0.75 } else if state.activity == .watch { wantTilt = 0.45 }
        wantTilt -= p.unease * 0.9 + flinch * 0.6
        if sleeping { wantTilt = 0.1 }
        tilt += (max(min(wantTilt, 0.85), -0.75) - tilt) * min(dt * 1.6, 1)
    }

    private func beat(dt: Double, state: CreatureState) {
        let p = state.pressures
        let sleeping = state.activity == .sleep
        // Arousal sets the pace; unease makes it stall and restart.
        var rate = sleeping ? 0.04 : 0.35 + 2.4 * p.arousal - 0.25 * p.fatigue
        if !sleeping && time > stallUntil && random(0, 1) < dt * p.unease * 2.2 {
            stallUntil = time + random(0.35, 1.4)
        }
        let stalled = time < stallUntil || flinch > 0.35
        stallLevel += ((stalled ? 1 : 0) - stallLevel) * min(dt * (stalled ? 14 : 3), 1)
        rate *= 1 - stallLevel
        rate *= 0.25 + 0.75 * blink  // a blink is a brief ciliary arrest
        // Held: the free beat gives way to one stroke per heartbeat.
        rate = rate * (1 - hold) + hold * 2.4 * holdPulse
        // Stroked: the rows quicken a little under the finger.
        rate += strokeLevel * 0.6
        combRate = rate
        combPhase += dt * rate
        spin += dt * (sleeping ? 0.015 : 0.05 + 0.12 * p.arousal) * (1 - 0.7 * hold)
    }

    // MARK: Tentacles

    static let segments = 26

    private func stepTentacles(dt: Double, state: CreatureState) {
        let p = state.pressures
        let sleeping = state.activity == .sleep
        let wantReach = (sleeping ? 0.35 : max(0.12, 1 - p.unease * 0.8 - flinch)) * maturity
        reach += (wantReach - reach) * min(dt * (wantReach < reach ? 4 : 0.6), 1)
        let (a, c) = axes
        let center = self.center
        let ch = cos(heading), sh = sin(heading), ct = cos(tilt * 1.2)
        let along = CGVector(dx: ch, dy: sh), across = CGVector(dx: -sh, dy: ch)
        let segLen = radius * (form?.tentacleLength ?? 0.2) * max(reach, 0.05)
        let vmag = (velocityPoints.dx * velocityPoints.dx + velocityPoints.dy * velocityPoints.dy).squareRoot()
        let swim = min(vmag / 40, 1)
        let back = CGVector(dx: -ct * ch, dy: -ct * sh)

        for k in 0..<2 {
            let side = k == 0 ? -1.0 : 1.0
            // The sheath opens on the flank toward the apical end, just inside the outline, so the
            // tentacles trail behind it as it swims mouth first.
            let anchor = CGPoint(
                x: center.x + across.dx * side * c * 0.78 - along.dx * a * 0.5 * ct,
                y: center.y + across.dy * side * c * 0.78 - along.dy * a * 0.5 * ct)
            if tentacles.count <= k {
                tentacles.append(Tentacle(anchor: anchor, count: Self.segments, spacing: segLen))
            }
            // Rest direction: outward from the flank, sinking, streaming behind when it swims.
            var rx = across.dx * side * 0.8 + back.dx * (0.25 + swim)
            var ry = across.dy * side * 0.8 + 0.6 + back.dy * (0.25 + swim)
            let rl = max((rx * rx + ry * ry).squareRoot(), 0.001)
            rx /= rl; ry /= rl
            let waveSpeed = 0.9 + p.arousal * 1.4
            // Long tentacles ripple less, so they undulate instead of whipping into kinks.
            let waveAmp = 140 * min(1, 0.14 / max(form?.tentacleLength ?? 0.14, 0.05))
            tentacles[k].step(
                anchor: anchor, rest: CGVector(dx: rx, dy: ry), segLen: segLen, dt: dt,
                force: { pt, fi in
                    let wave = sin(self.time * waveSpeed - fi * 4 + side) * fi
                    // Sinking, trailing behind the apical end as it swims, and held off the body by
                    // the water it pushes, so a tentacle bends away instead of lying across it.
                    let trail = 120 + 800 * swim
                    let away = self.repulsion(pt)
                    return CGVector(dx: trail * back.dx + wave * waveAmp * (-ry) + away.dx,
                                    dy: 300 + trail * back.dy + wave * waveAmp * rx + away.dy)
                },
                outside: { pt in self.keepOutside(pt) })
        }
    }

    /// A soft push away from the body for points near its outline, in points per second squared.
    private func repulsion(_ pt: CGPoint) -> CGVector {
        let f = bodyFrame(pt)
        let d = silhouette(f.along, f.across)
        guard d < 2.0, d > 1e-4 else { return .zero }
        let c = center
        let dx = pt.x - c.x, dy = pt.y - c.y
        let l = max((dx * dx + dy * dy).squareRoot(), 1)
        let k = 3200 * (2.0 - d) * (2.0 - d)
        return CGVector(dx: dx / l * k, dy: dy / l * k)
    }

    /// Pushes a point out of the body's outline, so a tentacle never lies across the glass.
    private func keepOutside(_ pt: CGPoint) -> CGPoint {
        let f = bodyFrame(pt)
        let d = silhouette(f.along, f.across)
        let margin = 1.06
        guard d < margin, d > 1e-4 else { return pt }
        let s = margin / d
        let ch = cos(heading), sh = sin(heading)
        let al = f.along * s, ac = f.across * s
        let c = center
        return CGPoint(x: c.x + al * ch - ac * sh, y: c.y + al * sh + ac * ch)
    }

    private func wanders(_ a: Activity) -> Bool {
        switch a {
        case .drift, .explore, .gather, .play: true
        default: false
        }
    }

    private func pickTarget(for activity: Activity, state: CreatureState) {
        let p = position
        switch activity {
        case .sleep:
            if let nest = state.traces.last(where: { $0.kind == .nest }) {
                target = CGPoint(x: nest.x, y: nest.y - 0.02)
            } else {
                target = CGPoint(x: min(max(p.x, 0.3), 0.7), y: 0.72)
            }
            dwellUntil = .infinity
        case .drift:
            target = CGPoint(x: p.x + random(-0.08, 0.08), y: p.y + random(-0.05, 0.05))
            dwellUntil = time + random(2, 6)
        case .explore:
            target = CGPoint(x: random(0.12, 0.88), y: random(0.3, 0.85))
            dwellUntil = time + random(2.5, 7)
        case .approach:
            target = CGPoint(x: 0.5, y: 0.8)
            dwellUntil = .infinity
        case .watch:
            target = CGPoint(x: p.x + random(-0.05, 0.05), y: max(p.y, 0.55))
            dwellUntil = .infinity
        case .hide:
            target = CGPoint(x: p.x < 0.5 ? 0.1 : 0.9, y: random(0.75, 0.88))
            dwellUntil = .infinity
        case .play:
            target = CGPoint(x: random(0.2, 0.8), y: random(0.35, 0.8))
            dwellUntil = time + random(0.6, 1.6)
        case .gather:
            target = CGPoint(x: random(0.15, 0.85), y: random(0.6, 0.88))
            dwellUntil = time + random(3, 8)
        case .build:
            target = CGPoint(x: p.x, y: max(p.y, 0.65))
            dwellUntil = .infinity
        }
    }
}

/// A tentacle: a verlet chain of points in scene points, pinned at its sheath.
struct Tentacle: Sendable {
    private(set) var points: [CGPoint]
    private var previous: [CGPoint]

    init(anchor: CGPoint, count: Int, spacing: Double) {
        points = (0..<count).map { CGPoint(x: anchor.x, y: anchor.y + Double($0) * spacing) }
        previous = points
    }

    /// One step: inertia plus `force(point, fraction along)`, a stiff root along `rest`, length
    /// constraints, and `outside` applied to every free point after each pass.
    mutating func step(
        anchor: CGPoint, rest: CGVector, segLen: Double, dt: Double,
        force: (CGPoint, Double) -> CGVector, outside: (CGPoint) -> CGPoint
    ) {
        let n = points.count
        points[0] = anchor
        for i in 1..<n {
            let fi = Double(i) / Double(n)
            let vx = (points[i].x - previous[i].x) * 0.94
            let vy = (points[i].y - previous[i].y) * 0.94
            previous[i] = points[i]
            let f = force(points[i], fi)
            points[i].x += vx + f.dx * dt * dt
            points[i].y += vy + f.dy * dt * dt
        }
        // The root is stiff: it leaves the sheath along its rest direction.
        for i in 1..<6 {
            let w = 0.25 * Double(6 - i) / 5
            let r = CGPoint(x: anchor.x + rest.dx * segLen * Double(i), y: anchor.y + rest.dy * segLen * Double(i))
            points[i].x += (r.x - points[i].x) * w
            points[i].y += (r.y - points[i].y) * w
        }
        for _ in 0..<8 {
            points[0] = anchor
            for i in 1..<n {
                let dx = points[i].x - points[i - 1].x, dy = points[i].y - points[i - 1].y
                let d = max((dx * dx + dy * dy).squareRoot(), 0.001)
                let corr = (d - segLen) / d
                if i == 1 {
                    points[i].x -= dx * corr; points[i].y -= dy * corr
                } else {
                    points[i - 1].x += dx * corr * 0.5; points[i - 1].y += dy * corr * 0.5
                    points[i].x -= dx * corr * 0.5; points[i].y -= dy * corr * 0.5
                }
            }
            for i in 1..<n { points[i] = outside(points[i]) }
        }
    }
}

extension CGVector {
    static func + (l: CGVector, r: CGVector) -> CGVector { CGVector(dx: l.dx + r.dx, dy: l.dy + r.dy) }
}
