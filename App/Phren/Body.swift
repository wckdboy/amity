import CoreGraphics
import Foundation
import PhrenCore
import simd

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

    static func smoothF(_ e0: Float, _ e1: Float, _ x: Float) -> Float {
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
        planula = 1 - s(0.85, 1.1, m)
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

/// How the body looks now: the genome's `Form`, the growth stage, and (from RulesV2 on) the form
/// it has grown into, `PhrenCore.Form`, read as a medusa.
struct Look: Sendable {
    /// Bell radius relative to the genome's adult radius.
    var size = 1.0
    /// Multiplies the genome's bell height (elongation).
    var height = 1.0
    /// Multiplies tentacle length.
    var tentacles = 1.0
    /// Colour in the bell and oral arms, 0 glassy to 1 richly tinted.
    var pigment = 0.3
    /// Iridescence along the canals and margin.
    var vivid = 0.7
    /// How deeply and slowly the bell flexes each pulse.
    var softness = 0.5
    /// Gonad lobes, 0 to 6.
    var organs = 4
    /// Frost of age.
    var patina = 0.0
    /// How far tentacles and oral arms have come in, 0 to 1.
    var tentacleGate = 1.0
    var oralGate = 1.0

    init() {}

    /// From the stage alone (RulesV1 creatures, which do not grow), or from what it has grown into.
    init(stage: Stage, grown: PhrenCore.Form?) {
        guard let g = grown else {
            size = stage.size
            patina = stage.patina
            tentacleGate = stage.tentacles
            oralGate = stage.oral
            return
        }
        // A growing creature's own form says when tentacles and arms have come in.
        tentacleGate = Form.smooth(0, 0.15, g.tentacleLength) * (1 + 0.4 * stage.patina)
        oralGate = Form.smooth(1.9, 2.6, stage.maturity)
        size = 0.32 + 0.86 * g.size
        height = 0.7 + 0.6 * g.elongation
        tentacles = 0.35 + 1.3 * g.tentacleLength
        pigment = g.pigment
        vivid = g.combVividness
        softness = g.softness
        organs = g.organs
        patina = max(g.patina, stage.patina * 0.3)
    }
}

/// The bell's shape this frame, in world units, in its own object space: apex along +y, origin at
/// the centre of the outer ellipsoid. `model` places it in the world.
struct BellShape: Sendable {
    var R: Float = 1, H: Float = 0.7, cut: Float = 0
    var innerR: Float = 0.9, innerH: Float = 0.5
    var contraction: Float = 0
    var model = matrix_identity_float4x4
    /// Rotation part of `model`, and the object origin in the world.
    var basis = matrix_identity_float3x3
    var origin = SIMD3<Float>()

    var phiMax: Float { acos(min(max(cut / H, -0.95), 0.95)) }
    var innerPhiMax: Float { acos(min(max(cut / max(innerH, 0.01), -0.95), 0.95)) }

    func toWorld(_ p: SIMD3<Float>) -> SIMD3<Float> { origin + basis * p }
    func toObject(_ p: SIMD3<Float>) -> SIMD3<Float> { basis.transpose * (p - origin) }

    /// The margin point at angle `theta`, in object space.
    func margin(_ theta: Float) -> SIMD3<Float> {
        let r = R * sin(phiMax) * (1 - 0.26 * contraction)
        return SIMD3<Float>(r * cos(theta), cut * (1 + 0.18 * contraction), r * sin(theta))
    }

    /// Where a ray meets the bell's bounding ellipsoid, if it does.
    func hit(origin o: SIMD3<Float>, dir d: SIMD3<Float>, scale: Float = 1.15) -> SIMD3<Float>? {
        let mid = (H + cut) / 2
        let half = SIMD3<Float>(R * scale, max((H - cut) / 2, R * 0.2) * scale + R * 0.1, R * scale)
        let oo = (toObject(o) - SIMD3<Float>(0, mid, 0)) / half
        let dd = (basis.transpose * d) / half
        let a = simd_dot(dd, dd), b = 2 * simd_dot(oo, dd), c = simd_dot(oo, oo) - 1
        let disc = b * b - 4 * a * c
        guard disc >= 0 else { return nil }
        let t = (-b - disc.squareRoot()) / (2 * a)
        guard t > 0 else { return nil }
        return o + d * t
    }
}

/// A seeded generator, so the snapshot harness renders the same motion every run.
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

/// A spark of light thrown into the water by a touch: it flies out, hangs, then drains back into
/// the bell. World units.
struct Spark: Sendable {
    var p: SIMD3<Float>
    var v: SIMD3<Float>
    var age: Float
    var delay: Float
    var turn: Float
    /// Where on the bell it returns to, in object space.
    var home: SIMD3<Float>
    var hue: Float
    var size: Float
    /// 0: spectral, 1: warm, 2: blue-green.
    var tone: Int
    var alpha: Float = 0
}

/// A tentacle or oral arm: a 3D Verlet chain pinned at its root.
struct Chain: Sendable {
    var points: [SIMD3<Float>]
    var previous: [SIMD3<Float>]

    init(anchor: SIMD3<Float>, count: Int, spacing: Float) {
        points = (0..<count).map { anchor - SIMD3<Float>(0, Float($0) * spacing, 0) }
        previous = points
    }
}

/// The body's moment-to-moment motion: a view of the creature, never part of its identity.
/// It reads the life core's state and moves with simple physics in 3D, so movement shows intention
/// (approach, hesitation, retreat) without canned animation. It swims the way a medusa does: each
/// contraction is a jet along the bell's axis, and it steers by turning the bell.
/// It may use its own randomness; it never writes back into creature state.
///
/// Layout, for the physics work that follows: `pulse` drives the bell, `thrust`, `intentForce`
/// and `dragForce` act on the body, `integrate` moves it, `stepChains` runs tentacles and oral arms
/// (gravity, buoyancy, drag in `flow`, collision with the bell), and touch light is under
/// `Touch light`.
@MainActor
final class BodyModel {
    /// Bell centre in world units.
    private(set) var position = SIMD3<Float>(0, 0.2, 0)
    private var velocity = SIMD3<Float>()
    private var target = SIMD3<Float>(0, 0.2, 0)
    /// Unit vector from the bell's centre to its apex.
    private(set) var axis = SIMD3<Float>(0, 1, 0)

    private(set) var time = 0.0
    private(set) var breathPhase = 0.0
    private var hesitateUntil = 0.0
    private var dwellUntil = 0.0
    private var lastActivity: Activity?
    private var lastDate: Date?
    private var rng: SplitMix

    /// Where the person's finger is, if touching, in scene coordinates (0...1, y down).
    var finger: CGPoint?
    private(set) var squash: Float = 0
    private(set) var flinch: Float = 0

    /// Growth, 0 to 5: planula, ephyra, young medusa, medusa, elder. Follows the creature's
    /// `growth.maturity`, eased over a few seconds so a change of phase morphs and never pops.
    /// RulesV1 creatures do not grow and stay adult (3.5). Tools may pin it with `maturityOverride`.
    private(set) var maturity = 3.5
    var maturityOverride: Double?
    private var maturitySet = false
    private(set) var stage = Stage(3.5)
    private(set) var look = Look()
    /// The world it lives in (RulesV2), as last seen.
    private(set) var world: PhrenCore.World?
    private(set) var form: Form?
    private var formSeed: UInt64?

    /// Viewport aspect (width over height), camera tilt for parallax, and how close the camera is
    /// framed on the creature (0 the whole water, 1 a close-up). Set by the view or the harness.
    var aspect: Float = 393.0 / 852.0
    /// Live sensor values from the view (zero in tools that don't set them).
    var ambient = Ambient()
    /// Parallax from the phone's tilt, relative to how it is usually held.
    private(set) var cameraTilt = CGVector.zero
    var framing: Float = 0
    /// In the room, the AR camera (in body units) replaces the pool's camera, so touches, gaze and
    /// approach all use the phone's real view. Set by the room each frame; nil in the pool.
    var cameraOverride: Camera?
    /// Water displacement and velocity from tilting (slosh), and turbulence from shaking.
    private(set) var slosh = SIMD2<Float>()
    private var sloshVelocity = SIMD2<Float>()
    private(set) var turbulence: Float = 0
    private(set) var loudness: Float = 0
    private var restGravity: SIMD3<Double>?
    private var smoothTilt = SIMD2<Double>()
    private var faceTurnUntil = 0.0
    private var faceTurning = false
    private(set) var camera = Camera(aspect: 393.0 / 852.0, time: 0, tilt: .zero, framing: 0, focus: .zero)

    // The pulse.
    private(set) var pulsePhase = 0.0
    private(set) var contraction: Float = 0
    private var lastContraction: Float = 0
    private(set) var pulseRate = 0.0
    private var pulseAmp = 0.8
    private var stallUntil = 0.0
    private var flutterUntil = 0.0
    private(set) var iridescence: Float = 0
    private(set) var ciliaPhase: Float = 0
    private(set) var spin: Float = 0

    private(set) var bell = BellShape()
    private(set) var tentacles: [Chain] = []
    private(set) var oralArms: [Chain] = []
    private(set) var reach: Float = 1

    // Touch light: a burst over the bell from the touch point, the rhythm knocked out of step and
    // finding itself again, a coherent band under a stroking finger, a warm heartbeat under a
    // still one.
    private(set) var burstPoint = SIMD3<Float>()
    private(set) var burstAge: Float = 10
    private(set) var burstStrength: Float = 0
    private(set) var burstWarm: Float = 0
    private(set) var scatter: Float = 0
    private(set) var strokeAt: Float = 0
    private(set) var strokeLevel: Float = 0
    private(set) var strokePhase: Float = 0
    private(set) var hold: Float = 0
    private var lastFinger: CGPoint?
    private var stillSince = 0.0
    private var stillAnchor = CGPoint.zero
    private var fingerOnBody = false
    private(set) var sparks: [Spark] = []
    static let maxSparks = 240

    // Expression: body language from its feelings and the phone's live senses (Expression.swift).
    let expression: ExpressionEngine
    /// The latest imagined thought, if any; set by the view.
    var thought: ThoughtCue?
    /// Where the person's gaze meets the water, and whether it rests on the creature.
    private(set) var eyeContact: Float = 0
    private var gazeWorld: SIMD3<Float>?
    private var now = Date(timeIntervalSince1970: 0)
    private var cues: [Cue] = []
    private var lastJolt = 0
    private var lastStartle = 0
    private var lastSurpriseCount = 0
    private var swayOffset: Float = 0

    init(seed: UInt64? = nil) {
        var system = SystemRandomNumberGenerator()
        let s = seed ?? system.next()
        rng = SplitMix(state: s)
        expression = ExpressionEngine(seed: s)
        sparks.reserveCapacity(Self.maxSparks)
    }

    /// Moments to be felt or heard (haptics, voice) since the last call. Tools that don't drain
    /// them lose only the oldest.
    func takeCues() -> [Cue] {
        let out = cues + expression.takeCues()
        cues.removeAll(keepingCapacity: true)
        return out
    }

    private func cue(_ c: Cue) {
        if cues.count > 32 { cues.removeFirst() }
        cues.append(c)
    }

    /// The light language for the bell shader.
    var expressionLight: ExpressionLight { expression.light }
    var pose: Pose { expression.pose }

    private func random(_ lo: Float, _ hi: Float) -> Float { Float.random(in: lo...hi, using: &rng) }

    // MARK: Hit testing

    /// Whether a scene point (0...1, y down) is on or near the body: a ray against its bounds.
    func touches(_ p: CGPoint) -> Bool {
        let r = camera.ray(p)
        return bell.hit(origin: r.origin, dir: r.dir, scale: 1.3) != nil
    }

    /// The finger's point in the water at the creature's depth.
    private func fingerWorld(_ p: CGPoint) -> SIMD3<Float> {
        let r = camera.ray(p)
        let t = (position.z - r.origin.z) / (abs(r.dir.z) > 1e-4 ? r.dir.z : -1e-4)
        return r.origin + r.dir * max(t, 0)
    }

    // MARK: Touch

    func react(to kind: Touch.Kind) {
        cue(.touched(kind))
        let at = finger.map { hitOrNearest($0) } ?? position
        switch kind {
        case .poke:
            squash = 0.18
            burst(at: at, strength: 1, warm: 0, scatter: 1)
            throwSparks(from: at, count: 80, speed: 2.2, tone: 0)
        case .stroke:
            squash = max(squash, 0.06)
            burst(at: at, strength: 0.55, warm: 0, scatter: 0.2)
            throwSparks(from: at, count: 24, speed: 1.3, tone: 0)
        case .hold:
            squash = max(squash, 0.1)
            burst(at: at, strength: 0.9, warm: 1, scatter: 0.35)
            throwSparks(from: at, count: 40, speed: 1.0, tone: 1)
        case .shake:
            flinch = 1
            scatter = 1.6
            burst(at: at, strength: 0.4, warm: 0, scatter: 1.6)
            throwSparks(from: at, count: 50, speed: 3.2, tone: 2)
        }
    }

    private func hitOrNearest(_ p: CGPoint) -> SIMD3<Float> {
        let r = camera.ray(p)
        if let h = bell.hit(origin: r.origin, dir: r.dir) { return h }
        let w = fingerWorld(p)
        let d = w - position
        let l = simd_length(d)
        return l > bell.R ? position + d / l * bell.R : w
    }

    private func burst(at p: SIMD3<Float>, strength: Float, warm: Float, scatter s: Float) {
        burstPoint = bell.toObject(p)
        burstAge = 0
        burstStrength = strength
        burstWarm = warm
        scatter = max(scatter, s)
    }

    private func throwSparks(from p: SIMD3<Float>, count: Int, speed: Float, tone: Int) {
        let out = simd_normalize(p - position + SIMD3<Float>(0, 0, 0.001))
        for _ in 0..<count {
            if sparks.count >= Self.maxSparks { sparks.remove(at: 0) }
            var dir = out + SIMD3<Float>(random(-1, 1), random(-1, 1), random(-1, 1)) * 0.9
            dir = simd_normalize(dir)
            let start = position + (p - position) * random(0.5, 1.0) + dir * bell.R * 0.1
            let home = SIMD3<Float>(random(-0.6, 0.6) * bell.R, random(bell.cut, bell.H * 0.8), random(-0.6, 0.6) * bell.R)
            sparks.append(Spark(p: start, v: dir * speed * random(0.4, 1.2), age: 0, delay: random(0, 0.25),
                                turn: random(0.9, 1.8) + (tone == 1 ? 0.6 : 0), home: home,
                                hue: random(0, 1), size: random(0.7, 1.8), tone: tone))
        }
    }

    /// Reads the finger as the body feels it: on the body, moving (stroke light) or still (hold).
    /// Classification into events stays with the touch reader.
    private func feel(dt: Float) {
        guard let f = finger else {
            fingerOnBody = false
            lastFinger = nil
            strokeLevel = max(strokeLevel - dt * 1.4, 0)
            hold = max(hold - dt * 0.9, 0)
            return
        }
        let r = camera.ray(f)
        let hit = bell.hit(origin: r.origin, dir: r.dir, scale: 1.3)
        let onBody = hit != nil
        let px = CGPoint(x: f.x * 400, y: f.y * 860)
        if lastFinger == nil {
            stillSince = time
            stillAnchor = px
            if let hit { burst(at: hit, strength: 0.35, warm: 0, scatter: 0) }
        }
        let moved = Float(lastFinger.map { hypot(px.x - $0.x, px.y - $0.y) } ?? 0)
        lastFinger = px
        fingerOnBody = onBody
        if let hit, moved / max(dt, 1e-3) > 40 {
            strokeLevel = min(strokeLevel + dt * 5, 1)
            let o = bell.toObject(hit)
            let phi = acos(min(max(o.y / max(bell.H, 0.01), -1), 1))
            strokeAt = min(max(phi / bell.phiMax, 0), 1)
            strokePhase += moved * 0.012
            if random(0, 1) < dt * 22 { throwSparks(from: hit, count: 1, speed: 0.8, tone: 0) }
        } else {
            strokeLevel = max(strokeLevel - dt * 1.4, 0)
        }
        if hypot(px.x - stillAnchor.x, px.y - stillAnchor.y) > 14 {
            stillAnchor = px
            stillSince = time
        }
        hold = onBody && time - stillSince > 0.45 ? min(hold + dt * 0.7, 1) : max(hold - dt * 0.9, 0)
    }

    private func stepTouchLight(dt: Float) {
        burstAge += dt
        scatter = max(scatter - dt * 0.55 * (1 + scatter), 0)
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
                s.v *= exp(-dt * 2.4)
                s.v += SIMD3<Float>(random(-1, 1), random(-1, 1), random(-1, 1)) * 0.3 * dt
                s.alpha = min(s.alpha + dt * 8, 1)
            } else {
                let home = bell.toWorld(s.home)
                let d = home - s.p
                let pull = min(s.age - s.turn, 1.5) * 9
                s.v += (d * pull - s.v * 3.2) * dt
                if simd_length(d) < bell.R * 0.5 { s.alpha -= dt * 2.4 }
                if s.age > s.turn + 3.5 { s.alpha -= dt * 2 }
            }
            s.p += s.v * dt
            if s.alpha <= 0 && s.age > 0.2 {
                sparks.swapAt(i, sparks.count - 1)
                sparks.removeLast()
            } else {
                sparks[i] = s
                i += 1
            }
        }
    }

    // MARK: Update

    func update(to date: Date, state: CreatureState, genome: Genome) {
        let dt = Float(min(lastDate.map { date.timeIntervalSince($0) } ?? 0, 1.0 / 20))
        lastDate = date
        time += Double(dt)
        if formSeed != genome.seed {
            formSeed = genome.seed
            form = Form(genome.body)
        }
        let wanted = maturityOverride ?? state.growth?.maturity ?? 3.5
        if !maturitySet || maturityOverride != nil {
            maturity = wanted
            maturitySet = true
        } else {
            maturity += (wanted - maturity) * Double(min(dt / 2.5, 1))
        }
        if stage.maturity != maturity { stage = Stage(maturity) }
        look = Look(stage: stage, grown: state.growth?.form)
        world = state.world
        now = date
        feelPhone(dt: dt)
        stepCameraRig(dt: dt)
        camera = cameraOverride ?? Camera(aspect: aspect, time: time, tilt: cameraTilt, framing: rig.framing,
                                          focus: rig.focus, focusSize: rig.size, closeness: Camera.closeness(state.pressures))
        let p = state.pressures
        let activity = state.activity
        feelLooked(dt: dt)
        expression.step(dt: Double(dt), date: date, state: state, genome: genome, ambient: ambient,
                        body: BodyContext(hold: hold, stroke: strokeLevel, eyeContact: eyeContact), thought: thought)
        respond(state: state)

        if activity != lastActivity {
            lastActivity = activity
            pickTarget(for: activity, state: state)
            hesitateUntil = time + Double(random(0.3, 1.2)) * (0.6 + p.unease)
        }
        // Restless (falling air pressure) it moves on sooner.
        if time > dwellUntil - Double(pose.restless) * 2 && wanders(activity) { pickTarget(for: activity, state: state) }
        if let finger, activity == .play || activity == .approach {
            target = clampToBox(fingerWorld(finger))
        }
        // Gathering or building: it swims to the patch the life core chose.
        if activity == .gather || activity == .build, let patch = state.world?.targetPatch {
            target = clampToBox(Water.floor(x: patch.x, y: patch.y) + SIMD3<Float>(0, 1.4 + bell.R, 0))
        }

        feel(dt: dt)
        if dt > 0 {
            pulse(dt: dt, state: state)
            orient(dt: dt, state: state)
            integrate(force: intentForce(state: state) + dragForce(), dt: dt)
            thrust(dt: dt)
            breathPhase += Double(dt) * (activity == .sleep ? 0.13 : 0.2 + 0.45 * p.arousal) * 2 * .pi
            squash = max(squash - dt * 0.9, 0)
            flinch = max(flinch - dt * 0.8, 0)
        }
        updateBell()
        if dt > 0 {
            stepChains(dt: dt, state: state)
            stepTouchLight(dt: dt)
        }
    }

    private func updateBell() {
        let form = self.form
        let s = stage
        let R0 = Water.sizeUnit * Float(form?.radiusScale ?? 0.2) * Float(look.size)
        let aspectFull = Float(form?.bellAspect ?? 0.7) * Float(look.height)
        let dome = Float(s.dome)
        let aspect = 0.16 + (aspectFull - 0.16) * dome
        var b = BellShape()
        // Posture: taller when curious, squashed when shy or sleepy.
        let stretch = expression.pose.stretch
        b.R = R0 * (1 - 0.35 * stretch)
        b.H = R0 * aspect * (1 + stretch)
        b.cut = Float(form?.marginCut ?? 0) * dome * b.H
        b.innerR = b.R * (1 - Float(form?.wallSide ?? 0.1) - 0.05 * (1 - dome))
        b.innerH = b.H * (1 - Float(form?.wallTop ?? 0.3)) * dome + b.H * 0.45 * (1 - dome)
        b.contraction = contraction
        // Basis: y along the axis; x stays as level as it can.
        let y = axis
        var x = simd_cross(y, SIMD3<Float>(0, 0, 1))
        if simd_length(x) < 1e-3 { x = SIMD3<Float>(1, 0, 0) }
        x = simd_normalize(x)
        let z = simd_cross(x, y)
        b.basis = simd_float3x3(columns: (x, y, z))
        // Place the bell so `position` is the middle of its height.
        b.origin = position - y * ((b.H + b.cut) / 2)
        b.model = simd_float4x4(columns: (x.w(0), y.w(0), z.w(0), b.origin.xyz1))
        bell = b
    }

    // MARK: The phone in the hand

    /// Tilt becomes parallax and a slosh of the water (it drifts with the tilt, then settles);
    /// shaking becomes turbulence; loudness ripples the light. The rest pose adapts, so however
    /// the phone is usually held reads as level.
    private func feelPhone(dt: Float) {
        let g = ambient.gravity
        let known = simd_length(g) > 0.2
        if known {
            if let r = restGravity {
                restGravity = r + (g - r) * Double(min(dt / 5, 1))
            } else {
                restGravity = g
            }
        }
        let rest = restGravity ?? g
        let delta = known ? g - rest : SIMD3<Double>()
        // Roll (x) and pitch (z), relative to the rest pose.
        let tilt = SIMD2<Double>(min(max(delta.x * 1.6, -1), 1), min(max(delta.z * 1.6, -1), 1))
        smoothTilt += (tilt - smoothTilt) * Double(min(dt * 4, 1))
        cameraTilt = CGVector(dx: smoothTilt.x, dy: smoothTilt.y)
        // Slosh: the water is pushed toward the low side and swings back, a spring with a little
        // overshoot.
        let push = SIMD2<Float>(Float(delta.x), Float(-delta.z) * 0.6) * 1.4
        sloshVelocity += ((push - slosh) * 6 - sloshVelocity * 2.2) * dt
        slosh += sloshVelocity * dt
        let shake = Float(max(ambient.shake - 0.06, 0))
        turbulence += (min(shake * 3, 1.5) - turbulence) * min(dt * (shake > 0 ? 6 : 1.2), 1)
        loudness += (Float(ambient.loudness) - loudness) * min(dt * 3, 1)
    }

    // MARK: Camera rig

    /// The camera follows with inertia: what it frames (focus, size, framing) trails the creature
    /// on a critically damped spring, so the documentary orbit never jerks when it darts.
    struct CameraRig: Sendable {
        var focus = SIMD3<Float>()
        var focusVelocity = SIMD3<Float>()
        var size: Float = 1
        var sizeVelocity: Float = 0
        var framing: Float = 0
        var framingVelocity: Float = 0
        var started = false
    }

    private(set) var rig = CameraRig()

    private func stepCameraRig(dt: Float) {
        let goalSize = bell.R
        guard rig.started, dt > 0 else {
            rig = CameraRig(focus: position, size: goalSize, framing: framing, started: true)
            return
        }
        // Critically damped: x'' = w^2 (goal - x) - 2 w x', integrated in small steps.
        let w: Float = 1.6
        let n = max(Int((dt / (1.0 / 120)).rounded(.up)), 1)
        let h = dt / Float(n)
        for _ in 0..<n {
            let pull: SIMD3<Float> = (position - rig.focus) * (w * w)
            let damp: SIMD3<Float> = rig.focusVelocity * (2 * w)
            rig.focusVelocity += (pull - damp) * h
            rig.focus += rig.focusVelocity * h
            rig.sizeVelocity += ((goalSize - rig.size) * w * w - rig.sizeVelocity * 2 * w) * h
            rig.size += rig.sizeVelocity * h
            rig.framingVelocity += ((framing - rig.framing) * w * w - rig.framingVelocity * 2 * w) * h
            rig.framing += rig.framingVelocity * h
        }
    }

    // MARK: Being looked at, and live reactions

    /// Where the person looks, from the face sense: a point in the water, and eye contact when the
    /// gaze rests near the creature on screen.
    private func feelLooked(dt: Float) {
        guard let g = ambient.gaze else {
            gazeWorld = nil
            eyeContact = max(eyeContact - dt * 1.5, 0)
            return
        }
        let screen = CGPoint(x: (g.x + 1) / 2, y: (1 - g.y) / 2)
        let w = fingerWorld(screen)
        gazeWorld = w
        let me = camera.viewProj * SIMD4<Float>(position, 1)
        let mx: Float = me.x / me.w, my: Float = me.y / me.w
        let dx: Float = Float(g.x) - mx, dy: Float = Float(g.y) - my
        let d: Float = (dx * dx + dy * dy).squareRoot()
        let near: Float = d < 0.35 ? 1 : (d < 0.6 ? (0.6 - d) / 0.25 : 0)
        eyeContact += (near - eyeContact) * min(dt * 3, 1)
    }

    /// The body's own response to live moments: a flinch and a burst of light at a sudden sound
    /// or a hard shake, a playful hop at surprise. Light and motion only.
    private func respond(state: CreatureState) {
        let a = ambient
        if a.jolt.count != lastJolt {
            lastJolt = a.jolt.count
            // A sharp shake of the phone floods it, as rough handling does.
            flinch = 1
            scatter = max(scatter, 1.4)
            burst(at: position, strength: 0.5, warm: 0, scatter: 1.4)
            throwSparks(from: position, count: 40, speed: 3, tone: 2)
        }
        if a.startle.count != lastStartle {
            lastStartle = a.startle.count
            let level = Float(expression.startled)
            if state.activity != .sleep && level > 0.15 {
                flinch = max(flinch, min(level * 1.1, 1))
                squash = max(squash, 0.12 * level)
                burst(at: position + axis * bell.H * 0.4, strength: 0.6 * level, warm: 0, scatter: 0.8 * level)
            }
        }
        let surprised = ambient.surprise > 0.55 ? 1 : 0
        if surprised != lastSurpriseCount {
            lastSurpriseCount = surprised
            if surprised == 1 && state.activity != .sleep {
                squash = max(squash, 0.1)
                throwSparks(from: position + axis * bell.H * 0.5, count: 30, speed: 1.6, tone: 0)
            }
        }
    }

    // MARK: The pulse

    /// A beat is a quick contraction and a slow relaxation with a little jelly overshoot. Arousal
    /// sets the pace; unease stalls or flutters it; asleep it pulses rarely; held, it slows to a
    /// warm heartbeat.
    private func pulse(dt: Float, state: CreatureState) {
        let p = state.pressures
        let q = pose
        let sleeping = state.activity == .sleep
        var rate = sleeping ? 0.07 : 0.3 + 0.85 * p.arousal - 0.12 * p.fatigue
        // How it feels sets the pace and depth: slow and regular when calm, quick when excited,
        // jets when afraid, long rests when sleepy (see `Pose`).
        rate *= sleeping ? 1 : q.rate
        // Softer bodies flex deeper and slower.
        var amp = stage.pulseAmplitude * (0.75 + 0.5 * look.softness) * q.amplitude
        if !sleeping && time > stallUntil && time > flutterUntil && Double(random(0, 1)) < Double(dt) * p.unease * 1.6 {
            if random(0, 1) < 0.5 {
                stallUntil = time + Double(random(0.6, 1.8))
            } else {
                flutterUntil = time + Double(random(0.8, 1.6))
            }
        }
        if time < stallUntil || flinch > 0.5 { rate *= 0.05 }
        if time < flutterUntil || flinch > 0.1 {
            rate = rate * 2.6 + 1.2 * Double(flinch)
            amp *= 0.45
        }
        rate = rate * Double(1 - hold) + 0.45 * Double(hold)
        rate *= stage.pulseRate * (1 - stage.planula)
        // Music it likes: the pulse slides onto the beat (or every second or fourth beat, whichever
        // is nearest its own pace) and keeps in phase with it.
        var lockPull = 0.0
        if q.beatLock > 0.02, let beat = ambient.beat, rate > 0.01, hold < 0.3 {
            let hz = beat.bpm / 60
            let divisor = [1.0, 2.0, 4.0].min { abs(log(hz / $0 / rate)) < abs(log(hz / $1 / rate)) } ?? 1
            let beatRate = hz / divisor
            rate += (beatRate - rate) * q.beatLock
            let beats = now.timeIntervalSince(beat.anchor) * beatRate
            var err = (beats - beats.rounded(.down)) - pulsePhase
            err -= err.rounded()
            lockPull = err * q.beatLock * 2.5
        }
        pulseRate = rate
        pulseAmp += (amp - pulseAmp) * min(Double(dt) * 3, 1)
        pulsePhase += Double(dt) * (rate + lockPull)
        if pulsePhase >= 1 {
            pulsePhase -= pulsePhase.rounded(.down)
            if stage.planula < 0.9 { cue(.pulse(strength: pulseAmp, held: hold > 0.3)) }
            // Sleepy: now and then a long rest before the next beat.
            if q.pause > 0.2 && random(0, 1) < Float(q.pause) * 0.5 && time > stallUntil {
                stallUntil = time + Double(random(1.2, 3.5)) * q.pause
            }
        }
        if pulsePhase < 0 { pulsePhase += 1 }
        lastContraction = contraction
        contraction = Float(Self.beatShape(pulsePhase, double: q.doublePulse) * pulseAmp * (1 - stage.planula))
        iridescence += dt * (0.12 + 0.5 * max(contraction, 0) + 0.3 * strokeLevel)
        ciliaPhase += dt * Float(0.8 + 1.6 * p.arousal) * (sleeping ? 0.2 : 1)
        spin += dt * (sleeping ? 0.01 : Float(0.04 + 0.08 * p.arousal))
    }

    /// One beat: a quick contraction and a slow relaxation with a little jelly overshoot; joyful,
    /// a second, smaller contraction rides on the relaxation (a playful double pulse).
    static func beatShape(_ x: Double, double: Double) -> Double {
        var shape: Double
        if x < 0.3 {
            let t = x / 0.3
            shape = t * t * (3 - 2 * t)
        } else {
            let t = (x - 0.3) / 0.7
            shape = (1 - t) * (1 - t) * (1 + 0.6 * t)
            // The jelly overshoots a little as it springs open, then settles.
            shape -= 0.14 * sin(.pi * min(t * 2.2, 1)) * exp(-2.5 * t)
        }
        if double > 0.01 && x > 0.42 && x < 0.68 {
            let u = (x - 0.42) / 0.26
            shape += double * 0.5 * sin(.pi * u) * sin(.pi * u)
        }
        return shape
    }

    // MARK: Forces

    /// Each contraction is a jet along the axis; a planula glides on its cilia instead.
    private func thrust(dt: Float) {
        let squeeze = max(contraction - lastContraction, 0)
        // Typed steps: as one expression this is too slow to type-check on CI's compiler.
        let jet: Float = squeeze * 0.9 * bell.R * (0.6 + 0.4 * pose.speed) * (1 + 0.6 * pose.flee)
        let glide: Float = Float(stage.planula) * 0.25 * bell.R * dt
        velocity += axis * (jet + glide)
    }

    /// A gentle pull toward its goal between pulses; resting, it sinks very slowly.
    private func intentForce(state: CreatureState) -> SIMD3<Float> {
        guard time > hesitateUntil && state.activity != .sleep else { return SIMD3<Float>(0, -0.04, 0) }
        let q = pose
        // Feelings move the goal: up when curious or alert, down and back when shy, toward the
        // glass when it attends; afraid, it flees low and far from the person.
        var goal: SIMD3<Float> = target + SIMD3<Float>(0, q.rise, q.depth)
        if q.flee > 0.05 {
            let away = SIMD3<Float>(position.x < 0 ? -1.3 : 1.3, Water.box.yLow + 0.6, Water.box.zFar + 0.3)
            let towardAway: SIMD3<Float> = (away - goal) * min(q.flee, 1)
            goal += towardAway
        }
        goal = clampToBox(goal)
        let pull: Float = 0.25 * (1 - 0.7 * hold) * q.speed
        let toward: SIMD3<Float> = (goal - position) * pull
        return toward + SIMD3<Float>(0, -0.02, 0)
    }

    /// The water, heavier while held.
    private func dragForce() -> SIMD3<Float> { -velocity * 1.4 * (1 + 2 * hold) }

    private func integrate(force: SIMD3<Float>, dt: Float) {
        velocity += force * dt
        if flinch > 0 {
            velocity += SIMD3<Float>(random(-1, 1), random(-1, 1), random(-1, 1)) * flinch * dt * 1.5
        }
        if turbulence > 0.01 {
            velocity += SIMD3<Float>(random(-1, 1), random(-1, 1), random(-1, 1)) * turbulence * dt * 6
        }
        let v = simd_length(velocity)
        if v > 2.5 { velocity *= 2.5 / v }
        position += (velocity + SIMD3<Float>(sloshVelocity.x, sloshVelocity.y, 0) * 0.8) * dt
        // Walking: carried, it sways with the steps.
        let swayStep: Float = pose.sway - swayOffset
        swayOffset = pose.sway
        position.x += swayStep
        position = clampToBox(position)
    }

    private func clampToBox(_ p: SIMD3<Float>) -> SIMD3<Float> {
        let b = Water.box
        return SIMD3<Float>(min(max(p.x, -b.x), b.x), min(max(p.y, b.yLow), b.yHigh), min(max(p.z, b.zFar), b.zNear))
    }

    // MARK: Orientation

    /// It steers by turning its bell: mostly upright, apex toward where it goes; toward the finger
    /// (and the person) when it attends; away and down when uneasy or hiding.
    private func orient(dt: Float, state: CreatureState) {
        let p = state.pressures
        let sleeping = state.activity == .sleep
        let up = SIMD3<Float>(0, 1, 0)
        let toCam = simd_normalize(camera.eye - position)
        var want = up + SIMD3<Float>(0.25 * Float(sin(time * 0.19)), 0, 0.15 * Float(sin(time * 0.13)))
        let toTarget = target - position
        if simd_length(toTarget) > bell.R * 0.6 && time > hesitateUntil && !sleeping {
            // Upward or sideways it swims apex first; downward it stays upright and sinks,
            // steering only sideways, as a medusa does.
            if toTarget.y >= 0 {
                want = up * 0.8 + simd_normalize(toTarget)
            } else {
                let flat = SIMD3<Float>(toTarget.x, 0, toTarget.z)
                want = up + (simd_length(flat) > 1e-3 ? simd_normalize(flat) * 0.5 : .zero)
            }
        }
        let fleeing = p.unease > 0.45 || state.activity == .hide || pose.flee > 0.3
        if let finger {
            let d = fingerWorld(finger) - position
            if simd_length(d) > 0.05 && !(fingerOnBody && hold > 0.2) {
                let dn = simd_normalize(d)
                want = fleeing ? up * 0.5 - dn - toCam * 0.4 : up * 0.6 + dn * 0.8 + toCam * 0.7
            }
        } else if state.activity == .hide {
            want = up * 0.6 - toCam * 0.6
        } else if state.activity == .approach || state.activity == .watch {
            want += toCam * 0.5
        }
        // The young star shows its face: a flat ephyra turns its top a little toward the person.
        want += toCam * 1.6 * Float(stage.arms * stage.arms * (1 - stage.planula))
        // A face in front of the screen: now and then it turns its bell to face the person.
        if ambient.face {
            if time > faceTurnUntil {
                faceTurning = random(0, 1) < 0.65
                faceTurnUntil = time + Double(random(2.5, 6))
            }
            if faceTurning && !fleeing { want += toCam * 0.9 }
        }
        // Body language (Expression.swift): it turns to the screen when it hears a voice, is looked
        // at or listens closely; it follows your gaze into the water; it leans with its drift
        // toward the compass and sways with your steps.
        let q = pose
        if !fleeing {
            let attend: SIMD3<Float> = toCam * (q.attend * 0.8)
            want += attend
            if let g = gazeWorld, eyeContact < 0.5 {
                let d: SIMD3<Float> = g - position
                if simd_length(d) > 0.1 { want += simd_normalize(d) * 0.45 }
            }
        }
        let lean = SIMD3<Float>(q.drift.x + q.sway * 0.8, 0, q.drift.y)
        want += lean
        if sleeping { want = up + SIMD3<Float>(0.3, 0, 0.1) + SIMD3<Float>(0.05 * Float(sin(breathPhase)), 0, 0) }
        let shrink: Float = Float(p.unease) * 0.3 + flinch * 0.6 + q.flee * 0.5
        want -= toCam * shrink
        want = simd_normalize(want)
        // Coming close, it keeps its bell three-quarter-on: steering toward the lens and turning to
        // the person may tip it only slightly toward the viewer, never point its apex at the lens.
        if !fleeing && !sleeping {
            let flatCam = SIMD3<Float>(toCam.x, 0, toCam.z)
            if simd_length(flatCam) > 1e-3 {
                let h = simd_normalize(flatCam)
                let near: Float = Form.smoothF(-1.2, 0.6, max(target.z, position.z))
                let maxTip: Float = 0.62 - 0.36 * near + 1.2 * Float(stage.arms)
                let along = simd_dot(want, h)
                let cap = sin(maxTip)
                if along > cap {
                    let pulled: SIMD3<Float> = want - h * (along - cap)
                    want = simd_normalize(pulled)
                }
            }
        }
        // Mostly upright: only fleeing turns it far from vertical.
        let limit: Float = fleeing ? 2.2 : 1.1 + 0.4 * Float(stage.arms)
        let ang = acos(min(max(simd_dot(want, up), -1), 1))
        if ang > limit {
            let side = simd_normalize(want - up * simd_dot(want, up) + SIMD3<Float>(1e-4, 0, 0))
            want = up * cos(limit) + side * sin(limit)
        }
        let rate = min(dt * (sleeping ? 0.3 : Float(0.9 + 1.4 * p.arousal)) * (1 - 0.6 * hold), 1)
        axis = simd_normalize(axis + (want - axis) * rate)
    }

    // MARK: Tentacles and oral arms

    static let segments = 26
    static let oralSegments = 20

    /// A gentle water current: a few slow swirls, so nothing hangs dead still.
    private func flow(_ p: SIMD3<Float>) -> SIMD3<Float> {
        let t = Float(time)
        let calm = SIMD3<Float>(sin(p.y * 0.8 + t * 0.21), 0.4 * sin(p.z * 0.7 + t * 0.17), sin(p.x * 0.9 + t * 0.23)) * 0.06
        // Shaken: the water swirls. Tilted: it sloshes.
        let swirl = SIMD3<Float>(sin(p.y * 2.3 + t * 3.1), sin(p.z * 2.1 + t * 2.7), sin(p.x * 2.6 + t * 3.4)) * turbulence * 0.9
        return calm + swirl + SIMD3<Float>(sloshVelocity.x, sloshVelocity.y, 0)
    }

    private func stepChains(dt: Float, state: CreatureState) {
        let p = state.pressures
        let sleeping = state.activity == .sleep
        let count = form?.tentacles ?? 8
        let q = pose
        // Only a real fright or shyness coils them; a little only shortens them.
        let coil = Form.smoothF(0.3, 0.8, q.curl)
        let feel: Float = (1 - 0.75 * q.curl) * (1 + 0.25 * q.trail)
        let wantReach = Float((sleeping ? 0.8 : max(0.25, 1 - p.unease * 0.6)) * look.tentacleGate) * feel - flinch * 0.3
        reach += (max(wantReach, 0.02) - reach) * min(dt * (wantReach < reach ? 3 : 0.6), 1)
        let b = bell
        let down = -axis
        let seg = b.R * Float(form?.tentacleLength ?? 0.2) * max(reach, 0.02) * 0.6 * Float(look.tentacles)
        if tentacles.count != count {
            tentacles = (0..<count).map { _ in Chain(anchor: position, count: Self.segments, spacing: seg) }
        }
        for k in 0..<count {
            let theta = (Float(k) + 0.5) / Float(count) * 2 * .pi
            let m = b.margin(theta)
            let anchor = b.toWorld(m)
            let out = simd_normalize(b.basis * SIMD3<Float>(cos(theta), 0, sin(theta)))
            // Tentacles fall in under the bell and stream back from its motion, not out like a cage.
            let inward: SIMD3<Float> = out * (-0.18 - 0.1 * q.curl)
            let wake: SIMD3<Float> = -velocity * 0.35
            let rest = simd_normalize(down + inward + wake)
            let center = b.toWorld(SIMD3<Float>(0, b.cut, 0))
            step(&tentacles[k], anchor: anchor, rest: rest, seg: seg, dt: dt, stiffness: 0.12 * (1 - 0.6 * coil),
                 sink: 0.35 * (1 + 0.3 * q.trail), wave: 0.05 * Float(1 + p.arousal) * (1 - 0.5 * q.trail),
                 phase: Float(k) * 1.7, collide: true, curl: coil, twist: q.spiral, center: center, out: out)
        }
        // A long curtain: about 1.5 to 2.5 bell heights.
        let oralSeg = b.R * Float(form?.oralLength ?? 1.2) * 2.3 / Float(Self.oralSegments) * max(Float(look.oralGate), 0.02)
        if oralArms.count != 4 {
            oralArms = (0..<4).map { _ in Chain(anchor: position, count: Self.oralSegments, spacing: oralSeg) }
        }
        for k in 0..<4 {
            let theta = (Float(k) + 0.5) / 4 * 2 * .pi
            let local = SIMD3<Float>(cos(theta) * b.R * 0.08, b.cut + (b.innerH - b.cut) * 0.3, sin(theta) * b.R * 0.08)
            let out = simd_normalize(b.basis * SIMD3<Float>(cos(theta), 0, sin(theta)))
            step(&oralArms[k], anchor: b.toWorld(local), rest: simd_normalize(down + out * 0.12), seg: oralSeg, dt: dt,
                 stiffness: 0.3, sink: 0.25, wave: 0.03, phase: Float(k) * 2.1, collide: false,
                 curl: coil * 0.7, twist: q.spiral * 0.8, center: b.toWorld(SIMD3<Float>(0, b.cut, 0)), out: out)
        }
    }

    /// One Verlet step: inertia, sinking against buoyancy, drag toward the water's flow, a travelling
    /// wave, a stiff root, length constraints and collision with the bell.
    private func step(_ c: inout Chain, anchor: SIMD3<Float>, rest: SIMD3<Float>, seg: Float, dt: Float,
                      stiffness: Float, sink: Float, wave: Float, phase: Float, collide: Bool,
                      curl: Float = 0, twist: Float = 0, center: SIMD3<Float>? = nil, out: SIMD3<Float>? = nil) {
        let n = c.points.count
        c.points[0] = anchor
        let t = Float(time)
        // Body language: afraid, the tips curl in under the bell; playful, they turn in spirals.
        let tangent: SIMD3<Float> = out.map { simd_cross(axis, $0) } ?? .zero
        for i in 1..<n {
            let fi = Float(i) / Float(n)
            let v = (c.points[i] - c.previous[i]) / dt
            c.previous[i] = c.points[i]
            let w = sin(t * 1.1 - fi * 5 + phase) * fi * wave
            let side = SIMD3<Float>(cos(phase), 0, sin(phase))
            let drift: SIMD3<Float> = (flow(c.points[i]) - v) * 2.6
            var a: SIMD3<Float> = SIMD3<Float>(0, -sink, 0) + drift + side * (w * 20)
            if curl > 0.01, let center, let out {
                // Coiled up under the bell: each point is drawn toward a small helix hanging just
                // below the margin's centre, tighter toward the tip.
                let turn: Float = fi * 9 + phase
                let ring: SIMD3<Float> = out * cos(turn) + tangent * sin(turn)
                let radius: Float = bell.R * 0.32 * (1 - 0.6 * fi)
                let drop: Float = bell.R * 0.15 + seg * Float(i) * 0.12
                let coil: SIMD3<Float> = center - axis * drop + ring * radius
                let hook: SIMD3<Float> = coil - c.points[i]
                a += hook * (curl * 14 * min(fi * 3, 1))
            }
            if twist > 0.01, let out {
                let ph: Float = t * 2.4 - fi * 7 + phase
                let helix: SIMD3<Float> = tangent * sin(ph) + out * (cos(ph) * 0.6)
                a += helix * (twist * 1.6 * fi)
            }
            c.points[i] += v * dt * 0.985 + a * dt * dt
        }
        for i in 1..<5 {
            let w = stiffness * Float(5 - i) / 4
            let r = anchor + rest * seg * Float(i)
            c.points[i] += (r - c.points[i]) * w
        }
        let b = bell
        for _ in 0..<5 {
            c.points[0] = anchor
            for i in 1..<n {
                let d = c.points[i] - c.points[i - 1]
                let l = max(simd_length(d), 1e-5)
                let corr = d * ((l - seg) / l)
                if i == 1 {
                    c.points[i] -= corr
                } else {
                    c.points[i - 1] += corr * 0.5
                    c.points[i] -= corr * 0.5
                }
            }
            // Collision: keep marginal tentacles out of the bell's dome. Oral arms hang from inside it.
            guard collide else { continue }
            for i in 2..<n {
                var o = b.toObject(c.points[i])
                guard o.y > b.cut else { continue }
                let e = SIMD3<Float>(o.x / (b.R * 1.04), o.y / (b.H * 1.04), o.z / (b.R * 1.04))
                let d = simd_length(e)
                if d < 1 && d > 1e-4 {
                    o /= d
                    c.points[i] = b.toWorld(o)
                }
            }
        }
    }

    private func wanders(_ a: Activity) -> Bool {
        switch a {
        case .drift, .explore, .gather, .play: true
        default: false
        }
    }

    /// Targets in the water, in world units.
    private func pickTarget(for activity: Activity, state: CreatureState) {
        let p = position
        func world(_ x: Float, _ y: Float, _ z: Float) -> SIMD3<Float> { clampToBox(SIMD3<Float>(x, y, z)) }
        switch activity {
        case .sleep:
            if let nest = state.traces.last(where: { $0.kind == .nest }) {
                let nx = (Float(nest.x) - 0.5) * 3.6, nz = -3.5 + Float(nest.y) * 4.5
                target = world(nx, -2.6, nz)
            } else {
                target = world(min(max(p.x, -0.8), 0.8), -2.6, p.z)
            }
            dwellUntil = .infinity
        case .drift:
            target = world(p.x + random(-0.4, 0.4), p.y + random(-0.3, 0.3), p.z + random(-0.3, 0.3))
            dwellUntil = time + Double(random(2, 6))
        case .explore:
            target = world(random(-1.3, 1.3), random(-2.2, 2.4), random(-1.8, 0.8))
            dwellUntil = time + Double(random(2.5, 7))
        case .approach:
            target = world(0, -0.6, 0.9)
            dwellUntil = .infinity
        case .watch:
            target = world(p.x * 0.6, max(p.y, -1), 0.4)
            dwellUntil = .infinity
        case .hide:
            target = world(p.x < 0 ? -1.4 : 1.4, -2.8, -1.9)
            dwellUntil = .infinity
        case .play:
            target = world(random(-1.2, 1.2), random(-1.8, 2), random(-1, 0.8))
            dwellUntil = time + Double(random(0.6, 1.6))
        case .gather:
            target = world(random(-1.3, 1.3), random(-2.8, -1.6), random(-1.6, 0.6))
            dwellUntil = time + Double(random(3, 8))
        case .build:
            target = world(p.x, min(p.y, -1.8), p.z)
            dwellUntil = .infinity
        }
    }
}
