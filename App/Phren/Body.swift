import CoreGraphics
import Foundation
import PhrenCore

/// How a genome is built as a jellyfish, as the app reads it. The genome itself is untouched.
///
/// Most genome fields are jittered around a fixed mean at hatching (see `GenomeDerivation`), so
/// read raw they would give near-identical animals. Each field is first spread over its own
/// distribution (`spread`), so the whole range of shapes is actually used.
struct Form: Equatable, Sendable {
    /// Adult bell height over radius: about 0.4 is a flat saucer, about 1 a tall bell.
    var bellAspect: Double
    /// Where the margin cuts the bell, as a fraction of its height: below zero the bell is deeper
    /// than a hemisphere, above zero a shallow cap.
    var marginCut: Double
    /// Mesoglea thickness at the apex and at the sides, as fractions of height and radius.
    var wallTop: Double
    var wallSide: Double
    /// Adult bell radius as a fraction of the scene's smaller side.
    var radiusScale: Double
    /// Marginal tentacles: how many, segment length in bell radii.
    var tentacles: Int
    var tentacleLength: Double
    /// Radial canals: 4, 8 or 16, and whether they fork toward the margin.
    var canals: Int
    var branched: Bool
    /// Notches in the margin (each with a light-sensing rhopalium) and their depth.
    var scallops: Int
    var scallopDepth: Double
    /// Oral arms: length in bell radii and how frilled their edges are.
    var oralLength: Double
    var frill: Double
    /// The four gonads: 0 a thin open horseshoe, 1 a full round leaf; and their size.
    var gonadShape: Double
    var gonadSize: Double
    var jiggle: Double
    var milk: Double
    var organGlow: Double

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

        bellAspect = 0.4 + 0.65 * round
        marginCut = -0.14 + 0.32 * ph[1]
        wallTop = 0.24 + 0.16 * (1 - clear)
        wallSide = 0.07 + 0.06 * (1 - clear)
        radiusScale = 0.17 + 0.09 * size
        tentacles = [8, 12, 16, 24][min(Int(spacing * 4), 3)]
        tentacleLength = 0.12 + 0.2 * ph[3]
        canals = eye < 0.3 ? 4 : (eye < 0.7 ? 8 : 16)
        branched = ph[2] > 0.45
        scallops = ph[0] < 0.5 ? 8 : 16
        scallopDepth = 0.02 + 0.06 * ph[0]
        oralLength = 0.7 + 1.3 * (1 - ph[3]) * (0.6 + 0.4 * wob)
        frill = wob
        gonadShape = ph[2]
        gonadSize = 0.13 + 0.07 * glow
        jiggle = 0.2 + 1.0 * wob
        milk = 1 - clear
        organGlow = glow
    }
}

/// Where along its growth the body is, as weights the drawing reads. `maturity` runs 0 to 5:
/// planula (cell), ephyra (larva), young medusa (juvenile), medusa (adult), elder.
struct Stage: Equatable, Sendable {
    var maturity: Double
    /// Size relative to the adult bell.
    var size: Double
    /// How much of the planula is still showing (1 below 0.75, 0 above 1.15).
    var planula: Double
    /// Ephyra arms: 1 a star of eight lappets, 0 a closed bell; and how far the bell has filled
    /// in between them (fraction of the radius).
    var arms: Double
    var web: Double
    /// Growth of the bell's depth toward the genome's adult shape.
    var dome: Double
    var tentacles: Double
    var oral: Double
    var gonads: Double
    var canals: Double
    var margin: Double
    /// Elder: a soft patina, slower pulse, longer tentacles.
    var patina: Double
    var pulseRate: Double
    var pulseAmplitude: Double

    init(_ m: Double) {
        let s = Form.smooth
        maturity = m
        let knots: [(Double, Double)] = [(0, 0.32), (1, 0.45), (2, 0.62), (3, 0.9), (4, 1.0), (5, 1.18)]
        var sz = knots.last!.1
        for i in 0..<knots.count - 1 where m <= knots[i + 1].0 {
            let (x0, y0) = knots[i], (x1, y1) = knots[i + 1]
            sz = y0 + (y1 - y0) * min(max((m - x0) / (x1 - x0), 0), 1)
            break
        }
        size = sz
        planula = 1 - s(0.75, 1.15, m)
        arms = 1 - s(1.6, 2.7, m)
        web = 0.36 + 0.64 * s(1.4, 2.7, m)
        dome = s(1.3, 3.0, m)
        patina = s(4.0, 5.0, m)
        tentacles = s(2.0, 3.1, m) * (1 + 0.4 * patina)
        oral = s(2.2, 3.3, m)
        gonads = s(2.7, 3.5, m)
        canals = 0.55 * s(0.9, 1.5, m) + 0.45 * s(1.8, 2.8, m)
        margin = 0.6 * s(1.0, 1.6, m) + 0.4 * s(1.8, 2.6, m)
        pulseRate = (1.35 - 0.35 * s(1.5, 3, m)) * (1 - 0.3 * patina)
        pulseAmplitude = 0.95 - 0.2 * s(1.5, 3, m)
    }
}

