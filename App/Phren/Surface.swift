import Foundation
import simd

/// The water's surface far above: a small wave simulation (a damped wave equation on a 64x64
/// grid, wrapping at the edges). The creature's pulses, touches, sound and a shaken phone drop
/// ripples into it; the shaders read its heights for caustics on the seabed, the light shafts,
/// and the glinting underside of the surface. A view of the moment, never creature state.
struct WaterSurface {
    static let n = 64
    /// World extent covered by the grid, in x and z, and its origin.
    static let size: Float = 16
    static let origin = SIMD2<Float>(-8, -11)
    /// Height of the surface in world units.
    static let y: Float = 4.2

    private(set) var height: [Float]
    private var previous: [Float]
    private var accumulator: Float = 0

    init() {
        height = Array(repeating: 0, count: Self.n * Self.n)
        previous = height
    }

    /// Drops a ripple at world (x, z).
    mutating func drop(x: Float, z: Float, amount: Float, radius: Float = 0.6) {
        let n = Self.n
        let cell = Self.size / Float(n)
        let cx = (x - Self.origin.x) / cell, cz = (z - Self.origin.y) / cell
        let r = max(radius / cell, 1)
        let reach = Int(r * 2) + 1
        for dz in -reach...reach {
            for dx in -reach...reach {
                let gx = Int(cx.rounded()) + dx, gz = Int(cz.rounded()) + dz
                let fx = Float(gx) - cx, fz = Float(gz) - cz
                let w = exp(-(fx * fx + fz * fz) / (r * r))
                let i = ((gz % n) + n) % n * n + ((gx % n) + n) % n
                height[i] -= amount * w
            }
        }
    }

    /// Advances the waves in fixed steps of 1/60 s.
    mutating func step(dt: Float) {
        accumulator = min(accumulator + dt, 0.1)
        let n = Self.n
        while accumulator >= 1.0 / 60 {
            accumulator -= 1.0 / 60
            // Each new height needs only the previous one at the same cell, so it is written in
            // place over `previous`, and the two arrays swap. Nothing is allocated.
            for z in 0..<n {
                let zu = ((z + n - 1) % n) * n, zd = ((z + 1) % n) * n, row = z * n
                for x in 0..<n {
                    let xl = (x + n - 1) % n, xr = (x + 1) % n
                    let c = height[row + x]
                    let sum = height[row + xl] + height[row + xr] + height[zu + x] + height[zd + x]
                    let lap = sum - 4 * c
                    previous[row + x] = (2 * c - previous[row + x] + 0.28 * lap) * 0.988
                }
            }
            swap(&height, &previous)
        }
    }
}
