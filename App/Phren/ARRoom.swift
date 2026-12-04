import ARKit
import CoreVideo
import Metal
import PhrenCore
import simd
import UIKit

/// Into the room: Phren leaves the glass and swims in the person's real room, seen through the
/// back camera with ARKit (world tracking, LiDAR scene depth and mesh, light estimation and
/// environment probes), drawn by the same `Renderer`.
///
/// View only: nothing about the room is stored and nothing here becomes creature state. The body
/// keeps its own motion in body units; this moves an anchor through the room (following the phone
/// at a distance its mood sets, keeping clear of walls and furniture, settling on a surface to
/// rest; RoomSpace.swift) and maps
/// body units to metres, so an adult bell is about 15 cm across and a cell a few millimetres.
@MainActor
final class RoomSession: NSObject {
    enum Phase: String { case off, entering, inside, leaving }

    /// World tracking needs a capable phone; LiDAR adds depth, occlusion and the room's mesh.
    static var isSupported: Bool { ARWorldTrackingConfiguration.isSupported }
    static var hasLiDAR: Bool { ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) }

    private(set) var phase = Phase.off
    /// Metres per body unit: a body radius of about 1 is a 7 cm bell radius.
    let metresPerUnit: Float = 0.07
    /// Called when it has left the room (the session has stopped), and when it has entered.
    var onLeft: () -> Void = {}
    var onEntered: () -> Void = {}

    private let session = ARSession()
    private var cache: CVMetalTextureCache?
    private var pour: Float = 0
    /// The room anchor (where body unit zero is, in metres), moved as a pulse-driven swimmer.
    private var swimmer = RoomSwimmer()
    private var anchor: SIMD3<Float> { swimmer.position }
    private var placed = false
    private var lostSince: Double?
    private var leavingSince: Double = 0
    private var curiousUntil: Double = 0
    private var surfaceY: Float?
    private var lastSurfaceQuery: Double = 0
    private var resting = false
    private var lastContraction: Float = 0
    private var lastToPhone: Float?
    /// The room as solid cells, rebuilt from the scene mesh; empty without LiDAR.
    private var grid = OccupancyGrid()
    private var gridBuilding = false
    private var lastMapRefresh: Double = -10
    private var mapGeneration = 0
    private var clock: Double = 0
    /// For the test probe: ambient light (lux-like), depth at the centre (m), tracking.
    private(set) var diagnostics = "-"

    /// Starts the camera and world tracking, and lets the water pour out.
    func enter(device: MTLDevice) {
        guard phase == .off, Self.isSupported else { return }
        if cache == nil {
            CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &cache)
        }
        let config = ARWorldTrackingConfiguration()
        config.planeDetection = [.horizontal, .vertical]
        config.environmentTexturing = .automatic
        config.isLightEstimationEnabled = true
        if ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) {
            config.sceneReconstruction = .mesh
        }
        if ARWorldTrackingConfiguration.supportsFrameSemantics(.smoothedSceneDepth) {
            config.frameSemantics.insert(.smoothedSceneDepth)
        } else if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) {
            config.frameSemantics.insert(.sceneDepth)
        }
        session.run(config, options: [.resetTracking, .removeExistingAnchors])
        phase = .entering
        pour = 0
        placed = false
        lostSince = nil
        surfaceY = nil
        resting = false
        lastToPhone = nil
        grid = OccupancyGrid()
        mapGeneration += 1
    }

    /// It swims back toward the phone, the water refills the screen, and it is home.
    func leave() {
        guard phase == .entering || phase == .inside else { return }
        phase = .leaving
        leavingSince = clock
    }

    /// Leaves at once (the app went to the background).
    func leaveNow(body: BodyModel) {
        guard phase != .off else { return }
        session.pause()
        phase = .off
        pour = 0
        body.cameraOverride = nil
        onLeft()
    }

    /// One frame: steps the pour and the anchor, points the body's camera at the room, and returns
    /// what the renderer needs. Call before `BodyModel.update`. Nil in the pool.
    func frame(body: BodyModel, state: CreatureState, viewport: CGSize, dt: Double) -> RoomInput? {
        guard phase != .off else { return nil }
        clock += dt
        guard let frame = session.currentFrame, viewport.width > 0, viewport.height > 0 else {
            return nil
        }
        let camera = frame.camera
        // Tracking lost for long: leave quietly.
        if case .notAvailable = camera.trackingState {
            if lostSince == nil { lostSince = clock }
            if clock - (lostSince ?? clock) > 2 { leave() }
        } else {
            lostSince = nil
        }

        let s = metresPerUnit
        let proj = camera.projectionMatrix(for: .portrait, viewportSize: viewport, zNear: 0.01, zFar: 30)
        let view = camera.viewMatrix(for: .portrait)
        let eye = SIMD3<Float>(camera.transform.columns.3.x, camera.transform.columns.3.y, camera.transform.columns.3.z)
        let back = camera.transform.columns.2
        let forward = -simd_normalize(SIMD3<Float>(back.x, back.y, back.z))
        let aspect = Float(viewport.width / viewport.height)

        // The pour: out over two seconds on the way in, back in over a second and a half.
        let step = Float(dt)
        switch phase {
        case .entering:
            pour = min(pour + step / 2.0, 1.1)
            if pour >= 1.1 && !placed {
                place(body: body, eye: eye, view: view, proj: proj, aspect: aspect)
                phase = .inside
                onEntered()
            }
        case .leaving:
            let close = placed ? simd_length(worldPosition(body) - eye) < 0.28 : true
            if close || clock - leavingSince > 3.5 {
                pour = max(pour - step / 1.5, 0)
                if pour <= 0 {
                    session.pause()
                    phase = .off
                    body.cameraOverride = nil
                    onLeft()
                    return nil
                }
            }
        default:
            break
        }

        if placed {
            steer(body: body, state: state, frame: frame, eye: eye, forward: forward, dt: step)
            let model = simd_float4x4(columns: (SIMD4<Float>(s, 0, 0, 0), SIMD4<Float>(0, s, 0, 0),
                                               SIMD4<Float>(0, 0, s, 0), SIMD4<Float>(anchor, 1)))
            body.cameraOverride = Camera(view: view * model, proj: proj, aspect: aspect)
        }

        guard let textures = cameraTextures(frame) else { return nil }
        var keep: [AnyObject] = [textures.y.holder, textures.cbcr.holder]
        var depthTexture: MTLTexture?
        if let depthMap = (frame.smoothedSceneDepth ?? frame.sceneDepth)?.depthMap,
           let d = texture(depthMap, format: .r32Float, plane: 0) {
            depthTexture = d.texture
            keep.append(d.holder)
        }
        let light = frame.lightEstimate
        let intensity = Float(light?.ambientIntensity ?? 1000)
        if TestMode.isOn { diagnostics = Self.describe(frame: frame, intensity: intensity) }
        let kelvin = Float(light?.ambientColorTemperature ?? 6500)
        let environment = nearestProbe(frame: frame, near: placed ? worldPosition(body) : eye + forward * 0.4)
        return RoomInput(
            camera: textures.y.texture, cameraChroma: textures.cbcr.texture, depth: depthTexture,
            environment: environment, imageFromView: frame.displayTransform(for: .portrait, viewportSize: viewport).inverted(),
            projection: proj, metresPerUnit: s,
            exposure: min(max(pow(1000 / max(intensity, 40), 0.45), 0.55), 2.2),
            whiteBalance: Self.whiteBalance(kelvin: kelvin), ambientLight: min(max(intensity / 1400, 0), 1),
            blend: 1, creatureInRoom: placed && phase != .entering, pour: pour, keepAlive: keep)
    }

    /// Where the creature is in the room, in metres.
    func worldPosition(_ body: BodyModel) -> SIMD3<Float> { anchor + body.position * metresPerUnit }

    /// Puts it in the room where it was on the screen, about 40 cm away, so the change is seamless.
    private func place(body: BodyModel, eye: SIMD3<Float>, view: simd_float4x4, proj: simd_float4x4, aspect: Float) {
        let pool = body.camera.viewProj * SIMD4<Float>(body.position, 1)
        let ndc = pool.w > 0 ? SIMD2<Float>(pool.x / pool.w, pool.y / pool.w) : SIMD2<Float>(0, 0)
        let inv = (proj * view).inverse
        let a = inv * SIMD4<Float>(ndc.x, ndc.y, 0, 1), b = inv * SIMD4<Float>(ndc.x, ndc.y, 1, 1)
        let pa = SIMD3<Float>(a.x, a.y, a.z) / a.w, pb = SIMD3<Float>(b.x, b.y, b.z) / b.w
        let dir = simd_normalize(pb - pa)
        let world = eye + dir * 0.4
        swimmer = RoomSwimmer(position: world - body.position * metresPerUnit, velocity: .zero)
        lastContraction = body.contraction
        placed = true
    }

    /// How it moves through the room (RoomSpace.swift): it keeps a comfortable distance from the
    /// phone that its trust, curiosity and unease set, swims there with its own pulses, keeps
    /// clear of real walls and furniture (the scene mesh, or LiDAR depth without one), and when it
    /// is tired lets itself sink onto the surface below; the phone coming close lifts it off.
    private func steer(body: BodyModel, state: CreatureState, frame: ARFrame, eye: SIMD3<Float>, forward: SIMD3<Float>,
                       dt: Float) {
        let s = metresPerUnit
        let here = worldPosition(body)
        refreshRoomMap(frame: frame, near: here)
        let startled = max(body.flinch, Float(body.expression.startled))
        let mood = RoomMood(state, startled: startled)
        let toPhone = simd_length(here - eye)
        if RoomBehaviour.phoneWakes(distance: toPhone, previous: lastToPhone, dt: dt) { curiousUntil = clock + 6 }
        lastToPhone = toPhone
        let curious = clock < curiousUntil
        resting = phase != .leaving && RoomBehaviour.shouldRest(was: resting, mood: mood, woken: curious)

        let size = body.bell.R * s
        var want: SIMD3<Float>
        if phase == .leaving {
            want = eye + forward * 0.18
        } else if resting {
            if clock - lastSurfaceQuery > 0.5 {
                lastSurfaceQuery = clock
                surfaceY = surface(below: here)
            }
            let clearance = body.bell.H * s * 1.4
            let hang = max(here.y - 0.05, eye.y - 0.6)
            want = SIMD3<Float>(here.x, surfaceY.map { $0 + clearance } ?? hang, here.z)
        } else {
            surfaceY = nil
            want = RoomBehaviour.followPoint(here: here, eye: eye, forward: forward, mood: mood, curious: curious)
            // Not into the room's solid things: back along the line toward the phone until clear.
            if grid.isEmpty {
                want = clearOfRoom(want, eye: eye, frame: frame)
            } else {
                want = grid.clear(want, toward: eye, margin: size + 0.06)
            }
        }

        let stroke = max(body.contraction - lastContraction, 0)
        lastContraction = body.contraction
        var step = RoomSwimmer.Step(goal: want - body.position * s, stroke: stroke)
        step.resting = resting
        step.hurry = phase == .leaving
        if phase != .leaving {
            let reach: Float = resting ? size * 0.6 : 0.18 + size * 1.5
            step.push = grid.repulsion(at: here, reach: reach)
        }
        swimmer.step(step, dt: dt)
    }

    /// The highest surface below a point to rest on: from the room map, or a raycast without one.
    private func surface(below p: SIMD3<Float>) -> Float? {
        if let y = grid.surfaceBelow(p, drop: 2) { return y }
        let query = ARRaycastQuery(origin: p + SIMD3<Float>(0, 0.05, 0), direction: SIMD3<Float>(0, -1, 0),
                                   allowing: .estimatedPlane, alignment: .horizontal)
        return session.raycast(query).first?.worldTransform.columns.3.y
    }

    /// Rebuilds the room map from the scene mesh about once a second, off the main thread. Only
    /// the mesh near the creature is copied; the copy and the map live in memory only.
    private func refreshRoomMap(frame: ARFrame, near p: SIMD3<Float>) {
        guard !gridBuilding, clock - lastMapRefresh > 1 else { return }
        lastMapRefresh = clock
        var pieces: [MeshPiece] = []
        var budget = 150_000
        for case let mesh as ARMeshAnchor in frame.anchors {
            let c = mesh.transform.columns.3
            guard simd_length(SIMD3<Float>(c.x, c.y, c.z) - p) < 5, let piece = Self.copy(mesh, budget: &budget) else {
                continue
            }
            pieces.append(piece)
        }
        guard !pieces.isEmpty else { return }
        gridBuilding = true
        let generation = mapGeneration
        let copied = pieces
        Task { [weak self] in
            let built = await Task.detached(priority: .utility) { OccupancyGrid.build(copied) }.value
            guard let self else { return }
            self.gridBuilding = false
            if self.mapGeneration == generation { self.grid = built }
        }
    }

    private static func copy(_ mesh: ARMeshAnchor, budget: inout Int) -> MeshPiece? {
        let vertices = mesh.geometry.vertices, normals = mesh.geometry.normals
        let count = min(vertices.count, normals.count)
        guard count > 0, count <= budget, vertices.format == .float3, normals.format == .float3 else { return nil }
        budget -= count
        return MeshPiece(transform: mesh.transform, vertices: read(vertices, count: count),
                         normals: read(normals, count: count))
    }

    private static func read(_ source: ARGeometrySource, count: Int) -> [SIMD3<Float>] {
        let base = UnsafeRawPointer(source.buffer.contents()).advanced(by: source.offset)
        let stride = source.stride
        return (0..<count).map { i in
            let p = base.advanced(by: i * stride)
            let x = p.loadUnaligned(as: Float.self)
            let y = p.loadUnaligned(fromByteOffset: 4, as: Float.self)
            let z = p.loadUnaligned(fromByteOffset: 8, as: Float.self)
            return SIMD3<Float>(x, y, z)
        }
    }

    /// Pulls a point in front of whatever real surface lies along the line from the phone to it.
    private func clearOfRoom(_ p: SIMD3<Float>, eye: SIMD3<Float>, frame: ARFrame) -> SIMD3<Float> {
        guard let depthMap = (frame.smoothedSceneDepth ?? frame.sceneDepth)?.depthMap else { return p }
        let view = frame.camera.viewMatrix(for: .landscapeRight)
        let inCamera = view * SIMD4<Float>(p, 1)
        let z = -inCamera.z
        guard z > 0.05 else { return p }
        // Project into the depth map (landscape, the sensor's own orientation).
        let size = CGSize(width: CVPixelBufferGetWidth(depthMap), height: CVPixelBufferGetHeight(depthMap))
        let projected = frame.camera.projectPoint(p, orientation: .landscapeRight, viewportSize: size)
        let x = Int(projected.x), y = Int(projected.y)
        guard x >= 0, y >= 0, x < Int(size.width), y < Int(size.height) else { return p }
        CVPixelBufferLockBaseAddress(depthMap, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(depthMap, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(depthMap) else { return p }
        let row = base.advanced(by: y * CVPixelBufferGetBytesPerRow(depthMap)).assumingMemoryBound(to: Float32.self)
        let real = row[x]
        let margin: Float = 0.1
        guard real.isFinite, real > 0.05, real < z + margin else { return p }
        let keep = max(real - margin, 0.15)
        return eye + (p - eye) * (keep / z)
    }

    private struct PlaneTexture {
        let texture: MTLTexture
        let holder: CVMetalTexture
    }

    private func texture(_ buffer: CVPixelBuffer, format: MTLPixelFormat, plane: Int) -> PlaneTexture? {
        guard let cache else { return nil }
        let w = CVPixelBufferGetWidthOfPlane(buffer, plane), h = CVPixelBufferGetHeightOfPlane(buffer, plane)
        let width = w > 0 ? w : CVPixelBufferGetWidth(buffer), height = h > 0 ? h : CVPixelBufferGetHeight(buffer)
        var out: CVMetalTexture?
        let status = CVMetalTextureCacheCreateTextureFromImage(kCFAllocatorDefault, cache, buffer, nil, format,
                                                               width, height, plane, &out)
        guard status == kCVReturnSuccess, let out, let t = CVMetalTextureGetTexture(out) else { return nil }
        return PlaneTexture(texture: t, holder: out)
    }

    private func cameraTextures(_ frame: ARFrame) -> (y: PlaneTexture, cbcr: PlaneTexture)? {
        let image = frame.capturedImage
        guard CVPixelBufferGetPlaneCount(image) >= 2,
              let y = texture(image, format: .r8Unorm, plane: 0),
              let cbcr = texture(image, format: .rg8Unorm, plane: 1) else { return nil }
        return (y, cbcr)
    }

    /// The environment probe nearest the creature, for reflections of the real room.
    private func nearestProbe(frame: ARFrame, near p: SIMD3<Float>) -> MTLTexture? {
        var best: (Float, MTLTexture)?
        for case let probe as AREnvironmentProbeAnchor in frame.anchors {
            guard let tex = probe.environmentTexture else { continue }
            let c = probe.transform.columns.3
            let d = simd_length(SIMD3<Float>(c.x, c.y, c.z) - p)
            if best == nil || d < best!.0 { best = (d, tex) }
        }
        return best?.1
    }

    /// Test mode: what the camera sees, in a few numbers.
    private static func describe(frame: ARFrame, intensity: Float) -> String {
        var centre: Float = -1
        if let map = (frame.smoothedSceneDepth ?? frame.sceneDepth)?.depthMap {
            CVPixelBufferLockBaseAddress(map, .readOnly)
            if let base = CVPixelBufferGetBaseAddress(map) {
                let w = CVPixelBufferGetWidth(map), h = CVPixelBufferGetHeight(map)
                let row = base.advanced(by: (h / 2) * CVPixelBufferGetBytesPerRow(map)).assumingMemoryBound(to: Float32.self)
                centre = row[w / 2]
            }
            CVPixelBufferUnlockBaseAddress(map, .readOnly)
        }
        let tracking: String
        switch frame.camera.trackingState {
        case .normal: tracking = "normal"
        case .notAvailable: tracking = "none"
        case .limited: tracking = "limited"
        }
        return String(format: "lux:%.0f,depth:%.2f,track:%@", intensity, centre, tracking)
    }

    /// Light of a colour temperature, relative to daylight (6500 K): warmer below, cooler above.
    static func whiteBalance(kelvin: Float) -> SIMD3<Float> {
        let t = min(max((kelvin - 6500) / 3500, -1), 1)
        let rgb = t < 0 ? SIMD3<Float>(1, 1 + 0.12 * t, 1 + 0.35 * t) : SIMD3<Float>(1 - 0.2 * t, 1 - 0.05 * t, 1)
        return rgb
    }
}