/// The bell's geometry this frame, in points: radius, height, the margin plane, the
/// subumbrellar cavity, and how far the bell's origin sits behind the body's centre.
struct Bell: Sendable {
    var R: Double, H: Double, cut: Double
    var innerR: Double, innerH: Double
    var shift: Double
    /// Screen frame: heading (apex direction) and tilt toward the person.
    var ch: Double, sh: Double, ct: Double, st: Double
    var center: CGPoint
    var contraction: Double

    /// The bell's origin on screen.
    var origin: CGPoint { CGPoint(x: center.x - shift * ch, y: center.y - shift * sh) }

    /// Projects a point in bell coordinates (across, depth, along the axis) to the screen.
    func project(across u: Double, depth v: Double, axis a: Double) -> CGPoint {
        let w = ct * a - st * v
        let o = origin
        return CGPoint(x: o.x + w * ch - u * sh, y: o.y + w * sh + u * ch)
    }

    /// A screen point in the bell's screen frame: points along the axis from the origin, across.
    func frame(_ pt: CGPoint) -> (along: Double, across: Double) {
        let o = origin
        let dx = pt.x - o.x, dy = pt.y - o.y
        return (dx * ch + dy * sh, -dx * sh + dy * ch)
    }

    /// Normalized distance from the origin against the dome's outline (1 on it), and whether the
    /// point is on the dome side of the margin.
    func dome(_ along: Double, _ across: Double) -> (d: Double, above: Bool) {
        let alongExtent = ((H * ct) * (H * ct) + (R * st) * (R * st)).squareRoot()
        let x = along / max(alongExtent, 1), y = across / max(R, 1)
        // Only strictly above the whole margin ellipse: below it is the opening, where tentacles
        // on the far side of the margin may show through.
        return ((x * x + y * y).squareRoot(), along > cut * ct + R * abs(st) + 2)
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

/// A spark of light thrown into the water by a touch. It flies out, hangs, then drains back
/// into the bell. Scene points.
struct Spark: Sendable {
    var x: Double, y: Double
    var vx: Double, vy: Double
    var age: Double
    /// Seconds before it appears, so a burst unrolls instead of popping.
    var delay: Double
    /// When it turns home, and where on the bell it goes back to (angle around the centre).
    var turn: Double
    var home: Double
    var hue: Double
    var size: Double
    /// 0: spectral, 1: warm, 2: blue-green.
    var tone: Int
    var alpha = 0.0
}

/// The body's moment-to-moment motion: a view of the creature, never part of its identity.
/// It reads the life core's state and moves with simple physics, so movement shows intention
/// (approach, hesitation, retreat) without any canned animation. It swims the way a medusa does:
/// each contraction of the bell is a push along its apex, and it steers by turning the bell.
/// It may use its own randomness; it never writes back into creature state.
///
/// Layout, for the physics work that follows: `pulse` drives the bell, `thrust`, `intentForce`
/// and `dragForce` are the forces, `integrate` moves it, `Tentacle.step` runs the chains, and
/// touch light lives under `Touch light`.
@MainActor
final class BodyModel {
    /// Position in the scene, each coordinate in [0, 1].
    private(set) var position = CGPoint(x: 0.5, y: 0.55)
    private var velocity = CGVector.zero
    private var target = CGPoint(x: 0.5, y: 0.55)
    /// Where it is looking, as an offset in [-1, 1].
    private(set) var look = CGVector.zero
    private var lookTarget = CGVector.zero

    private(set) var breathPhase = 0.0
    private(set) var time = 0.0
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

    /// Growth, 0 to 5: planula, ephyra, young medusa, medusa, elder. Set by the view.
    /// Until the life core exposes `growth.maturity`, the app shows the adult medusa.
    var maturity = 3.5
    private(set) var stage = Stage(3.5)

    private(set) var form: Form?
    private var formSeed: UInt64?
    /// Screen-plane angle the apex points along (y down; -pi/2 is straight up).
    private(set) var heading = -Double.pi / 2
    /// How far the apex turns toward the person, in [-1, 1] (negative: shows its underside).
    private(set) var tilt = 0.15
    /// The pulse: phase within the current beat, and the bell's contraction in [0, 1].
    private(set) var pulsePhase = 0.0
    private(set) var contraction = 0.0
    private var lastContraction = 0.0
    private(set) var pulseRate = 0.0
    private var pulseAmp = 0.8
    private var stallUntil = 0.0
    private var flutterUntil = 0.0
    /// Colour running down the canals, advanced faster on each contraction.
    private(set) var iridescence = 0.0
    /// The planula's ciliary beat.
    private(set) var ciliaPhase = 0.0
    private(set) var spin = 0.0
    /// Scene size in points, set by the view; the bell's size follows from it, the form and growth.
    var sceneSize = CGSize(width: 393, height: 852)
    /// Adult bell radius in points, before growth.
    private(set) var adultRadius = 90.0
    private(set) var bell = Bell(R: 90, H: 60, cut: 0, innerR: 80, innerH: 40, shift: 30,
                                 ch: 0, sh: -1, ct: 1, st: 0, center: .zero, contraction: 0)
    private(set) var tentacles: [Tentacle] = []
    private(set) var oralArms: [Tentacle] = []
    /// How far the tentacles are paid out, in [0, 1].
    private(set) var reach = 1.0
    private(set) var velocityPoints = CGVector.zero

    // Touch light: a burst running over the bell from the touch point, the pulse knocked out of
    // rhythm and finding it again, a coherent band under a stroking finger, and a warm slow
    // heartbeat under a still one.
    /// Burst origin in the screen frame around the body centre (along the apex, across).
    private(set) var burstAlong = 0.0
    private(set) var burstAcross = 0.0
    private(set) var burstAge = 10.0
    private(set) var burstStrength = 0.0
    /// 0: spectral; 1: warm (after a hold).
    private(set) var burstWarm = 0.0
    /// How far the bell's light is out of step; decays back to zero.
    private(set) var scatter = 0.0
    /// Stroke band position from margin (0) to apex (1).
    private(set) var strokeAt = 0.0
    private(set) var strokeLevel = 0.0
    private(set) var strokePhase = 0.0
    private(set) var hold = 0.0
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

    private var center: CGPoint {
        CGPoint(x: position.x * sceneSize.width, y: position.y * sceneSize.height)
    }

    /// A scene point in the screen frame around the body centre: along the apex, across.
    private func bodyFrame(_ pt: CGPoint) -> (along: Double, across: Double) {
        let dx = pt.x - center.x, dy = pt.y - center.y
        return (dx * bell.ch + dy * bell.sh, -dx * bell.sh + dy * bell.ch)
    }

    /// Whether a scene point (in points) is on or near the body.
    func touches(_ pt: CGPoint, margin: Double = 1.25) -> Bool {
        let f = bell.frame(pt)
        if stage.planula > 0.5 {
            let r = bell.R
            let b = bodyFrame(pt)
            return (b.along * b.along / (r * r * 1.7) + b.across * b.across / (r * r * 0.4)).squareRoot() < margin
        }
        return bell.dome(f.along, f.across).d < margin
    }

    // MARK: Geometry

    private func updateBell() {
        let form = self.form ?? Form(Genome.Body(hues: [0, 0, 0], saturation: 0.5, lightness: 0.5, size: 0.35,
                                                  roundness: 0.85, translucency: 0.55, glow: 0.5, eyeSpacing: 0.5,
                                                  eyeSize: 0.7, wobble: 0.4, ripplePhases: [0.5, 0.5, 0.5, 0.5]))
        let s = stage
        let R0 = adultRadius * s.size
        let c = contraction
        let aspect = 0.16 + (form.bellAspect - 0.16) * s.dome
        let cutF = form.marginCut * s.dome
        // Contracting, the margin pulls in and the bell grows taller.
        let R = R0 * (1 - 0.08 * c)
        let H = R0 * aspect * (1 + 0.22 * c)
        let cut = cutF * H
        let innerR = R * (1 - form.wallSide - 0.05 * (1 - s.dome))
        let innerH = H * (1 - form.wallTop) * s.dome + H * 0.45 * (1 - s.dome)
        let tau = tilt * 1.1
        let ct = cos(tau), st = sin(tau)
        bell = Bell(R: R, H: H, cut: cut, innerR: innerR, innerH: innerH, shift: ct * (H + cut) / 2,
                    ch: cos(heading), sh: sin(heading), ct: ct, st: st, center: center, contraction: c)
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
        let rim = max(bell.R, bell.H)
        for i in 0..<count {
            if sparks.count >= Self.maxSparks { sparks.removeFirst() }
            // Out over the bell from the touch, fanning round it like light running down the canals.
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
        let onBody = touches(pt)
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
            let fr = bell.frame(pt)
            strokeAt = (fr.along / max(bell.ct, 0.3) - bell.cut) / max(bell.H - bell.cut, 1)
            strokePhase += moved / max(bell.R, 1) * 0.6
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

        let c = center
        let R = bell.R, H = bell.H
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
                // Drain back into the bell.
                let hx = c.x + cos(s.home) * R * 0.6, hy = c.y + sin(s.home) * H * 0.4
                let dx = hx - s.x, dy = hy - s.y
                let pull = min(s.age - s.turn, 1.5) * 9
                s.vx += (dx * pull - s.vx * 3.2) * dt
                s.vy += (dy * pull - s.vy * 3.2) * dt
                let d = (dx * dx + dy * dy).squareRoot()
                if d < R * 0.7 { s.alpha -= dt * 2.4 }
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
        if stage.maturity != maturity { stage = Stage(maturity) }
        adultRadius = min(sceneSize.width, sceneSize.height) * (form?.radiusScale ?? 0.2)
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
        guard dt > 0 else {
            updateBell()
            return
        }
        pulse(dt: dt, state: state)
        orient(dt: dt, state: state)
        integrate(force: thrust(dt: dt) + intentForce(state: state) + dragForce(), dt: dt)

        if finger == nil, random(0, 1) < dt * (0.8 + 2 * p.curiosity) {
            lookTarget = CGVector(
                dx: (target.x - position.x) * 4 + random(-0.5, 0.5) * p.curiosity,
                dy: (target.y - position.y) * 4 + random(-0.3, 0.3) * p.curiosity)
        }
        lookTarget.dx = min(max(lookTarget.dx, -1), 1)
        lookTarget.dy = min(max(lookTarget.dy, -1), 1)
        let follow = min(dt * 14, 1)
        look.dx += (lookTarget.dx - look.dx) * follow
        look.dy += (lookTarget.dy - look.dy) * follow

        let breathsPerSecond = activity == .sleep ? 0.13 : (0.2 + 0.45 * p.arousal) * (1 - 0.4 * hold)
        breathPhase += dt * breathsPerSecond * 2 * .pi
        squash = max(squash - dt * 0.9, 0)
        flinch = max(flinch - dt * 0.8, 0)

        updateBell()
        stepTentacles(dt: dt, state: state)
        stepTouchLight(dt: dt)
    }

    // MARK: The pulse

    /// A beat is a quick contraction and a slow relaxation. Arousal sets the pace; unease makes it
    /// stall or flutter; asleep, it pulses only rarely; held, it slows to a heartbeat.
    private func pulse(dt: Double, state: CreatureState) {
        let p = state.pressures
        let sleeping = state.activity == .sleep
        var rate = sleeping ? 0.07 : 0.3 + 0.85 * p.arousal - 0.12 * p.fatigue
        var amp = stage.pulseAmplitude
        if !sleeping && time > stallUntil && time > flutterUntil && random(0, 1) < dt * p.unease * 1.6 {
            if random(0, 1) < 0.5 {
                stallUntil = time + random(0.6, 1.8)
            } else {
                flutterUntil = time + random(0.8, 1.6)
            }
        }
        if time < stallUntil || flinch > 0.5 { rate *= 0.05 }
        if time < flutterUntil || flinch > 0.1 {
            rate = rate * 2.6 + 1.2 * flinch
            amp *= 0.45
        }
        // Held: a slow, warm heartbeat.
        rate = rate * (1 - hold) + 0.45 * hold
        rate *= stage.pulseRate * (1 - stage.planula)
        pulseRate = rate
        pulseAmp += (amp - pulseAmp) * min(dt * 3, 1)
        pulsePhase += dt * rate
        if pulsePhase >= 1 { pulsePhase -= pulsePhase.rounded(.down) }
        // Quick contraction over the first 30% of the beat, slow relaxation after.
        let x = pulsePhase
        let shape: Double
        if x < 0.3 {
            let t = x / 0.3
            shape = t * t * (3 - 2 * t)
        } else {
            let t = (x - 0.3) / 0.7
            shape = (1 - t) * (1 - t) * (1 + 0.6 * t)
        }
        lastContraction = contraction
        contraction = shape * pulseAmp * (1 - stage.planula)
        iridescence += dt * (0.12 + 0.5 * contraction + 0.3 * strokeLevel)
        ciliaPhase += dt * (0.8 + 1.6 * p.arousal) * (sleeping ? 0.2 : 1)
        spin += dt * (sleeping ? 0.01 : 0.04 + 0.08 * p.arousal)
    }

    // MARK: Forces, in scene units per second squared

    /// Each contraction pushes it along its apex; a planula glides on its cilia instead.
    private func thrust(dt: Double) -> CGVector {
        let squeeze = max(contraction - lastContraction, 0) / dt
        let glide = stage.planula * 0.25
        let k = 0.35 * squeeze + glide
        return CGVector(dx: cos(heading) * k / sceneSize.width * adultRadius,
                        dy: sin(heading) * k / sceneSize.height * adultRadius)
    }

    /// A gentle pull toward its goal, so it arrives even between pulses.
    private func intentForce(state: CreatureState) -> CGVector {
        guard time > hesitateUntil && state.activity != .sleep else {
            // Resting or asleep it sinks very slowly between pulses.
            return CGVector(dx: 0, dy: 0.004)
        }
        let k = 0.4 * (1 - 0.7 * hold)
        return CGVector(dx: (target.x - position.x) * k, dy: (target.y - position.y) * k + 0.003)
    }

    /// The water: drag proportional to velocity, heavier while it is held.
    private func dragForce() -> CGVector {
        let k = 1.3 * (1 + 2 * hold)
        return CGVector(dx: -velocity.dx * k, dy: -velocity.dy * k)
    }

    private func integrate(force: CGVector, dt: Double) {
        velocity.dx += force.dx * dt
        velocity.dy += force.dy * dt
        if flinch > 0 {
            velocity.dx += random(-1, 1) * flinch * 0.5 * dt * 60 * 0.02
            velocity.dy += random(-1, 1) * flinch * 0.5 * dt * 60 * 0.02
        }
        let v = (velocity.dx * velocity.dx + velocity.dy * velocity.dy).squareRoot()
        if v > 0.6 { velocity.dx *= 0.6 / v; velocity.dy *= 0.6 / v }
        position.x = min(max(position.x + velocity.dx * dt, 0.12), 0.88)
        position.y = min(max(position.y + velocity.dy * dt, 0.16), 0.8)
        velocityPoints = CGVector(dx: velocity.dx * sceneSize.width, dy: velocity.dy * sceneSize.height)
    }

    // MARK: Orientation

    /// It steers by turning its bell: apex toward where it wants to go, mostly upright; toward the
    /// finger when it attends, away from it when uneasy.
    private func orient(dt: Double, state: CreatureState) {
        let p = state.pressures
        let sleeping = state.activity == .sleep
        let W = sceneSize.width, H = sceneSize.height
        let up = -Double.pi / 2
        var want = up + 0.25 * sin(time * 0.19) + look.dx * 0.3
        let tx = (target.x - position.x) * W, ty = (target.y - position.y) * H
        if (tx * tx + ty * ty).squareRoot() > adultRadius * 0.6 && time > hesitateUntil && !sleeping {
            want = atan2(ty, tx)
        }
        var wantTilt = 0.15
        if let finger {
            let dx = (finger.x - position.x) * W, dy = (finger.y - position.y) * H
            let fleeing = p.unease > 0.45 || state.activity == .hide
            if dx * dx + dy * dy > 100 && !(fingerOnBody && hold > 0.2) {
                want = fleeing ? atan2(-dy, -dx) : atan2(dy, dx)
            }
            wantTilt = fleeing ? -0.3 : 0.6
        } else if state.activity == .approach {
            wantTilt = 0.5
        } else if state.activity == .watch {
            wantTilt = 0.35
        }
        // Mostly upright: a bell turns far from vertical only to flee.
        var dev = want - up
        while dev > .pi { dev -= 2 * .pi }
        while dev < -.pi { dev += 2 * .pi }
        let limit = p.unease > 0.45 ? 2.2 : 1.15
        want = up + min(max(dev, -limit), limit)
        if sleeping {
            want = up + 0.35 + 0.08 * sin(breathPhase)
            wantTilt = 0.1
        }
        // The young star shows its face: a flat ephyra is seen from a little above.
        wantTilt += 0.55 * stage.arms * (1 - stage.planula)
        wantTilt -= p.unease * 0.5 + flinch * 0.6
        var dh = want - heading
        while dh > .pi { dh -= 2 * .pi }
        while dh < -.pi { dh += 2 * .pi }
        let turn = dh * min(dt * (sleeping ? 0.3 : 0.9 + 1.4 * p.arousal) * (1 - 0.6 * hold), 1)
        heading += min(max(turn, -2 * dt), 2 * dt)
        tilt += (max(min(wantTilt, 0.8), -0.6) - tilt) * min(dt * 1.4, 1)
    }

    // MARK: Tentacles and oral arms

    static let segments = 22
    static let oralSegments = 16

    private func stepTentacles(dt: Double, state: CreatureState) {
        let p = state.pressures
        let sleeping = state.activity == .sleep
        let form = self.form
        let count = form?.tentacles ?? 8
        let wantReach = (sleeping ? 0.75 : max(0.2, 1 - p.unease * 0.6 - flinch)) * stage.tentacles
        reach += (wantReach - reach) * min(dt * (wantReach < reach ? 4 : 0.6), 1)
        let b = bell
        let vmag = (velocityPoints.dx * velocityPoints.dx + velocityPoints.dy * velocityPoints.dy).squareRoot()
        let swim = min(vmag / 40, 1)
        // Behind the bell: away from the apex, on screen.
        let back = CGVector(dx: -b.ct * b.ch, dy: -b.ct * b.sh)
        let marginR = b.R * (1 - 0.26 * b.contraction)

        let segLen = b.R * (form?.tentacleLength ?? 0.2) * max(reach, 0.02) * 0.9
        if tentacles.count != count {
            tentacles = (0..<count).map { _ in Tentacle(anchor: center, count: Self.segments, spacing: segLen) }
        }
        let waveAmp = 90 * min(1, 0.16 / max(form?.tentacleLength ?? 0.16, 0.05))
        for k in 0..<count {
            let lam = (Double(k) + 0.5) / Double(count) * 2 * .pi + spin * 0.0
            let u = cos(lam) * marginR, v = sin(lam) * marginR
            let anchor = b.project(across: u, depth: v, axis: b.cut)
            // Out from the margin a little, then down behind the bell.
            let out = CGVector(dx: anchor.x - b.origin.x, dy: anchor.y - b.origin.y)
            let ol = max((out.dx * out.dx + out.dy * out.dy).squareRoot(), 1)
            var rx = back.dx + out.dx / ol * 0.35, ry = back.dy + out.dy / ol * 0.35 + 0.2
            let rl = max((rx * rx + ry * ry).squareRoot(), 0.001)
            rx /= rl; ry /= rl
            let phase = Double(k) * 1.7
            let waveSpeed = 0.7 + p.arousal * 1.1
            tentacles[k].step(
                anchor: anchor, rest: CGVector(dx: rx, dy: ry), segLen: segLen, dt: dt, rootStiffness: 0.12,
                force: { pt, fi in
                    let wave = sin(self.time * waveSpeed - fi * 5 + phase) * fi
                    let trail = 80 + 600 * swim
                    let away = self.repulsion(pt)
                    return CGVector(dx: trail * back.dx + wave * waveAmp * (-ry) + away.dx,
                                    dy: 60 + trail * back.dy + wave * waveAmp * rx + away.dy)
                },
                outside: { pt in self.keepOutside(pt) })
        }

        // Oral arms: four frilled ribbons from the centre of the bell's underside.
        let oralLen = b.R * (form?.oralLength ?? 1.2) / Double(Self.oralSegments) * max(stage.oral, 0.02)
        if oralArms.count != 4 {
            oralArms = (0..<4).map { _ in Tentacle(anchor: center, count: Self.oralSegments, spacing: oralLen) }
        }
        for k in 0..<4 {
            let lam = (Double(k) + 0.5) / 4 * 2 * .pi
            let anchor = b.project(across: cos(lam) * b.R * 0.1, depth: sin(lam) * b.R * 0.1,
                                   axis: b.cut + (b.innerH - b.cut) * 0.25)
            let rx = back.dx, ry = back.dy
            let phase = Double(k) * 2.1
            oralArms[k].step(
                anchor: anchor, rest: CGVector(dx: rx, dy: ry), segLen: oralLen, dt: dt, rootStiffness: 0.3,
                force: { _, fi in
                    let wave = sin(self.time * 0.6 - fi * 3 + phase) * fi
                    let trail = 60 + 500 * swim
                    return CGVector(dx: trail * back.dx + wave * 50 * (-ry), dy: 50 + trail * back.dy + wave * 50 * rx)
                },
                outside: { $0 })
        }
    }

    /// A soft push away from the dome for points near it, in points per second squared.
    private func repulsion(_ pt: CGPoint) -> CGVector {
        let f = bell.frame(pt)
        let (d, above) = bell.dome(f.along, f.across)
        guard above, d < 1.5, d > 1e-4 else { return .zero }
        let o = bell.origin
        let dx = pt.x - o.x, dy = pt.y - o.y
        let l = max((dx * dx + dy * dy).squareRoot(), 1)
        let k = 2400 * (1.5 - d) * (1.5 - d)
        return CGVector(dx: dx / l * k, dy: dy / l * k)
    }

    /// Pushes a point out of the dome, so a tentacle never lies across the bell.
    private func keepOutside(_ pt: CGPoint) -> CGPoint {
        let f = bell.frame(pt)
        let (d, above) = bell.dome(f.along, f.across)
        let margin = 1.04
        guard above, d < margin, d > 1e-4 else { return pt }
        let o = bell.origin
        let s = margin / d
        return CGPoint(x: o.x + (pt.x - o.x) * s, y: o.y + (pt.y - o.y) * s)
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
                target = CGPoint(x: nest.x, y: nest.y - 0.08)
            } else {
                target = CGPoint(x: min(max(p.x, 0.3), 0.7), y: 0.6)
            }
            dwellUntil = .infinity
        case .drift:
            target = CGPoint(x: p.x + random(-0.08, 0.08), y: p.y + random(-0.06, 0.04))
            dwellUntil = time + random(2, 6)
        case .explore:
            target = CGPoint(x: random(0.15, 0.85), y: random(0.22, 0.7))
            dwellUntil = time + random(2.5, 7)
        case .approach:
            target = CGPoint(x: 0.5, y: 0.62)
            dwellUntil = .infinity
        case .watch:
            target = CGPoint(x: p.x + random(-0.05, 0.05), y: max(p.y, 0.45))
            dwellUntil = .infinity
        case .hide:
            target = CGPoint(x: p.x < 0.5 ? 0.14 : 0.86, y: random(0.6, 0.75))
            dwellUntil = .infinity
        case .play:
            target = CGPoint(x: random(0.2, 0.8), y: random(0.25, 0.7))
            dwellUntil = time + random(0.6, 1.6)
        case .gather:
            target = CGPoint(x: random(0.15, 0.85), y: random(0.5, 0.75))
            dwellUntil = time + random(3, 8)
        case .build:
            target = CGPoint(x: p.x, y: max(p.y, 0.55))
            dwellUntil = .infinity
        }
    }
}

/// A tentacle or oral arm: a verlet chain of points in scene points, pinned at its root.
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
        anchor: CGPoint, rest: CGVector, segLen: Double, dt: Double, rootStiffness: Double,
        force: (CGPoint, Double) -> CGVector, outside: (CGPoint) -> CGPoint
    ) {
        let n = points.count
        points[0] = anchor
        for i in 1..<n {
            let fi = Double(i) / Double(n)
            let vx = (points[i].x - previous[i].x) * 0.95
            let vy = (points[i].y - previous[i].y) * 0.95
            previous[i] = points[i]
            let f = force(points[i], fi)
            points[i].x += vx + f.dx * dt * dt
            points[i].y += vy + f.dy * dt * dt
        }
        // The root is stiff: it leaves the margin along its rest direction.
        for i in 1..<5 {
            let w = rootStiffness * Double(5 - i) / 4
            let r = CGPoint(x: anchor.x + rest.dx * segLen * Double(i), y: anchor.y + rest.dy * segLen * Double(i))
            points[i].x += (r.x - points[i].x) * w
            points[i].y += (r.y - points[i].y) * w
        }
        for _ in 0..<6 {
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
