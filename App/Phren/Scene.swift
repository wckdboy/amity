import CoreGraphics
import Foundation
import PhrenCore
import simd

// Shared by the app and the `App/Snapshot` harness: the camera, the per-frame uniforms the
// shaders read, and small math helpers. No UIKit or AppKit here.

/// World units: the water is about 9 units tall at the creature's depth; y is up, the camera
/// looks down -z. The creature swims in a box around the origin; the seabed lies below.
enum Water {
    static let seabedY: Float = -4.2
    static let box = (x: Float(1.5), yLow: Float(-3.3), yHigh: Float(2.8), zNear: Float(1.0), zFar: Float(-3.2))

    /// A point on the seabed for a scene position (0...1), as traces and flora patches give them.
    static func floor(x: Double, y: Double) -> SIMD3<Float> {
        SIMD3<Float>((Float(x) - 0.5) * 3.6, seabedY, -3.5 + Float(y) * 4.5)
    }
    /// Adult bell radius per unit of `Form.radiusScale`.
    static let sizeUnit: Float = 4.4
}

/// A perspective camera with a slow drift. `tilt` (from the phone's gravity, later) shifts it for
/// parallax; `framing` moves it in toward the creature (the harness uses it for close-ups).
struct Camera: Sendable {
    var eye: SIMD3<Float>
    var target: SIMD3<Float>
    var fovY: Float
    var aspect: Float
    var view: simd_float4x4
    var proj: simd_float4x4
    var viewProj: simd_float4x4
    var invViewProj: simd_float4x4

    init(aspect: Float, time: Double, tilt: CGVector, framing: Float, focus: SIMD3<Float>, focusSize: Float = 1,
         closeness: Float = 0.5) {
        // A nature documentary: a slow orbit and dolly, never still, never fast; the eye a little
        // below the creature and nearly level, so the bell reads in three-quarter view; the frame
        // composed with the bell high and the curtain below. As the creature comes toward the
        // lens the camera swings aside, so an approach is seen from the side, not head-on.
        let t = Float(time)
        let toward = min(max((focus.z + 1.0) / 2.0, 0), 1)
        let orbit = 0.22 * sin(t * 0.021) + 0.1 * sin(t * 0.0071 + 1.7) + 0.55 * toward * (focus.x >= 0 ? -1 : 1)
        // Portrait: an intimate shot, sized to the creature, so a young one is as present as an
        // elder: about eight bell radii away, the bell a little over half the frame's width and
        // its curtain hanging into the lower third. Never nearer than the spring lag of the rig
        // allows (a dart can't take it out of frame), never farther than the old wide shot.
        let k = max(focusSize, 0.35)
        let push = Self.pushIn(t) * (0.3 + 0.7 * closeness)
        let near = 8.5 * k * (1 - 0.2 * push) * (1 - 0.1 * toward)
        let dolly = min(max(near, 3.6), 10.4) + 0.35 * sin(t * 0.017 + 0.6)
        let lift = 0.15 * sin(t * 0.013 + 2.1)
        let parallax = SIMD3<Float>(Float(tilt.dx) * 0.9, Float(-tilt.dy) * 0.7, 0)
        // Look a little below the bell so the curtain is in frame, leaning a touch toward the
        // middle of its world, so the seabed's light is still there when it swims low.
        let world = SIMD3<Float>(0, -1.4, -1.2)
        let subject = focus - SIMD3<Float>(0, 1.0 * k, 0)
        let wideTarget = subject + (world - subject) * 0.12
        let wideEye = wideTarget + SIMD3<Float>(sin(orbit) * dolly, -0.3 * k + lift, cos(orbit) * dolly) + parallax
        let closeOrbit = orbit * 0.6 + 0.35
        let closeEye = focus + SIMD3<Float>(sin(closeOrbit) * 4.2, 0.25 + lift, cos(closeOrbit) * 4.2) * k + parallax * 0.4
        let closeTarget = focus + SIMD3<Float>(0, -0.45, 0) * k
        eye = wideEye + (closeEye - wideEye) * framing
        target = wideTarget + (closeTarget - wideTarget) * framing
        fovY = 48 * .pi / 180
        self.aspect = aspect
        view = Self.lookAt(eye: eye, target: target, up: SIMD3<Float>(0, 1, 0))
        proj = Self.perspective(fovY: fovY, aspect: aspect, near: 0.1, far: 60)
        viewProj = proj * view
        invViewProj = viewProj.inverse
    }

    /// How far the camera may lean in: far when it is calm (low arousal and unease) or engaged
    /// (curious), little when it is agitated. Pressures change over minutes, so this never jerks.
    static func closeness(_ p: Pressures) -> Float {
        let calm = 1 - max(p.arousal, p.unease)
        return Float(min(max(max(calm, p.curiosity), 0), 1))
    }

