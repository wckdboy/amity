import Foundation
import PhrenCore
import simd

/// One ribbon vertex: the centre of the strand, its half-width as a side vector (the vertex shader
/// widens it to at least a pixel and fades it by coverage, so thin strands never break into
/// dashes), and how to shade it. Must match `RibbonVertex` in Renderer.metal.
struct RibbonVertex {
    var center: SIMD4<Float>   // xyz, across (-1 or 1)
    var side: SIMD4<Float>     // half-width vector, 0
    var data: SIMD4<Float>     // along (0..1), kind (0 tentacle, 1 oral arm, 2 flora), id, alpha
    var color: SIMD4<Float>    // rgb, glow
}

/// A point of light in the water: flora tips, plankton, spores.
struct GlowPoint {
    var position: SIMD3<Float>
    var color: SIMD3<Float>
    var size: Float
}

/// Water movement the flora and snow feel: the jet wake behind the bell after each pulse, and a
/// vortex where a finger touched. `snowFlow` in Renderer.metal is the same field.
struct Flow {
    var wake: Float = 0
    /// The direction the wake flows (from the bell, away from its apex).
    var wakeAxis = SIMD3<Float>(0, -1, 0)
    var origin = SIMD3<Float>()
    var radius: Float = 1
    var vortex: Float = 0
    var vortexAt = SIMD3<Float>()
    var viewAxis = SIMD3<Float>(0, 0, -1)

    func offset(_ p: SIMD3<Float>) -> SIMD3<Float> {
        let rel = p - origin
        let along = simd_dot(rel, wakeAxis)
        let across = rel - wakeAxis * along
        let r = radius * 1.4
        let side = exp(-simd_dot(across, across) / (r * r))
        let ahead = min(max((along + radius * 0.2) / (radius * 1.2), 0), 1)
        let fade = exp(-max(along, 0) / (radius * 5))
        var d = wakeAxis * (wake * side * ahead * fade * radius * 0.8)
        let rv = p - vortexAt
        let swirl = simd_cross(viewAxis, rv) * (vortex * exp(-simd_dot(rv, rv) / 0.8))
        d += swirl * 0.8
        return d
    }
}

/// Writes camera-facing ribbons into a vertex and index buffer, so every strand of the frame goes
/// out in one indexed draw.
struct RibbonWriter {
    let vertices: UnsafeMutablePointer<RibbonVertex>
    let vertexCapacity: Int
    let indices: UnsafeMutablePointer<UInt32>
    let indexCapacity: Int
    let eye: SIMD3<Float>
    private(set) var vertexCount = 0
    private(set) var indexCount = 0

    init(vertices: UnsafeMutablePointer<RibbonVertex>, vertexCapacity: Int, indices: UnsafeMutablePointer<UInt32>,
         indexCapacity: Int, eye: SIMD3<Float>) {
        self.vertices = vertices
        self.vertexCapacity = vertexCapacity
        self.indices = indices
        self.indexCapacity = indexCapacity
        self.eye = eye
    }

    /// A strand through `pts`. `width(f)` is the half-width at fraction `f`; `ruffle(f, i)` pushes
    /// each edge out a little (frills).
    mutating func strand(_ pts: ArraySlice<SIMD3<Float>>, kind: Float, id: Float, color: SIMD4<Float>, alpha: Float,
                         width: (Float) -> Float, ruffle: (Float, Int) -> (Float, Float) = { _, _ in (0, 0) }) {
        let count = pts.count
        guard count > 1, vertexCount + count * 2 <= vertexCapacity, indexCount + (count - 1) * 6 <= indexCapacity else { return }
        let base = vertexCount
        let start = pts.startIndex
        for i in 0..<count {
            let p = pts[start + i]
            let a = pts[start + max(i - 1, 0)], b = pts[start + min(i + 1, count - 1)]
            let tangent = simd_normalize(b - a + SIMD3<Float>(0, 1e-6, 0))
            var side = simd_cross(tangent, simd_normalize(eye - p))
            let l = simd_length(side)
            side = l > 1e-5 ? side / l : SIMD3<Float>(1, 0, 0)
            let f = Float(i) / Float(count - 1)
            let w = width(f)
            let (rl, rr) = ruffle(f, i)
            let data = SIMD4<Float>(f, kind, id, alpha)
            // The ruffle shifts the edges unevenly, so the centre moves with it.
            let shift = (rl - rr) * 0.5
            let half = w + (rl + rr) * 0.5
            vertices[vertexCount] = RibbonVertex(center: (p + side * shift).w(-1), side: (side * half).w(0), data: data, color: color)
            vertices[vertexCount + 1] = RibbonVertex(center: (p + side * shift).w(1), side: (side * half).w(0), data: data, color: color)
            vertexCount += 2
        }
        for i in 0..<count - 1 {
            let a = UInt32(base + i * 2), b = a + 1, c = a + 2, d = a + 3
            indices[indexCount] = a; indices[indexCount + 1] = b; indices[indexCount + 2] = c
            indices[indexCount + 3] = b; indices[indexCount + 4] = d; indices[indexCount + 5] = c
            indexCount += 6
        }
    }
}

