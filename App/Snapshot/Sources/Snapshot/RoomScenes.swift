import AppKit
import Metal
import PhrenCore
import simd

// Into the room, without ARKit: a synthetic room, ray-cast on the CPU into a photo-like colour
// image and matching metric depth, fed to the renderer as a `RoomInput` like the phone's camera
// and LiDAR would be. For tuning refraction, occlusion, light splash and the contact shadow.

/// A small furnished room in metres: a back wall with a window and a picture, a side wall, a
/// wooden floor, a table, and a vase on the table in front of where the creature floats.
private struct SyntheticRoom {
    struct Hit { var t: Float; var color: SIMD3<Float>; var n: SIMD3<Float> }

    static func trace(_ o: SIMD3<Float>, _ d: SIMD3<Float>) -> Hit {
        var best = Hit(t: 40, color: SIMD3<Float>(0.1, 0.1, 0.1), n: SIMD3<Float>(0, 0, 1))
        func plane(_ t: Float, _ c: SIMD3<Float>, _ n: SIMD3<Float>) {
            if t > 0.01 && t < best.t { best = Hit(t: t, color: c, n: n) }
        }
        // Back wall z = -2.4: warm plaster, a window (bright) and a framed picture.
        if d.z < 0 {
            let t = (-2.4 - o.z) / d.z
            let p = o + d * t
            var c = SIMD3<Float>(0.78, 0.72, 0.64) * (0.85 + 0.15 * (p.y / 2.6))
            if p.x > 0.35 && p.x < 1.3 && p.y > 0.9 && p.y < 2.1 {
                c = SIMD3<Float>(0.85, 0.92, 1.0) * (0.95 + 0.05 * sin(p.y * 9))
                if abs(p.x - 0.82) < 0.02 || abs(p.y - 1.5) < 0.02 { c = SIMD3<Float>(0.9, 0.9, 0.88) }
            }
            if p.x > -1.1 && p.x < -0.35 && p.y > 1.2 && p.y < 1.75 {
                let inside = p.x > -1.06 && p.x < -0.39 && p.y > 1.24 && p.y < 1.71
                c = inside ? SIMD3<Float>(0.25, 0.4, 0.45) + SIMD3<Float>(0.3, 0.15, 0.05) * sin(p.x * 6 + p.y * 4) : SIMD3<Float>(0.3, 0.2, 0.12)
            }
            plane(t, c, SIMD3<Float>(0, 0, 1))
        }
        // Left wall x = -1.6.
        if d.x < 0 {
            let t = (-1.6 - o.x) / d.x
            let p = o + d * t
            plane(t, SIMD3<Float>(0.7, 0.66, 0.6) * (0.8 + 0.1 * (p.y / 2.6)), SIMD3<Float>(1, 0, 0))
        }
        // Floor y = 0: wooden planks.
        if d.y < 0 {
            let t = -o.y / d.y
            let p = o + d * t
            let plank = (Int((p.x + 10) * 6.5) % 2 == 0) ? Float(1) : 0.88
            let grain = 0.92 + 0.08 * sin(p.z * 40 + sin(p.x * 13) * 3)
            plane(t, SIMD3<Float>(0.45, 0.3, 0.18) * plank * grain, SIMD3<Float>(0, 1, 0))
        }
        // Table top y = 0.74, x in [-0.7, 0.7], z in [-1.5, -0.42], and its front edge.
        if d.y < 0 {
            let t = (0.74 - o.y) / d.y
            let p = o + d * t
            if abs(p.x) < 0.7 && p.z < -0.42 && p.z > -1.5 {
                let grain = 0.9 + 0.1 * sin(p.x * 30 + sin(p.z * 9) * 2)
                plane(t, SIMD3<Float>(0.32, 0.2, 0.12) * grain, SIMD3<Float>(0, 1, 0))
            }
        }
        if d.z < 0 {
            let t = (-0.42 - o.z) / d.z
            let p = o + d * t
            if abs(p.x) < 0.7 && p.y < 0.74 && p.y > 0.69 { plane(t, SIMD3<Float>(0.22, 0.14, 0.08), SIMD3<Float>(0, 0, 1)) }
        }
        // A vase on the table: a cylinder of radius 0.06 from y 0.74 to 1.02 at (0.12, -0.55).
        let c0 = SIMD2<Float>(0.12, -0.55)
        let oc = SIMD2<Float>(o.x, o.z) - c0, dd = SIMD2<Float>(d.x, d.z)
        let a = simd_dot(dd, dd), b = 2 * simd_dot(oc, dd), cc = simd_dot(oc, oc) - 0.06 * 0.06
        let disc = b * b - 4 * a * cc
        if disc > 0 {
            let t = (-b - disc.squareRoot()) / (2 * a)
            let p = o + d * t
            if p.y > 0.74 && p.y < 1.02 {
                let n = simd_normalize(SIMD3<Float>(p.x - c0.x, 0, p.z - c0.y))
                plane(t, SIMD3<Float>(0.2, 0.32, 0.5) * (0.7 + 0.3 * max(n.x, 0)), n)
            }
        }
        return best
    }
}