    /// Now and then, a slow push in: 0 most of the time, easing up to 1 and back over half a
    /// minute or so, a few times an hour, never on a beat. Two incommensurate slow waves; only
    /// where both are high does the camera lean in.
    static func pushIn(_ t: Float) -> Float {
        let s = 0.5 * (sin(t * 0.029 + 0.4) + sin(t * 0.0113 + 2.2))
        let x = min(max((s - 0.3) / 0.6, 0), 1)
        return x * x * (3 - 2 * x)
    }

    /// A camera given by its matrices: in the room, ARKit's projection, and its view with the
    /// creature's anchor and scale folded in, so everything else keeps working in body units.
    init(view: simd_float4x4, proj: simd_float4x4, aspect: Float) {
        self.view = view
        self.proj = proj
        viewProj = proj * view
        invViewProj = viewProj.inverse
        let inv = view.inverse
        let e = inv.columns.3
        eye = SIMD3<Float>(e.x, e.y, e.z) / max(e.w, 1e-6)
        let f = inv.columns.2
        let forward = -simd_normalize(SIMD3<Float>(f.x, f.y, f.z))
        target = eye + forward
        fovY = 2 * atan(1 / max(proj.columns.1.y, 1e-4))
        self.aspect = aspect
    }

    /// A ray through a scene point (0...1, y down).
    func ray(_ p: CGPoint) -> (origin: SIMD3<Float>, dir: SIMD3<Float>) {
        let x = Float(p.x) * 2 - 1, y = 1 - Float(p.y) * 2
        let a = invViewProj * SIMD4<Float>(x, y, 0, 1)
        let b = invViewProj * SIMD4<Float>(x, y, 1, 1)
        let pa = SIMD3<Float>(a.x, a.y, a.z) / a.w
        let pb = SIMD3<Float>(b.x, b.y, b.z) / b.w
        return (pa, simd_normalize(pb - pa))
    }

    static func lookAt(eye: SIMD3<Float>, target: SIMD3<Float>, up: SIMD3<Float>) -> simd_float4x4 {
        let f = simd_normalize(target - eye)
        let s = simd_normalize(simd_cross(f, up))
        let u = simd_cross(s, f)
        return simd_float4x4(columns: (
            SIMD4<Float>(s.x, u.x, -f.x, 0),
            SIMD4<Float>(s.y, u.y, -f.y, 0),
            SIMD4<Float>(s.z, u.z, -f.z, 0),
            SIMD4<Float>(-simd_dot(s, eye), -simd_dot(u, eye), simd_dot(f, eye), 1)))
    }

    /// Right-handed perspective with Metal's 0...1 depth.
    static func perspective(fovY: Float, aspect: Float, near: Float, far: Float) -> simd_float4x4 {
        let y = 1 / tan(fovY / 2), x = y / aspect
        let z = far / (near - far)
        return simd_float4x4(columns: (
            SIMD4<Float>(x, 0, 0, 0),
            SIMD4<Float>(0, y, 0, 0),
            SIMD4<Float>(0, 0, z, -1),
            SIMD4<Float>(0, 0, z * near, 0)))
    }
}

/// Everything the shaders read once per frame. Only 4x4 matrices and 4-vectors, so the layout is
/// identical to `struct Uniforms` in `Renderer.metal`; keep the two in the same order.
struct FrameUniforms {
    var viewProj = matrix_identity_float4x4
    var invViewProj = matrix_identity_float4x4
    var view = matrix_identity_float4x4
    /// Bell object space (apex along +y, origin at the bell's ellipsoid centre) to world.
    var bellModel = matrix_identity_float4x4
    var camPos = SIMD4<Float>()      // xyz, time
    var screen = SIMD4<Float>()      // render width, height, 1/width, 1/height
    var lightDir = SIMD4<Float>()    // toward the light, intensity
    var fog = SIMD4<Float>()         // rgb, density
    var waterTop = SIMD4<Float>()
    var waterBottom = SIMD4<Float>()
    var hue0 = SIMD4<Float>()
    var hue1 = SIMD4<Float>()
    var hue2 = SIMD4<Float>()
    var bellA = SIMD4<Float>()       // R, H, cut, phiMax (outer)
    var bellB = SIMD4<Float>()       // innerR, innerH, phiMax (inner), jiggle
    var bellC = SIMD4<Float>()       // contraction, arms, web, scallops
    var bellD = SIMD4<Float>()       // scallop depth, canals, branched, canal level
    var bellE = SIMD4<Float>()       // margin level, gonad level, gonad shape, gonad size
    var mood = SIMD4<Float>()        // iridescence, light, valence, unease
    var mood2 = SIMD4<Float>()       // scatter, sleeping, night, flinch
    var mood3 = SIMD4<Float>()       // warmth, arousal, curiosity, glow
    var mood4 = SIMD4<Float>()       // milk, patina, planula weight, cilia phase
    var burst = SIMD4<Float>()       // burst point in bell object space, age
    var touch = SIMD4<Float>()       // burst strength, warm, stroke position (0 apex..1 margin), stroke level
    var touch2 = SIMD4<Float>()      // stroke phase, hold, maturity, squash
    var planula = SIMD4<Float>()     // half-length, radius, spin, 0
    var dof = SIMD4<Float>()         // focus distance, in-focus range, max blur, 0
    var post = SIMD4<Float>()        // bloom strength, exposure, grain, vignette
    var seabed = SIMD4<Float>()      // y, caustic strength, render scale, ripple (water ripple + loudness)
    var worldA = SIMD4<Float>()      // clarity, nutrients, light, season
    var worldB = SIMD4<Float>()      // winter, ripple, 0, 0
    var look = SIMD4<Float>()        // pigment, iridescence, softness, gonad lobes
    var slosh = SIMD4<Float>()       // water offset x, y, turbulence, loudness
    var creatureLight = SIMD4<Float>()  // world xyz, intensity
    var creatureColor = SIMD4<Float>()  // rgb, range
    /// The six flora patches' own glow as small lights: xyz, intensity; then rgb, range.
    var floraLights = FrameUniforms.six
    var floraColors = FrameUniforms.six
    var flow = SIMD4<Float>()        // wake strength, vortex strength, vortex age, drift
    var wakeAxis = SIMD4<Float>()    // direction the wake flows (behind the bell), bell radius
    var vortex = SIMD4<Float>()      // world xyz of the last touch, 0
    var surface = SIMD4<Float>()     // surface y, grid origin x, origin z, grid size
    var daylight = SIMD4<Float>()    // light, dark, 0, 0
    /// The creature's palette (`Palette`): milky lantern glow of the bell, its hot rim, the
    /// oral-arm curtain, the tentacles; all linear rgb, w unused.
    var bellGlow = SIMD4<Float>()
    var rimColor = SIMD4<Float>()
    var armGlow = SIMD4<Float>()
    var threadColor = SIMD4<Float>()