/// The flora of its world, drawn from `PhrenCore.World`: six patches on the seabed and in the
/// water column, sized and lit by biomass, thinned by grazing, sprouting gardens on the traces it
/// left where the ground is good, and retreating into spores in a long winter.
enum Flora {
    /// Base colours per kind, linear.
    static func color(_ kind: PhrenCore.World.Flora) -> SIMD3<Float> {
        switch kind {
        case .algae: SIMD3<Float>(0.2, 0.9, 0.5)
        case .moss: SIMD3<Float>(0.55, 0.95, 0.25)
        case .plankton: SIMD3<Float>(0.3, 0.8, 1.0)
        case .reef: SIMD3<Float>(1.0, 0.42, 0.3)
        case .bloom: SIMD3<Float>(1.0, 0.3, 0.7)
        case .lace: SIMD3<Float>(0.7, 0.68, 1.0)
        }
    }

    static func hash(_ a: Int, _ b: Int, _ c: Int = 0) -> Float {
        var x = UInt32(truncatingIfNeeded: a &* 73_856_093 ^ b &* 19_349_663 ^ c &* 83_492_791)
        x ^= x >> 13; x &*= 0x5BD1_E995; x ^= x >> 15
        return Float(x % 10_000) / 10_000
    }

    /// Writes every patch's strands, and appends its points of light to `glow`.
    static func build(world: PhrenCore.World, traces: [Trace], time: Double, slosh: SIMD2<Float>, turbulence: Float, flow: Flow,
                      tint: SIMD3<Float>, writer: inout RibbonWriter, glow: inout [GlowPoint], scratch: inout [SIMD3<Float>]) {
        let t = Float(time)
        let winter = Float(world.winter)
        for (pi, patch) in world.patches.enumerated() {
            let base = Water.floor(x: patch.x, y: patch.y)
            let biomass = Float(patch.biomass), grazed = Float(patch.pressure), ground = Float(patch.substrate)
            let col = color(patch.kind) * 0.75 + tint * 0.25
            let light = (0.12 + 0.9 * biomass) * (1 - 0.6 * winter)
            if patch.kind == .plankton {
                let n = Int(6 + 46 * biomass * (1 - 0.5 * grazed))
                for j in 0..<n {
                    let h = hash(pi, j, 7)
                    let fj = Float(j)
                    let dx: Float = (hash(pi, j, 1) - 0.5) * 1.3 + sin(t * 0.13 + fj) * 0.15
                    let dy: Float = 0.25 + h * 3.2 + sin(t * 0.21 + fj * 1.7) * 0.1
                    let dz: Float = (hash(pi, j, 2) - 0.5) * 1.3 + slosh.x * 0.2
                    let p: SIMD3<Float> = base + SIMD3<Float>(dx, dy, dz)
                    let twinkle: Float = 0.5 + 0.5 * sin(t * 1.3 + fj)
                    let lit: SIMD3<Float> = col * (light * twinkle)
                    let moved: SIMD3<Float> = p + flow.offset(p)
                    glow.append(GlowPoint(position: moved, color: lit, size: 0.012 + 0.012 * h))
                }
            } else {
                strands(kind: patch.kind, patch: pi, at: base, radius: 0.18 + 0.32 * biomass, biomass: biomass, grazed: grazed,
                        ground: ground, scale: 1, color: col, light: light, t: t, slosh: slosh, turbulence: turbulence, flow: flow,
                        writer: &writer, glow: &glow, scratch: &scratch)
            }
            // Winter: spores resting on the sand.
            if winter > 0.05 {
                for j in 0..<Int(4 + 14 * winter) {
                    let p = base + SIMD3<Float>((hash(pi, j, 3) - 0.5) * 0.8, 0.02 + hash(pi, j, 4) * 0.06, (hash(pi, j, 5) - 0.5) * 0.8)
                    glow.append(GlowPoint(position: p, color: col * 0.12 * winter, size: 0.01))
                }
            }
            // Gardens: traces near a patch with good ground grow small plants of its kind.
            guard ground > 0.05, patch.kind != .plankton else { continue }
            for (ti, trace) in traces.enumerated() {
                let dx = trace.x - patch.x, dy = trace.y - patch.y
                guard dx * dx + dy * dy < 0.22 * 0.22 else { continue }
                strands(kind: patch.kind, patch: pi * 31 + ti + 100, at: Water.floor(x: trace.x, y: trace.y), radius: 0.12,
                        biomass: ground * (0.4 + 0.6 * biomass), grazed: grazed * 0.5, ground: 0, scale: 0.45 + 0.4 * ground,
                        color: col, light: light * (0.6 + 0.6 * ground), t: t, slosh: slosh, turbulence: turbulence, flow: flow,
                        writer: &writer, glow: &glow, scratch: &scratch)
            }
        }
    }