/// The room's colour and depth images, and the camera that sees them.
@MainActor
private func makeRoom(device: MTLDevice, w: Int, h: Int, dark: Bool) -> (RoomInput, Camera) {
    let aspect = Float(w) / Float(h)
    let eye = SIMD3<Float>(0, 1.15, 0.25)
    let target = SIMD3<Float>(0, 0.92, -1)
    let view = Camera.lookAt(eye: eye, target: target, up: SIMD3<Float>(0, 1, 0))
    let proj = Camera.perspective(fovY: 62 * .pi / 180, aspect: aspect, near: 0.01, far: 30)
    let inv = (proj * view).inverse
    let forward = simd_normalize(target - eye)
    var rgba = [UInt8](repeating: 255, count: w * h * 4)
    var depth = [Float](repeating: 30, count: w * h)
    let window = SIMD3<Float>(0.8, 1.5, -2.4)
    for y in 0..<h {
        for x in 0..<w {
            let ndc = SIMD2<Float>((Float(x) + 0.5) / Float(w) * 2 - 1, 1 - (Float(y) + 0.5) / Float(h) * 2)
            let a = inv * SIMD4<Float>(ndc.x, ndc.y, 0, 1), b = inv * SIMD4<Float>(ndc.x, ndc.y, 1, 1)
            let pa = SIMD3<Float>(a.x, a.y, a.z) / a.w, pb = SIMD3<Float>(b.x, b.y, b.z) / b.w
            let d = simd_normalize(pb - pa)
            let hit = SyntheticRoom.trace(eye, d)
            let p = eye + d * hit.t
            // Daylight from the window, soft; a little ambient. A dark room is nearly black.
            let toWin = window - p
            let lit = max(simd_dot(hit.n, simd_normalize(toWin)), 0) / (1 + simd_dot(toWin, toWin) * 0.15)
            var c = hit.color * (0.35 + 0.9 * lit)
            if dark { c *= 0.09 }
            let i = (y * w + x) * 4
            rgba[i] = UInt8(min(max(c.x, 0), 1) * 255)
            rgba[i + 1] = UInt8(min(max(c.y, 0), 1) * 255)
            rgba[i + 2] = UInt8(min(max(c.z, 0), 1) * 255)
            depth[y * w + x] = simd_dot(p - eye, forward)
        }
    }
    let cd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: false)
    cd.usage = .shaderRead
    let color = device.makeTexture(descriptor: cd)!
    color.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: rgba, bytesPerRow: w * 4)
    let dd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r32Float, width: w, height: h, mipmapped: false)
    dd.usage = .shaderRead
    let depthTex = device.makeTexture(descriptor: dd)!
    depthTex.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: depth, bytesPerRow: w * 4)
    let input = RoomInput(camera: color, cameraChroma: nil, depth: depthTex, environment: nil, imageFromView: .identity,
                          projection: proj, metresPerUnit: 0.07, exposure: dark ? 1.6 : 0.9,
                          whiteBalance: SIMD3<Float>(1, 1, 1), ambientLight: dark ? 0.05 : 0.6,
                          blend: 1, creatureInRoom: true, pour: 1.1)
    return (input, Camera(view: view, proj: proj, aspect: aspect))
}

@MainActor
func renderRoomScenes(_ o: Offscreen, life: Life, out: (String) -> URL) {
    let w = phoneSize.w, h = phoneSize.h
    var shots: [CGImage] = []
    var closes: [CGImage] = []
    for dark in [false, true] {
        let (room, roomCam) = makeRoom(device: o.device, w: w / 2, h: h / 2, dark: dark)
        let s = Sim(life, seed: 8)
        // The creature floats just above the table, partly behind the vase.
        let anchorAt = SIMD3<Float>(0.06, 0.93, -0.72)
        // Body units to metres, with the creature where we want it.
        s.run(1.0 / 60)
        let model = { (body: BodyModel) -> simd_float4x4 in
            let a = anchorAt - body.position * room.metresPerUnit
            let m = room.metresPerUnit
            return simd_float4x4(columns: (SIMD4<Float>(m, 0, 0, 0), SIMD4<Float>(0, m, 0, 0),
                                           SIMD4<Float>(0, 0, m, 0), SIMD4<Float>(a, 1)))
        }
        // The anchor follows the body so the creature stays where we put it (the room layer's job).
        for _ in 0..<240 {
            s.body.cameraOverride = Camera(view: roomCam.view * model(s.body), proj: roomCam.proj, aspect: roomCam.aspect)
            s.run(1.0 / 60)
        }
        let t = o.frame(state: s.state, genome: s.genome, body: s.body, w: w, h: h, room: room)
        let img = o.image(t)
        shots.append(img)
        // A close crop around it.
        let c = s.body.camera.viewProj * SIMD4<Float>(s.body.position, 1)
        let cx = Int((Double(c.x / c.w) * 0.5 + 0.5) * Double(w)), cy = Int((0.5 - Double(c.y / c.w) * 0.5) * Double(h))
        let side = w * 2 / 3
        let x0 = min(max(cx - side / 2, 0), w - side), y0 = min(max(cy - side / 2, 0), h - side)
        closes.append(img.cropping(to: CGRect(x: x0, y: y0, width: side, height: side))!)
    }
    sheet(shots, scale: 0.35, to: out(".room"))
    sheet(closes, scale: 0.6, to: out(".room.close"))

    // The way in: the water pours out through the screen and the room shows through.
    let (room, _) = makeRoom(device: o.device, w: w / 2, h: h / 2, dark: false)
    let pool = Sim(life, seed: 8); pool.run(3)
    var pours: [CGImage] = []
    for level: Float in [0.0, 0.3, 0.6, 0.9, 1.1] {
        var r = room
        r.creatureInRoom = false
        r.pour = level
        pool.run(0.2)
        let t = o.frame(state: pool.state, genome: pool.genome, body: pool.body, w: w, h: h, room: level > 0 ? r : nil)
        pours.append(o.image(t))
    }
    sheet(pours, scale: 0.25, to: out(".room.pour"))
}
