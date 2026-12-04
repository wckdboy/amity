import Foundation
import simd

/// Static meshes, generated once. Vertices are plain `SIMD4<Float>` arrays read by `vertex_id`, so
/// no vertex descriptors are needed and the layout is the same in Swift and Metal.
enum Meshes {
    /// The bell as parameters, deformed on the GPU each frame (`bellPoint` in `Renderer.metal`).
    /// Each vertex is (theta, s, side, rim): angle round the axis; position down the profile (0 apex,
    /// 1 margin); 0 outer surface, 1 inner; rim rows join the two at the margin. Rows run outer
    /// apex to margin, round the rim, then inner margin to apex, so one winding faces out everywhere.
    static func bell(segments: Int = 192, outerRows: Int = 44, rimRows: Int = 4, innerRows: Int = 34)
        -> (vertices: [SIMD4<Float>], indices: [UInt32]) {
        var rows: [(s: Float, side: Float, rim: Float)] = []
        // Denser toward the margin, where the shape and light change fastest.
        for i in 0...outerRows {
            let x = Float(i) / Float(outerRows)
            rows.append((sin(x * .pi / 2), 0, 0))
        }
        for j in 1...rimRows {
            rows.append((1, Float(j) / Float(rimRows), 1))
        }
        for i in stride(from: innerRows - 1, through: 0, by: -1) {
            let x = Float(i) / Float(innerRows)
            rows.append((sin(x * .pi / 2), 1, 0))
        }
        let cols = segments + 1
        var vertices: [SIMD4<Float>] = []
        vertices.reserveCapacity(rows.count * cols)
        for r in rows {
            for j in 0..<cols {
                let theta = Float(j) / Float(segments) * 2 * .pi
                vertices.append(SIMD4<Float>(theta, r.s, r.side, r.rim))
            }
        }
        var indices: [UInt32] = []
        indices.reserveCapacity((rows.count - 1) * segments * 6)
        for i in 0..<rows.count - 1 {
            for j in 0..<segments {
                let a = UInt32(i * cols + j), b = UInt32(i * cols + j + 1)
                let c = UInt32((i + 1) * cols + j), d = UInt32((i + 1) * cols + j + 1)
                indices += [a, b, c, b, d, c]
            }
        }
        return (vertices, indices)
    }

    /// A unit sphere: interleaved (position, normal) as two float4 per vertex.
    static func sphere(lat: Int = 24, lon: Int = 40) -> (vertices: [SIMD4<Float>], indices: [UInt32]) {
        var v: [SIMD4<Float>] = []
        for i in 0...lat {
            let phi = Float(i) / Float(lat) * .pi
            for j in 0...lon {
                let th = Float(j) / Float(lon) * 2 * .pi
                let p = SIMD3<Float>(sin(phi) * cos(th), cos(phi), sin(phi) * sin(th))
                v.append(SIMD4<Float>(p, 1))
                v.append(SIMD4<Float>(p, 0))
            }
        }
        return (v, grid(rows: lat + 1, cols: lon + 1, outward: false))
    }

    /// A torus around y: major radius 1, minor radius `minor`.
    static func torus(minor: Float = 0.08, major: Int = 64, around: Int = 10) -> (vertices: [SIMD4<Float>], indices: [UInt32]) {
        var v: [SIMD4<Float>] = []
        for i in 0...major {
            let a = Float(i) / Float(major) * 2 * .pi
            let c = SIMD3<Float>(cos(a), 0, sin(a))
            for j in 0...around {
                let b = Float(j) / Float(around) * 2 * .pi
                let n = c * cos(b) + SIMD3<Float>(0, sin(b), 0)
                v.append(SIMD4<Float>(c + n * minor, 1))
                v.append(SIMD4<Float>(n, 0))
            }
        }
        return (v, grid(rows: major + 1, cols: around + 1, outward: true))
    }

    private static func grid(rows: Int, cols: Int, outward: Bool) -> [UInt32] {
        var idx: [UInt32] = []
        for i in 0..<rows - 1 {
            for j in 0..<cols - 1 {
                let a = UInt32(i * cols + j), b = UInt32(i * cols + j + 1)
                let c = UInt32((i + 1) * cols + j), d = UInt32((i + 1) * cols + j + 1)
                idx += outward ? [a, c, b, b, c, d] : [a, b, c, b, d, c]
            }
        }
        return idx
    }
}