    private static func strands(kind: PhrenCore.World.Flora, patch pi: Int, at base: SIMD3<Float>, radius: Float, biomass: Float,
                                grazed: Float, ground: Float, scale: Float, color: SIMD3<Float>, light: Float, t: Float,
                                slosh: SIMD2<Float>, turbulence: Float, flow: Flow, writer: inout RibbonWriter, glow: inout [GlowPoint],
                                scratch: inout [SIMD3<Float>]) {
        let (baseCount, height, width): (Float, Float, Float) = switch kind {
        case .algae: (14, 1.7, 0.03)
        case .moss: (24, 0.2, 0.024)
        case .reef: (7, 0.6, 0.034)
        case .bloom: (12, 0.38, 0.03)
        case .lace: (18, 0.85, 0.011)
        case .plankton: (0, 0, 0)
        }
        // Grazed patches are thinner and shorter; good ground thickens them.
        let n = max(Int(baseCount * (0.2 + 0.8 * biomass) * (1 - 0.6 * grazed) + ground * 4), biomass > 0.06 ? 2 : 1)
        let hScale = height * (0.25 + 0.75 * biomass) * (1 - 0.35 * grazed) * scale
        let fan = hash(pi, 0, 9) * 6.283
        let colour = color.w(light)
        for j in 0..<n {
            let r = radius * hash(pi, j, 1).squareRoot()
            let a = hash(pi, j, 2) * 6.283
            let root = base + SIMD3<Float>(cos(a) * r, 0, sin(a) * r)
            let h = hScale * (0.6 + 0.4 * hash(pi, j, 3))
            let phase = hash(pi, j, 4) * 6.283
            let stiff: Float = kind == .reef ? 0.25 : 1
            scratch.removeAll(keepingCapacity: true)
            let steps = kind == .moss ? 5 : 9
            for k in 0..<steps {
                let f = Float(k) / Float(steps - 1)
                var p = root
                switch kind {
                case .bloom:
                    // Petals: out and up, then curling over.
                    let out = h * 0.9 * f
                    p += SIMD3<Float>(cos(a + phase * 0.1) * out, h * sin(f * 2.4), sin(a + phase * 0.1) * out)
                case .lace:
                    // A fan in one plane.
                    let ang = (Float(j) / Float(max(n - 1, 1)) - 0.5) * 1.8
                    p += SIMD3<Float>(cos(fan) * sin(ang) * h * f, cos(ang) * h * f, sin(fan) * sin(ang) * h * f)
                default:
                    p.y += h * f
                    p.x += cos(a) * h * 0.15 * f * f
                    p.z += sin(a) * h * 0.15 * f * f
                }
                let sway = sin(t * 0.7 + phase + f * 2.5) * 0.1 * f * h * stiff
                p.x += sway + slosh.x * f * 0.5 * stiff + sin(t * 3 + phase + f * 4) * turbulence * 0.15 * f
                p += flow.offset(p) * f * stiff
                p.z += cos(t * 0.5 + phase) * 0.05 * f * h * stiff
                scratch.append(p)
            }
            writer.strand(scratch[...], kind: 2, id: Float(pi * 64 + j), color: colour, alpha: 1,
                          width: { f in width * (1 - 0.65 * f) * (0.6 + 0.4 * biomass) })
            if kind == .reef, scratch.count > 6 {
                // Two short branches.
                for (bi, at) in [3, 5].enumerated() {
                    let from = scratch[at]
                    let dir = SIMD3<Float>(cos(a + Float(bi) * 2.2), 1.1, sin(a + Float(bi) * 2.2))
                    let first = scratch.count
                    for k in 0..<4 { scratch.append(from + dir * (h * 0.13 * Float(k))) }
                    writer.strand(scratch[first...], kind: 2, id: Float(pi * 64 + j), color: colour, alpha: 1,
                                  width: { f in width * 0.6 * (1 - 0.6 * f) })
                    glow.append(GlowPoint(position: scratch[first + 3], color: color * light * 0.8, size: 0.018))
                    scratch.removeLast(4)
                }
            }
            if kind != .lace, let tip = scratch.last {
                glow.append(GlowPoint(position: tip, color: color * light * (kind == .moss ? 0.5 : 0.8), size: kind == .moss ? 0.012 : 0.02))
            }
        }
    }
}