    typealias Six = (SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>, SIMD4<Float>)
    static let six: Six = (SIMD4<Float>(), SIMD4<Float>(), SIMD4<Float>(), SIMD4<Float>(), SIMD4<Float>(), SIMD4<Float>())
}

enum Color3 {
    /// HSB to RGB.
    static func rgb(_ h: Double, _ s: Double, _ v: Double) -> SIMD3<Float> {
        let h6 = (h - h.rounded(.down)) * 6
        let i = Int(h6) % 6
        let f = h6 - Double(Int(h6))
        let p = v * (1 - s), q = v * (1 - s * f), t = v * (1 - s * (1 - f))
        let (r, g, b): (Double, Double, Double) =
            switch i {
            case 0: (v, t, p)
            case 1: (q, v, p)
            case 2: (p, v, t)
            case 3: (p, q, v)
            case 4: (t, p, v)
            default: (v, p, q)
            }
        return SIMD3<Float>(Float(r), Float(g), Float(b))
    }

    /// HSB (as sRGB) to linear RGB, for lighting in HDR.
    static func linear(_ h: Double, _ s: Double, _ v: Double) -> SIMD3<Float> {
        let c = rgb(h, s, v)
        return SIMD3<Float>(pow(c.x, 2.2), pow(c.y, 2.2), pow(c.z, 2.2))
    }
}

extension SIMD3 where Scalar == Float {
    var xyz1: SIMD4<Float> { SIMD4<Float>(x, y, z, 1) }
    func w(_ w: Float) -> SIMD4<Float> { SIMD4<Float>(x, y, z, w) }
}

/// The look of the creature in the owner's reference: a milky bell glowing from inside like a lit
/// lantern, a hot saturated rim, a luminous oral-arm curtain, coloured glowing tentacles, all in
/// deep blue water. Colours come from the genome's hues, read inside that language: the first
/// hue at full saturation for the rim and threads, a pale wash of the second for the bell's glow.
struct Palette: Sendable {
    var bellGlow: SIMD3<Float>
    var rim: SIMD3<Float>
    var arm: SIMD3<Float>
    var thread: SIMD3<Float>
    /// The water: bright blue under the surface, near-black blue at depth.
    var waterTop: SIMD3<Float>
    var waterBottom: SIMD3<Float>

    init(hues: [Double], saturation: Double, dim: Double) {
        let h0 = hues.first ?? 0.9
        let h1 = hues.count > 1 ? hues[1] : h0 + 0.08
        rim = Color3.linear(h0, 0.92, 1)
        thread = Color3.linear(h0 + 0.015, 0.88, 1)
        let wash = Color3.linear(h1, 0.45 + 0.2 * saturation, 1)
        bellGlow = SIMD3<Float>(repeating: 1) * 0.55 + wash * 0.45
        arm = rim * 0.72 + bellGlow * 0.28
        // The sea stays blue whatever the creature; its second hue only tints it a little.
        let sea = Color3.linear(0.6, 0.97, 1)
        let tint = Color3.linear(h1, 0.8, 1)
        let water = sea * 0.95 + tint * 0.05
        waterTop = water * Float(0.1 * dim)
        waterBottom = water * Float(0.0035 * dim)
    }
}
