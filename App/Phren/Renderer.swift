import CoreGraphics
import Foundation
import Metal
import PhrenCore
import simd
#if canImport(MetalFX)
import MetalFX
#endif

/// The 3D renderer, shared by the app (an `MTKView`) and the offscreen harness in `App/Snapshot`.
/// It reads the creature (`Life`) and its body (`BodyModel`) and never writes either.
///
/// Per frame, in one command buffer:
/// 1. scene: water, god rays and seabed (fullscreen), traces, marine snow, tentacles and oral arms,
///    and the bell's back faces, into an HDR target with depth;
/// 2. jelly: that scene copied into a 4x MSAA target, the bell's front faces and the planula
///    refracting it, cilia, and sparks; resolved to HDR;
/// 3. bloom: five dual-filter downsamples and upsamples;
/// 4. composite: depth of field, bloom, exposure, ACES, vignette, into LDR at render scale;
/// 5. MetalFX spatial upscale to output size (bilinear fallback), then present with film grain.
@MainActor
final class Renderer {
    let device: MTLDevice
    private let queue: MTLCommandQueue
    let outputFormat: MTLPixelFormat
    /// Fraction of the output resolution the scene is rendered at before upscaling.
    var renderScale: Float = 0.67

    private let hdrFormat = MTLPixelFormat.rgba16Float
    private let ldrFormat = MTLPixelFormat.rgba8Unorm
    private let depthFormat = MTLPixelFormat.depth32Float
    private let msaa = 4

    private var background, objects, snow, ribbons, bellBack: MTLRenderPipelineState
    private var copy, bellFront, planula, cilia, sparks: MTLRenderPipelineState
    private var roomBackground: MTLRenderPipelineState
    /// Stand-in for ARKit's environment probe when there is none.
    private let emptyCube: MTLTexture
    private var down, up, composite, present: MTLRenderPipelineState
    private let alwaysWrite, lessWrite, lessRead, noDepth: MTLDepthStencilState

    private let bellVertices, bellIndices, sphereVertices, sphereIndices, torusVertices, torusIndices: MTLBuffer
    private let bellIndexCount, sphereIndexCount, torusIndexCount: Int

    // Triple-buffered per-frame data, written by the CPU while the GPU reads the previous frames.
    private static let inFlight = 3
    private let frameSemaphore = DispatchSemaphore(value: Renderer.inFlight)
    private var frameIndex = 0
    private var ribbonBuffers: [MTLBuffer] = []
    private var sparkBuffers: [MTLBuffer] = []
    private var objectBuffers: [MTLBuffer] = []
    private static let maxRibbonVertices = 20000
    private static let maxRibbonIndices = 60000
    private static let maxSparks = 1024
    private static let maxObjects = 256

    private struct Targets {
        var width = 0, height = 0, outWidth = 0, outHeight = 0
        var scale: Float = 0
        var scene: MTLTexture?, depth: MTLTexture?, msaaColor: MTLTexture?, msaaDepth: MTLTexture?
        var jelly: MTLTexture?, ldr: MTLTexture?, upscaled: MTLTexture?
        var down: [MTLTexture] = [], up: [MTLTexture] = []
    }
    private var targets = Targets()
    #if canImport(MetalFX)
    private var scaler: (any MTLFXSpatialScaler)?
    #endif
    private(set) var usesMetalFX = false

    /// GPU time of the last completed frame, in milliseconds.
    let timing = GPUTiming()

    // Per-frame scratch, reused so a frame allocates nothing.
    private var smooth: [SIMD3<Float>] = []
    private var scratch: [SIMD3<Float>] = []
    /// An oral arm's wing spiralled round its chain, and how broadside it is to the lens.
    private var twisted: [SIMD3<Float>] = []
    private var facing: [Float] = []
    private var glow: [GlowPoint] = []

    // The moment's water: the surface waves, the wake behind the bell, the last touch's vortex.
    private var surface = WaterSurface()
    private var surfaceTextures: [MTLTexture] = []
    private var wake: Float = 0
    private var lastContraction: Float = 0
    private var lastBurstAge: Float = 100
    private var lastTime: Double?
    private var seed: UInt64 = 0x2545_F491_4F6C_DD1D
    private var flow = Flow()
    private var ribbonIndexBuffers: [MTLBuffer] = []

    init(device: MTLDevice, library: MTLLibrary, outputFormat: MTLPixelFormat) throws {
        self.device = device
        guard let q = device.makeCommandQueue() else { throw RendererError.setup("command queue") }
        queue = q
        self.outputFormat = outputFormat

        func pipeline(_ v: String, _ f: String, format: MTLPixelFormat, depth: Bool, samples: Int = 1,
                      blend: Blend = .none, label: String) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.label = label
            d.vertexFunction = library.makeFunction(name: v)
            d.fragmentFunction = library.makeFunction(name: f)
            guard d.vertexFunction != nil, d.fragmentFunction != nil else { throw RendererError.setup("\(v)/\(f)") }
            d.colorAttachments[0].pixelFormat = format
            d.rasterSampleCount = samples
            if depth { d.depthAttachmentPixelFormat = .depth32Float }
            let c = d.colorAttachments[0]!
            switch blend {
            case .none: break
            case .additive:
                c.isBlendingEnabled = true
                c.sourceRGBBlendFactor = .one; c.destinationRGBBlendFactor = .one
                c.sourceAlphaBlendFactor = .zero; c.destinationAlphaBlendFactor = .one
            case .over:
                c.isBlendingEnabled = true
                c.sourceRGBBlendFactor = .one; c.destinationRGBBlendFactor = .oneMinusSourceAlpha
                c.sourceAlphaBlendFactor = .one; c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            }
            return try device.makeRenderPipelineState(descriptor: d)
        }
        let hdr = MTLPixelFormat.rgba16Float
        background = try pipeline("fullscreenVertex", "backgroundFragment", format: hdr, depth: true, label: "water")
        objects = try pipeline("objectVertex", "objectFragment", format: hdr, depth: true, label: "traces")
        snow = try pipeline("snowVertex", "particleFragment", format: hdr, depth: true, blend: .additive, label: "snow")
        ribbons = try pipeline("ribbonVertex", "ribbonFragment", format: hdr, depth: true, blend: .over, label: "ribbons")
        bellBack = try pipeline("bellVertex", "bellBackFragment", format: hdr, depth: true, blend: .over, label: "bell back")
        copy = try pipeline("fullscreenVertex", "copyFragment", format: hdr, depth: true, samples: 4, label: "copy")
        bellFront = try pipeline("bellVertex", "bellFrontFragment", format: hdr, depth: true, samples: 4, blend: .over, label: "bell front")
        planula = try pipeline("planulaVertex", "planulaFragment", format: hdr, depth: true, samples: 4, blend: .over, label: "planula")
        cilia = try pipeline("ciliumVertex", "ciliumFragment", format: hdr, depth: true, samples: 4, blend: .additive, label: "cilia")
        sparks = try pipeline("sparkVertex", "sparkFragment", format: hdr, depth: true, samples: 4, blend: .additive, label: "sparks")
        roomBackground = try pipeline("fullscreenVertex", "roomBackgroundFragment", format: hdr, depth: true, label: "room")
        let cube = MTLTextureDescriptor.textureCubeDescriptor(pixelFormat: .rgba8Unorm, size: 1, mipmapped: false)
        cube.usage = .shaderRead
        guard let emptyCube = device.makeTexture(descriptor: cube) else { throw RendererError.setup("cube") }
        self.emptyCube = emptyCube
        down = try pipeline("fullscreenVertex", "downsampleFragment", format: hdr, depth: false, label: "bloom down")
        up = try pipeline("fullscreenVertex", "upsampleFragment", format: hdr, depth: false, label: "bloom up")
        composite = try pipeline("fullscreenVertex", "compositeFragment", format: .rgba8Unorm, depth: false, label: "composite")
        present = try pipeline("fullscreenVertex", "presentFragment", format: outputFormat, depth: false, label: "present")

        func depthState(_ compare: MTLCompareFunction, write: Bool) throws -> MTLDepthStencilState {
            let d = MTLDepthStencilDescriptor()
            d.depthCompareFunction = compare
            d.isDepthWriteEnabled = write
            guard let s = device.makeDepthStencilState(descriptor: d) else { throw RendererError.setup("depth") }
            return s
        }
        alwaysWrite = try depthState(.always, write: true)
        lessWrite = try depthState(.less, write: true)
        lessRead = try depthState(.less, write: false)
        noDepth = try depthState(.always, write: false)

        func buffer<T>(_ a: [T]) throws -> MTLBuffer {
            guard let b = a.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: max($0.count, 16)) }) else {
                throw RendererError.setup("buffer")
            }
            return b
        }
        let bell = Meshes.bell(segments: 320)
        bellVertices = try buffer(bell.vertices); bellIndices = try buffer(bell.indices); bellIndexCount = bell.indices.count
        let sphere = Meshes.sphere()
        sphereVertices = try buffer(sphere.vertices); sphereIndices = try buffer(sphere.indices); sphereIndexCount = sphere.indices.count
        let torus = Meshes.torus()
        torusVertices = try buffer(torus.vertices); torusIndices = try buffer(torus.indices); torusIndexCount = torus.indices.count

        for _ in 0..<Self.inFlight {
            guard let r = device.makeBuffer(length: MemoryLayout<RibbonVertex>.stride * Self.maxRibbonVertices, options: .storageModeShared),
                  let s = device.makeBuffer(length: MemoryLayout<SparkInstance>.stride * Self.maxSparks, options: .storageModeShared),
                  let o = device.makeBuffer(length: MemoryLayout<ObjectInstance>.stride * Self.maxObjects, options: .storageModeShared)
            else { throw RendererError.setup("frame buffers") }
            guard let ri = device.makeBuffer(length: MemoryLayout<UInt32>.stride * Self.maxRibbonIndices, options: .storageModeShared)
            else { throw RendererError.setup("ribbon indices") }
            ribbonBuffers.append(r); sparkBuffers.append(s); objectBuffers.append(o); ribbonIndexBuffers.append(ri)
            let sd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r32Float, width: WaterSurface.n,
                                                              height: WaterSurface.n, mipmapped: false)
            sd.usage = .shaderRead
            sd.storageMode = .shared
            guard let st = device.makeTexture(descriptor: sd) else { throw RendererError.setup("surface") }
            surfaceTextures.append(st)
        }
        smooth.reserveCapacity(256)
        scratch.reserveCapacity(64)
        twisted.reserveCapacity(256)
        facing.reserveCapacity(256)
        glow.reserveCapacity(Self.maxSparks)
    }

    private enum Blend { case none, additive, over }

    func makeCommandBuffer() -> MTLCommandBuffer? { queue.makeCommandBuffer() }

    // MARK: Frame

    /// Encodes one frame into `commandBuffer`, ending in `output` (a drawable or offscreen texture).
    /// Waits if three frames are already in flight.
    func encode(_ commandBuffer: MTLCommandBuffer, state: CreatureState, genome: Genome, body: BodyModel, output: MTLTexture,
                room: RoomInput? = nil) {
        frameSemaphore.wait()
        let sem = frameSemaphore
        let timing = self.timing
        // The room's camera and depth textures stay alive until the GPU is done with them.
        let keep = KeepAlive(room?.keepAlive ?? [])
        commandBuffer.addCompletedHandler { cb in
            timing.record(cb.gpuEndTime - cb.gpuStartTime)
            keep.release()
            sem.signal()
        }
        frameIndex = (frameIndex + 1) % Self.inFlight
        ensureTargets(outWidth: output.width, outHeight: output.height)
        guard let scene = targets.scene, let depth = targets.depth, let msaaColor = targets.msaaColor,
              let msaaDepth = targets.msaaDepth, let jelly = targets.jelly, let ldr = targets.ldr else { return }

        stepWater(body: body)
        let surfaceTexture = surfaceTextures[frameIndex]
        surface.height.withUnsafeBytes { bytes in
            if let base = bytes.baseAddress {
                surfaceTexture.replace(region: MTLRegionMake2D(0, 0, WaterSurface.n, WaterSurface.n), mipmapLevel: 0,
                                       withBytes: base, bytesPerRow: WaterSurface.n * 4)
            }
        }
        var U = uniforms(state: state, genome: genome, body: body)
        let inRoom = (room?.blend ?? 0) > 0
        var R = RoomUniforms(room: room, time: Float(body.time))
        let rSize = MemoryLayout<RoomUniforms>.stride
        if let room, inRoom {
            // The real camera has its own optics and exposure: no depth of field or vignette, a
            // little bloom; the creature exposed to match the room.
            U.dof.z = 0
            U.post = SIMD4<Float>(0.02, room.exposure, 0.008, 0)
        }
        let ribbonIndexCount = fillRibbons(state: state, genome: genome, body: body, vertices: ribbonBuffers[frameIndex],
                                           indices: ribbonIndexBuffers[frameIndex])
        let sparkCount = fillSparks(state: state, body: body, buffer: sparkBuffers[frameIndex])
        let objectCount = inRoom ? (beads: 0, rings: 0) : fillObjects(state: state, genome: genome, buffer: objectBuffers[frameIndex])
        let uSize = MemoryLayout<FrameUniforms>.stride
        // The expression lane's light language for the bell (Expression.swift).
        var X = body.expressionLight
        let xSize = MemoryLayout<ExpressionLight>.stride
        let planulaWeight = Float(body.stage.planula)

        // 1. Scene.
        let p1 = MTLRenderPassDescriptor()
        p1.colorAttachments[0].texture = scene
        p1.colorAttachments[0].loadAction = .clear
        p1.colorAttachments[0].storeAction = .store
        p1.depthAttachment.texture = depth
        p1.depthAttachment.loadAction = .clear
        p1.depthAttachment.clearDepth = 1
        p1.depthAttachment.storeAction = .store
        if let e = commandBuffer.makeRenderCommandEncoder(descriptor: p1) {
            e.label = "scene"
            e.setDepthStencilState(alwaysWrite)
            e.setFragmentBytes(&U, length: uSize, index: 0)
            let fullRoom = inRoom && (room?.pour ?? 0) >= 1.05
            if !fullRoom {
                e.setRenderPipelineState(background)
                e.setFragmentTexture(surfaceTexture, index: 0)
                e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            }
            if let room, inRoom {
                // The room behind it: the camera image and the real depth, as the water pours out.
                e.setRenderPipelineState(roomBackground)
                e.setFragmentBytes(&R, length: rSize, index: 2)
                e.setFragmentTexture(room.camera, index: 0)
                e.setFragmentTexture(room.cameraChroma ?? room.camera, index: 1)
                e.setFragmentTexture(room.depth ?? room.camera, index: 2)
                e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            }

            if objectCount.beads + objectCount.rings > 0 {
                e.setRenderPipelineState(objects)
                e.setDepthStencilState(lessWrite)
                e.setVertexBuffer(objectBuffers[frameIndex], offset: 0, index: 1)
                e.setVertexBytes(&U, length: uSize, index: 2)
                if objectCount.beads > 0 {
                    e.setVertexBuffer(sphereVertices, offset: 0, index: 0)
                    e.drawIndexedPrimitives(type: .triangle, indexCount: sphereIndexCount, indexType: .uint32,
                                            indexBuffer: sphereIndices, indexBufferOffset: 0, instanceCount: objectCount.beads)
                }
                if objectCount.rings > 0 {
                    e.setVertexBuffer(torusVertices, offset: 0, index: 0)
                    e.setVertexBufferOffset(MemoryLayout<ObjectInstance>.stride * objectCount.beads, index: 1)
                    e.drawIndexedPrimitives(type: .triangle, indexCount: torusIndexCount, indexType: .uint32,
                                            indexBuffer: torusIndices, indexBufferOffset: 0, instanceCount: objectCount.rings)
                }
            }

            e.setRenderPipelineState(snow)
            e.setDepthStencilState(lessRead)
            e.setVertexBytes(&U, length: uSize, index: 0)
            // In the room, the snow thins to a few luminous motes.
            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: inRoom ? 240 : 1500)

            if ribbonIndexCount > 0 {
                // Flora, oral arms and tentacles: one indexed draw.
                e.setRenderPipelineState(ribbons)
                // Translucent folds overlap themselves: test depth, never write it, or the layers
                // occlude each other triangle by triangle into hatching.
                e.setDepthStencilState(lessRead)
                e.setVertexBuffer(ribbonBuffers[frameIndex], offset: 0, index: 0)
                e.setVertexBytes(&U, length: uSize, index: 1)
                e.setFragmentBytes(&U, length: uSize, index: 0)
                e.setFragmentBytes(&X, length: xSize, index: 1)  // a dream glows through the arms
                e.drawIndexedPrimitives(type: .triangle, indexCount: ribbonIndexCount, indexType: .uint32,
                                        indexBuffer: ribbonIndexBuffers[frameIndex], indexBufferOffset: 0)
            }

            if planulaWeight < 1 {
                e.setRenderPipelineState(bellBack)
                e.setDepthStencilState(lessWrite)
                e.setCullMode(.front)
                e.setFrontFacing(.counterClockwise)
                e.setVertexBuffer(bellVertices, offset: 0, index: 0)
                e.setVertexBytes(&U, length: uSize, index: 1)
                e.setFragmentBytes(&U, length: uSize, index: 0)
                e.setFragmentBytes(&X, length: xSize, index: 1)
                e.drawIndexedPrimitives(type: .triangle, indexCount: bellIndexCount, indexType: .uint32,
                                        indexBuffer: bellIndices, indexBufferOffset: 0)
            }
            e.endEncoding()
        }

        // 2. Jelly, in 4x MSAA, refracting the scene.
        let p2 = MTLRenderPassDescriptor()
        p2.colorAttachments[0].texture = msaaColor
        p2.colorAttachments[0].resolveTexture = jelly
        p2.colorAttachments[0].loadAction = .dontCare
        p2.colorAttachments[0].storeAction = .multisampleResolve
        p2.depthAttachment.texture = msaaDepth
        p2.depthAttachment.loadAction = .clear
        p2.depthAttachment.clearDepth = 1
        p2.depthAttachment.storeAction = .dontCare
        if let e = commandBuffer.makeRenderCommandEncoder(descriptor: p2) {
            e.label = "jelly"
            e.setRenderPipelineState(copy)
            e.setDepthStencilState(noDepth)
            e.setFragmentTexture(scene, index: 0)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)

            e.setFragmentBytes(&U, length: uSize, index: 0)
            e.setFragmentBytes(&X, length: xSize, index: 1)
            e.setFragmentBytes(&R, length: rSize, index: 2)
            e.setFragmentTexture(scene, index: 0)
            e.setFragmentTexture(depth, index: 1)
            e.setFragmentTexture(room?.environment ?? emptyCube, index: 2)
            // The planula first, so a bell fading in during the change lies over it.
            if planulaWeight > 0 {
                e.setRenderPipelineState(planula)
                e.setDepthStencilState(lessWrite)
                e.setCullMode(.back)
                e.setFrontFacing(.counterClockwise)
                e.setVertexBuffer(sphereVertices, offset: 0, index: 0)
                e.setVertexBytes(&U, length: uSize, index: 1)
                e.drawIndexedPrimitives(type: .triangle, indexCount: sphereIndexCount, indexType: .uint32,
                                        indexBuffer: sphereIndices, indexBufferOffset: 0)
                e.setCullMode(.none)
                e.setRenderPipelineState(cilia)
                e.setDepthStencilState(lessRead)
                e.setVertexBytes(&U, length: uSize, index: 0)
                e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 12, instanceCount: 1100)
            }
            if planulaWeight < 1 {
                e.setRenderPipelineState(bellFront)
                e.setDepthStencilState(lessWrite)
                e.setCullMode(.back)
                e.setFrontFacing(.counterClockwise)
                e.setVertexBuffer(bellVertices, offset: 0, index: 0)
                e.setVertexBytes(&U, length: uSize, index: 1)
                e.drawIndexedPrimitives(type: .triangle, indexCount: bellIndexCount, indexType: .uint32,
                                        indexBuffer: bellIndices, indexBufferOffset: 0)
            }
            e.setCullMode(.none)
            if sparkCount > 0 {
                e.setRenderPipelineState(sparks)
                e.setDepthStencilState(lessRead)
                e.setVertexBuffer(sparkBuffers[frameIndex], offset: 0, index: 0)
                e.setVertexBytes(&U, length: uSize, index: 1)
                e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: sparkCount)
            }
            e.endEncoding()
        }

        // 3. Bloom: down, then up.
        var src = jelly
        for t in targets.down {
            fullscreen(commandBuffer, down, target: t, label: "bloom down") { e in
                e.setFragmentTexture(src, index: 0)
                var texel = SIMD2<Float>(1 / Float(src.width), 1 / Float(src.height))
                e.setFragmentBytes(&texel, length: 8, index: 0)
            }
            src = t
        }
        var low = targets.down[targets.down.count - 1]
        for i in stride(from: targets.up.count - 1, through: 0, by: -1) {
            let target = targets.up[i], high = targets.down[i]
            let lowTex = low
            fullscreen(commandBuffer, up, target: target, label: "bloom up") { e in
                e.setFragmentTexture(lowTex, index: 0)
                e.setFragmentTexture(high, index: 1)
                var texel = SIMD2<Float>(1 / Float(lowTex.width), 1 / Float(lowTex.height))
                e.setFragmentBytes(&texel, length: 8, index: 0)
            }
            low = target
        }

        // 4. Composite into LDR at render scale.
        let blur1 = targets.down[0], blur2 = targets.down[1], bloom = targets.up[0]
        fullscreen(commandBuffer, composite, target: ldr, label: "composite") { e in
            e.setFragmentBytes(&U, length: uSize, index: 0)
            e.setFragmentTexture(jelly, index: 0)
            e.setFragmentTexture(depth, index: 1)
            e.setFragmentTexture(blur1, index: 2)
            e.setFragmentTexture(blur2, index: 3)
            e.setFragmentTexture(bloom, index: 4)
        }

        // 5. Upscale and present.
        var presentSource: MTLTexture = ldr
        #if canImport(MetalFX)
        if let scaler, let upscaled = targets.upscaled {
            scaler.colorTexture = ldr
            scaler.outputTexture = upscaled
            scaler.encode(commandBuffer: commandBuffer)
            presentSource = upscaled
        }
        #endif
        let finalSource = presentSource
        fullscreen(commandBuffer, present, target: output, label: "present") { e in
            e.setFragmentBytes(&U, length: uSize, index: 0)
            e.setFragmentTexture(finalSource, index: 0)
        }
    }

    private func fullscreen(_ cb: MTLCommandBuffer, _ pso: MTLRenderPipelineState, target: MTLTexture, label: String,
                            bind: (MTLRenderCommandEncoder) -> Void) {
        let d = MTLRenderPassDescriptor()
        d.colorAttachments[0].texture = target
        d.colorAttachments[0].loadAction = .dontCare
        d.colorAttachments[0].storeAction = .store
        guard let e = cb.makeRenderCommandEncoder(descriptor: d) else { return }
        e.label = label
        e.setRenderPipelineState(pso)
        bind(e)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        e.endEncoding()
    }

    // MARK: The moment's water

    private func random() -> Float {
        seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Float(seed >> 40) / Float(1 << 24)
    }

    /// Steps the surface waves and the wake. Each contraction's onset and each touch drop a ripple
    /// above the creature; sound and shaking scatter small ones.
    private func stepWater(body: BodyModel) {
        let dt = Float(min(max(body.time - (lastTime ?? body.time), 0), 0.1))
        lastTime = body.time
        let p = body.position
        let depth = max(WaterSurface.y - p.y, 0.5)
        let reach = exp(-depth * 0.12)
        let c = body.contraction
        if c > 0.25 && lastContraction <= 0.25 {
            surface.drop(x: p.x, z: p.z, amount: 0.5 * reach, radius: 0.5 + body.bell.R * 0.4)
        }
        let squeeze = max(c - lastContraction, 0)
        lastContraction = c
        if body.burstAge < lastBurstAge {
            surface.drop(x: p.x, z: p.z, amount: 0.9 * body.burstStrength, radius: 0.6)
        }
        lastBurstAge = body.burstAge
        let stir = body.loudness * 5 + body.turbulence * 12
        if random() < dt * stir {
            let x = (random() - 0.5) * 10, z = (random() - 0.5) * 10 - 3
            surface.drop(x: x, z: z, amount: 0.25 + 0.3 * random(), radius: 0.35)
        }
        surface.step(dt: dt)

        // The wake: each squeeze adds to it, and it fades over a second or two.
        let decay = exp(-dt * 1.3)
        wake = wake * decay + squeeze * 2.5
        flow.wake = min(wake, 1.5)
        flow.wakeAxis = -body.axis
        flow.origin = p
        flow.radius = body.bell.R
        let ageFade = exp(-body.burstAge * 0.7)
        flow.vortex = body.burstStrength * ageFade
        flow.vortexAt = body.bell.toWorld(body.burstPoint)
        let eye = body.camera.eye
        flow.viewAxis = simd_normalize(p - eye)
    }

    // MARK: Targets

    private func ensureTargets(outWidth: Int, outHeight: Int) {
        guard outWidth != targets.outWidth || outHeight != targets.outHeight || renderScale != targets.scale else { return }
        let w = max(Int(Float(outWidth) * renderScale), 8), h = max(Int(Float(outHeight) * renderScale), 8)
        var t = Targets()
        t.width = w; t.height = h; t.outWidth = outWidth; t.outHeight = outHeight; t.scale = renderScale
        func tex(_ f: MTLPixelFormat, _ w: Int, _ h: Int, samples: Int = 1, usage: MTLTextureUsage = [.renderTarget, .shaderRead],
                 storage: MTLStorageMode = .private) -> MTLTexture? {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: w, height: h, mipmapped: false)
            d.usage = usage
            d.storageMode = storage
            if samples > 1 {
                d.textureType = .type2DMultisample
                d.sampleCount = samples
            }
            return device.makeTexture(descriptor: d)
        }
        #if os(iOS)
        let transient = MTLStorageMode.memoryless
        #else
        let transient = MTLStorageMode.private
        #endif
        t.scene = tex(hdrFormat, w, h)
        t.depth = tex(depthFormat, w, h)
        t.msaaColor = tex(hdrFormat, w, h, samples: msaa, usage: .renderTarget, storage: transient)
        t.msaaDepth = tex(depthFormat, w, h, samples: msaa, usage: .renderTarget, storage: transient)
        t.jelly = tex(hdrFormat, w, h)
        t.ldr = tex(ldrFormat, w, h)
        var bw = w, bh = h
        for _ in 0..<5 {
            bw = max(bw / 2, 1); bh = max(bh / 2, 1)
            if let d = tex(hdrFormat, bw, bh) { t.down.append(d) }
        }
        for i in 0..<4 {
            if let u = tex(hdrFormat, t.down[i].width, t.down[i].height) { t.up.append(u) }
        }
        usesMetalFX = false
        #if canImport(MetalFX)
        scaler = nil
        if renderScale < 1, MTLFXSpatialScalerDescriptor.supportsDevice(device) {
            let d = MTLFXSpatialScalerDescriptor()
            d.inputWidth = w; d.inputHeight = h
            d.outputWidth = outWidth; d.outputHeight = outHeight
            d.colorTextureFormat = ldrFormat
            d.outputTextureFormat = ldrFormat
            d.colorProcessingMode = .perceptual
            if let s = d.makeSpatialScaler(device: device) {
                t.upscaled = tex(ldrFormat, outWidth, outHeight, usage: s.outputTextureUsage.union([.shaderRead]))
                scaler = s
                usesMetalFX = t.upscaled != nil
            }
        }
        #endif
        targets = t
    }

    // MARK: Per-frame data

    private func uniforms(state: CreatureState, genome: Genome, body: BodyModel) -> FrameUniforms {
        let g = genome.body
        let s = state
        let p = s.pressures
        let form = body.form ?? Form(g)
        let stage = body.stage
        let b = body.bell
        let cam = body.camera
        let night = s.isNight
        let sleeping = s.activity == .sleep
        let hiding = s.activity == .hide
        var U = FrameUniforms()
        U.viewProj = cam.viewProj
        U.invViewProj = cam.invViewProj
        U.view = cam.view
        U.bellModel = b.model
        U.camPos = cam.eye.w(Float(body.time))
        let w = Float(targets.width), h = Float(targets.height)
        U.screen = SIMD4<Float>(w, h, 1 / w, 1 / h)
        // Its world (RulesV2): light sets the shafts and exposure, clarity the fog, nutrients a
        // green tint, the season the water's temperature colour, and a long winter clear cold water.
        // RulesV1 creatures have no world and keep a fixed, neutral one.
        let world = s.world
        let wLight = world.map { Float($0.light) } ?? (night ? 0.3 : 0.8)
        let clarity = world.map { Float($0.water.clarity) } ?? 0.6
        let nutrients = world.map { Float($0.water.nutrients) } ?? 0.3
        let season = world.map { Float($0.season) } ?? 0.5
        let winter = world.map { Float($0.winter) } ?? 0
        let ripple = world.map { Float($0.water.ripple) } ?? 0
        U.lightDir = simd_normalize(SIMD3<Float>(0.25, 1, 0.15)).w(0.25 + 1.0 * wLight)
        // Deep saturated blue water, bright up toward the surface, near-black blue at depth.
        // At night, near black: only its glow and the flora's light the water.
        let palette = Palette(hues: g.hues, saturation: g.saturation, dim: Double(0.08 + 0.92 * wLight * wLight))
        var top = palette.waterTop, bottom = palette.waterBottom
        let green = SIMD3<Float>(0.004, 0.012, 0.004) * nutrients * (1 - winter)
        // Summer water is warmer and greener; winter water colder and bluer.
        let warmCold = (season - 0.5) * (1 - winter)
        top += green + SIMD3<Float>(0.004, 0.003, -0.004) * warmCold * 2 + SIMD3<Float>(-0.002, 0.0, 0.006) * winter
        bottom += green * 0.3
        U.waterTop = simd_max(top, SIMD3<Float>(repeating: 0)).w(1)
        U.waterBottom = simd_max(bottom, SIMD3<Float>(repeating: 0)).w(1)
        U.fog = (bottom * 0.55 + top * 0.45).w(0.05 + 0.13 * (1 - clarity) * (1 - 0.5 * winter))
        U.bellGlow = palette.bellGlow.w(1)
        U.rimColor = palette.rim.w(1)
        U.armGlow = palette.arm.w(1)
        U.threadColor = palette.thread.w(1)
        U.worldA = SIMD4<Float>(clarity, nutrients, wLight, season)
        U.worldB = SIMD4<Float>(winter, ripple, 0, 0)
        U.look = SIMD4<Float>(Float(body.look.pigment), Float(body.look.vivid), Float(body.look.softness), Float(body.look.organs))
        U.slosh = SIMD4<Float>(body.slosh.x, body.slosh.y, body.turbulence, body.loudness)
        U.hue0 = Color3.linear(g.hues[0], min(g.saturation + 0.15, 1), 1).w(1)
        U.hue1 = Color3.linear(g.hues[1], min(g.saturation + 0.25, 1), 1).w(1)
        U.hue2 = Color3.linear(g.hues[2], min(g.saturation + 0.2, 1), 1).w(1)
        let shrink: Float = (hiding ? 0.9 : 1) * (1 - 0.06 * Float(p.unease))
        U.bellA = SIMD4<Float>(b.R * shrink, b.H * shrink, b.cut * shrink, b.phiMax)
        U.bellB = SIMD4<Float>(b.innerR * shrink, b.innerH * shrink, b.innerPhiMax, Float(form.jiggle))
        U.bellC = SIMD4<Float>(b.contraction, Float(stage.arms), Float(stage.web), stage.arms > 0.5 ? 8 : Float(form.scallops))
        U.bellD = SIMD4<Float>(Float(0.03 + form.scallopDepth * 0.6) * Float(stage.dome), Float(form.canals), form.branched ? 1 : 0, Float(stage.canals))
        U.bellE = SIMD4<Float>(Float(stage.margin), Float(stage.gonads), Float(form.gonadShape), Float(form.gonadSize))
        let light = (0.45 + 0.55 * p.arousal + 0.2 * p.curiosity) * (sleeping ? 0.35 : 1) * (night ? 0.7 : 1)
        let ripple0 = Float(g.ripplePhases.first ?? 0)
        U.mood = SIMD4<Float>(body.iridescence + ripple0, Float(light), Float(p.valence), Float(p.unease))
        U.mood2 = SIMD4<Float>(body.scatter, sleeping ? 1 : 0, night ? 1 : 0, body.flinch)
        U.mood3 = SIMD4<Float>(Float(p.warmth), Float(p.arousal), Float(p.curiosity), Float(form.organGlow))
        U.mood4 = SIMD4<Float>(Float(form.milk), Float(body.look.patina), Float(stage.planula), body.ciliaPhase)
        U.burst = body.burstPoint.w(body.burstAge)
        U.touch = SIMD4<Float>(body.burstStrength, body.burstWarm, body.strokeAt, body.strokeLevel)
        U.touch2 = SIMD4<Float>(body.strokePhase, body.hold, Float(body.maturity), body.squash)
        // The planula divides inside as it ripens: 1, 2, 4, then 8 cells by maturity 1.
        U.planula = SIMD4<Float>(b.R * 0.95, b.R * 0.62, body.spin, Float(min(max(body.maturity, 0), 1)))
        let focus = simd_length(cam.eye - body.position)
        U.dof = SIMD4<Float>(focus, 1.2 + b.R, 1, 0)
        // Generous soft bloom on the rim, core and arms; a strong vignette.
        U.post = SIMD4<Float>(0.16, 1.05 + 0.35 * wLight, 0.018, 0.62)
        U.seabed = SIMD4<Float>(Water.seabedY, (0.25 + 0.9 * wLight) * (1 - 0.4 * winter), renderScale, min(ripple + body.loudness, 1.5))

        // Day and night blend from the world's light: in the dark the creature and its flora are
        // the only light there is.
        let dark = 1 - wLight
        U.daylight = SIMD4<Float>(wLight, dark, 0, 0)
        // Its own light, in its first hue: a moving lamp that lights the snow, flora and sand.
        let glowGene = Float(form.organGlow)
        let pulseLight = 1 + 0.35 * max(b.contraction, 0)
        let creatureI = (0.12 + 0.9 * dark) * (0.6 + 0.6 * glowGene) * pulseLight * (1 - 0.5 * Float(stage.planula))
        let lampColor = Color3.linear(g.hues[0], 0.55, 1) * 0.6 + SIMD3<Float>(0.3, 0.45, 0.5) * 0.4
        U.creatureLight = body.position.w(creatureI)
        U.creatureColor = lampColor.w(2.2 + 2.5 * b.R)
        var lights = FrameUniforms.six, colors = FrameUniforms.six
        if let world {
            withUnsafeMutableBytes(of: &lights) { lp in
                withUnsafeMutableBytes(of: &colors) { cp in
                    let l = lp.bindMemory(to: SIMD4<Float>.self), c = cp.bindMemory(to: SIMD4<Float>.self)
                    for (i, patch) in world.patches.prefix(6).enumerated() {
                        let base = Water.floor(x: patch.x, y: patch.y)
                        let lift = SIMD3<Float>(0, patch.kind == .plankton ? 1.4 : 0.4, 0)
                        let biomass = Float(patch.biomass)
                        let intensity = biomass * (0.05 + 0.5 * dark) * (1 - 0.7 * winter)
                        l[i] = (base + lift).w(intensity)
                        let kindColor = Flora.color(patch.kind)
                        c[i] = kindColor.w(1.2 + 1.5 * biomass)
                    }
                }
            }
        }
        U.floraLights = lights
        U.floraColors = colors
        U.flow = SIMD4<Float>(flow.wake, flow.vortex, body.burstAge, 0.25)
        U.wakeAxis = flow.wakeAxis.w(b.R)
        U.vortex = flow.vortexAt.w(0)
        U.surface = SIMD4<Float>(WaterSurface.y, WaterSurface.origin.x, WaterSurface.origin.y, WaterSurface.size)
        // Rack focus: close to the lens, the depth of field narrows and the world falls soft.
        let near = min(max((7 - focus) / 4, 0), 1)
        U.dof = SIMD4<Float>(focus, (1.2 + b.R) * (1 - 0.5 * near), 1 + 0.6 * near, 0)
        return U
    }

    /// Flora, oral arms and tentacles as camera-facing ribbons in one vertex and index buffer.
    /// Returns the index count.
    private func fillRibbons(state: CreatureState, genome: Genome, body: BodyModel, vertices: MTLBuffer, indices: MTLBuffer) -> Int {
        var w = RibbonWriter(vertices: vertices.contents().bindMemory(to: RibbonVertex.self, capacity: Self.maxRibbonVertices),
                             vertexCapacity: Self.maxRibbonVertices,
                             indices: indices.contents().bindMemory(to: UInt32.self, capacity: Self.maxRibbonIndices),
                             indexCapacity: Self.maxRibbonIndices, eye: body.camera.eye)
        glow.removeAll(keepingCapacity: true)
        let g = genome.body
        if let world = state.world, (body.cameraOverride == nil) {
            Flora.build(world: world, traces: state.traces, time: body.time, slosh: body.slosh, turbulence: body.turbulence, flow: flow,
                        tint: Color3.linear(g.hues[1], 0.6, 1), writer: &w, glow: &glow, scratch: &scratch)
        }
        let R = body.bell.R
        let grownT = Float(body.look.tentacleGate), grownO = Float(body.look.oralGate)
        let frill = Float(body.form?.frill ?? 0.5)
        let t = Float(body.time)
        let pigment = Float(body.look.pigment)
        // Smooth a chain with a Catmull-Rom spline, `per` points per segment.
        func smoothed(_ raw: [SIMD3<Float>], per: Int = 3) -> ArraySlice<SIMD3<Float>> {
            smooth.removeAll(keepingCapacity: true)
            for i in 0..<raw.count - 1 {
                let p0 = raw[max(i - 1, 0)], p1 = raw[i], p2 = raw[i + 1], p3 = raw[min(i + 2, raw.count - 1)]
                for k in 0..<per {
                    let u = Float(k) / Float(per), u2 = u * u, u3 = u2 * u
                    // Split into typed steps: as one expression it is too slow to type-check on CI.
                    let a: SIMD3<Float> = 2 * p1 + (p2 - p0) * u
                    let c2: SIMD3<Float> = 2 * p0 - 5 * p1 + 4 * p2 - p3
                    let c3: SIMD3<Float> = 3 * p1 - p0 - 3 * p2 + p3
                    let b: SIMD3<Float> = c2 * u2 + c3 * u3
                    smooth.append(0.5 * (a + b))
                }
            }
            smooth.append(raw[raw.count - 1])
            return smooth[...]
        }
        if grownO > 0.03 {
            // The oral arms are the hero: a voluminous, ruffled curtain glowing from within. Each
            // arm is a bright core with four frilled wings spiralling round it, about one and a half
            // turns down its length and slowly unwinding, each wing narrowing as it turns edge-on
            // to the lens; so the arm reads as twisting folds of tissue with depth, not a flat band.
            // (The frilled, crinkled edges themselves are cut in `ribbonFragment`.)
            let palette = Palette(hues: g.hues, saturation: g.saturation, dim: 1)
            let tinted = palette.arm * (0.75 + 0.25 * pigment)
            let armColor = tinted.w(1)
            let coreColor = (palette.bellGlow * 0.5 + tinted * 0.5).w(1)
            let wide = R * (0.13 + 0.06 * frill)
            let reach = R * (0.2 + 0.08 * frill)
            let turns: Float = 1.2 + 0.6 * frill
            let basis = body.bell.basis
            let eye = body.camera.eye
            let grown: Float = 0.4 + 0.6 * grownO
            for (k, arm) in body.oralArms.enumerated() where arm.points.count > 1 {
                let kf = Float(k)
                let theta = (kf + 0.5) / 4 * 2 * .pi
                let out0 = basis * SIMD3<Float>(cos(theta), 0, sin(theta))
                // Drawn a little apart, more toward the tips, so water shows between the arms
                // and they flare at the bottom. A view only: the chains themselves are unchanged.
                _ = smoothed(arm.points, per: 4)
                let n = smooth.count
                for i in 0..<n {
                    let f = Float(i) / Float(n - 1)
                    smooth[i] += out0 * (R * (0.03 + 0.24 * f * f))
                }
                let path = smooth[...]
                let start = path.startIndex
                // The core: a narrower, brighter column down the arm's middle.
                w.strand(path, kind: 1, id: Float(k * 5), color: coreColor, alpha: grownO, width: { f in
                    let ramp: Float = min(f * 6, 1)
                    let taper: Float = (1 - 0.6 * f) * (0.35 + 0.65 * ramp)
                    return wide * 0.5 * taper * grown
                })
                for layer in 0..<4 {
                    twisted.removeAll(keepingCapacity: true)
                    facing.removeAll(keepingCapacity: true)
                    let phase0: Float = Float(layer) * .pi / 2 + kf * 0.9
                    let drift: Float = t * 0.12 + kf * 1.3
                    for i in 0..<n {
                        let p = path[start + i]
                        let a = path[start + max(i - 1, 0)], b = path[start + min(i + 1, n - 1)]
                        let tangent = simd_normalize(b - a + SIMD3<Float>(0, 1e-6, 0))
                        var nrm: SIMD3<Float> = out0 - tangent * simd_dot(out0, tangent)
                        nrm = simd_length(nrm) > 1e-4 ? simd_normalize(nrm) : SIMD3<Float>(1, 0, 0)
                        let bin = simd_cross(tangent, nrm)
                        let f = Float(i) / Float(n - 1)
                        let sway: Float = 0.35 * sin(t * 0.21 + f * 3 + kf)
                        let phi: Float = phase0 + turns * 2 * .pi * f + drift + sway
                        let radial: SIMD3<Float> = nrm * cos(phi) + bin * sin(phi)
                        let toward = simd_dot(radial, simd_normalize(eye - p))
                        // 1 when the wing is broadside to the lens, 0.3 edge-on.
                        let face: Float = (max(1 - toward * toward, 0)).squareRoot()
                        let ramp: Float = min(f * 5, 1)
                        let r: Float = reach * (0.25 + 0.75 * ramp) * (1 - 0.3 * f) * (0.55 + 0.45 * face)
                        twisted.append(p + radial * r)
                        facing.append(0.3 + 0.7 * face)
                    }
                    let phase: Float = kf * 1.9 + Float(layer) * 2.3
                    let last = Float(n - 1)
                    w.strand(twisted[...], kind: 1, id: Float(k * 5 + 1 + layer), color: armColor, alpha: grownO, width: { f in
                        let wobble: Float = sin(f * 5.3 + phase) * sin(f * 3.1 - phase * 0.7)
                        let lobes: Float = 0.75 + 0.25 * wobble
                        let ramp: Float = min(f * 5, 1)
                        let taper: Float = (1 - 0.5 * f) * (0.3 + 0.7 * ramp * ramp * (3 - 2 * ramp))
                        let turn: Float = facing[min(Int(f * last + 0.5), facing.count - 1)]
                        return wide * lobes * taper * grown * turn
                    }, ruffle: { f, i in
                        let fi = Float(i)
                        let amp: Float = R * 0.09 * (0.5 + frill) * (0.3 + f)
                        // Crumpled frills: two frequencies, slow drift.
                        let a1: Float = sin(fi * 0.55 + t * 0.9 + phase) + 0.5 * sin(fi * 1.37 - t * 0.6 + phase * 1.7)
                        let b1: Float = sin(fi * 0.61 - t * 0.8 + phase * 0.7) + 0.5 * sin(fi * 1.21 + t * 0.5 + phase)
                        return (amp * a1, amp * b1)
                    })
                }
            }
        }
        if grownT > 0.03 {
            let width = max(R * 0.009, 0.006)
            // Thin glowing threads in the rim's hot colour.
            let threads = Palette(hues: g.hues, saturation: g.saturation, dim: 1).thread
            let c2 = threads.w(1), c1 = (threads * 0.85 + SIMD3<Float>(1, 0.5, 0.7) * 0.15).w(1)
            for (k, c) in body.tentacles.enumerated() where c.points.count > 1 {
                w.strand(smoothed(c.points), kind: 0, id: Float(k), color: k % 2 == 0 ? c2 : c1, alpha: min(grownT, 1),
                         width: { f in width * (1 - 0.55 * f) })
            }
        }
        return w.indexCount
    }

    /// Sparks from touch, and the light flecks of the trails it made on the seabed.
    private func fillSparks(state: CreatureState, body: BodyModel, buffer: MTLBuffer) -> Int {
        let out = buffer.contents().bindMemory(to: SparkInstance.self, capacity: Self.maxSparks)
        var n = 0
        let t = Float(body.time)
        for s in body.sparks where s.delay <= 0 && s.alpha > 0 && n < Self.maxSparks {
            let tw = 0.65 + 0.35 * sin(t * 9 + s.hue * 40)
            let c: SIMD3<Float> = switch s.tone {
            case 1: Color3.rgb(Double(0.08 + 0.04 * s.hue), 0.6, 1)
            case 2: Color3.rgb(Double(0.45 + 0.05 * s.hue), 0.7, 1)
            default: Color3.rgb(Double((0.95 - (s.hue + t * 0.35).truncatingRemainder(dividingBy: 1) * 0.85)), 0.75, 1)
            }
            out[n] = SparkInstance(position: s.p.w(0.02 * s.size), color: (c * min(s.alpha, 1) * tw * 1.6).w(0), velocity: s.v.w(0))
            n += 1
        }
        // Trails: a wake of comb-light flecks along a curve on the sand, shimmering.
        // Points of light from the flora: tips, plankton, spores.
        for p in glow where n < Self.maxSparks {
            out[n] = SparkInstance(position: p.position.w(p.size), color: p.color.w(0), velocity: SIMD4<Float>())
            n += 1
        }
        for trace in state.traces where trace.kind == .scribble && body.cameraOverride == nil {
            let v = Float(trace.variant % 1000) / 1000
            let base = tracePoint(trace)
            for i in 0..<18 where n < Self.maxSparks {
                let f = Float(i) / 17
                let p = base + SIMD3<Float>((f - 0.5) * 0.7, 0.03, sin(f * (4 + v * 5) + v * 6) * 0.12)
                let shimmer = 0.5 + 0.5 * sin(t * 2.2 - f * 9)
                let h = Double((f * 1.6 + t * 0.15).truncatingRemainder(dividingBy: 1))
                let c = Color3.rgb(0.95 - h * 0.85, 0.75, 1) * (0.3 + 0.6 * shimmer) * 0.6
                out[n] = SparkInstance(position: p.w(0.012), color: c.w(0), velocity: SIMD4<Float>())
                n += 1
            }
        }
        return n
    }

    private func tracePoint(_ t: Trace) -> SIMD3<Float> { Water.floor(x: t.x, y: t.y) }

    /// Beads (and stacks of them) first, then woven rings; returns both counts.
    private func fillObjects(state: CreatureState, genome: Genome, buffer: MTLBuffer) -> (beads: Int, rings: Int) {
        let out = buffer.contents().bindMemory(to: ObjectInstance.self, capacity: Self.maxObjects)
        let g = genome.body
        let now = state.tick
        var n = 0
        func age(_ t: Trace) -> Float { Float(max(0.5, 0.95 - Double(now - t.tick) / 86_400 * 0.05)) }
        for t in state.traces where (t.kind == .pebble || t.kind == .stack) && n < Self.maxObjects - 8 {
            let v = Float(t.variant % 1000) / 1000
            let base = tracePoint(t)
            let count = t.kind == .pebble ? 1 : 2 + Int(t.variant % 3)
            var y: Float = 0
            for i in 0..<count {
                let r = (t.kind == .pebble ? 0.07 + 0.05 * v : 0.09 - Float(i) * 0.015)
                let hue = Color3.rgb(g.hues[(i + Int(t.variant % 3)) % 3], 0.7, 1)
                let pos = base + SIMD3<Float>((v - 0.5) * Float(i) * 0.03, y + r, 0)
                y += r * 1.85
                let m = simd_float4x4(columns: (SIMD4<Float>(r, 0, 0, 0), SIMD4<Float>(0, r, 0, 0),
                                               SIMD4<Float>(0, 0, r, 0), pos.xyz1))
                out[n] = ObjectInstance(model: m, color: hue.w(0), params: SIMD4<Float>(v + Float(i) * 0.3, age(t), 0, 0))
                n += 1
            }
        }
        let beads = n
        for t in state.traces where t.kind == .nest && n < Self.maxObjects {
            let v = Float(t.variant % 1000) / 1000
            let hue = Color3.rgb(g.hues[Int(t.variant % 3)], 0.6, 1)
            let r: Float = 0.32 + 0.06 * v
            let pos = tracePoint(t) + SIMD3<Float>(0, 0.03, 0)
            let a = v * 6
            let m = simd_float4x4(columns: (SIMD4<Float>(r * cos(a), 0, r * sin(a), 0), SIMD4<Float>(0, r * 0.6, 0, 0),
                                           SIMD4<Float>(-r * sin(a), 0, r * cos(a), 0), pos.xyz1))
            out[n] = ObjectInstance(model: m, color: hue.w(1), params: SIMD4<Float>(v, age(t), 0, 0))
            n += 1
        }
        return (beads, n - beads)
    }
}

enum RendererError: Error { case setup(String) }

/// GPU frame time, written from Metal's completion thread and read on the main actor.
final class GPUTiming: @unchecked Sendable {
    private let lock = NSLock()
    private var last = 0.0
    private var samples: [Double] = []

    func record(_ seconds: Double) {
        lock.lock()
        last = seconds * 1000
        samples.append(last)
        if samples.count > 600 { samples.removeFirst() }
        lock.unlock()
    }

    /// Last frame, and the median and 95th percentile over recent frames, in milliseconds.
    var summary: (last: Double, median: Double, p95: Double) {
        lock.lock()
        defer { lock.unlock() }
        let s = samples.sorted()
        guard !s.isEmpty else { return (0, 0, 0) }
        return (last, s[s.count / 2], s[min(Int(Double(s.count) * 0.95), s.count - 1)])
    }

    func reset() {
        lock.lock()
        samples.removeAll()
        lock.unlock()
    }
}

// GPU-side layouts; must match the structs of the same name in Renderer.metal.
struct SparkInstance {
    var position: SIMD4<Float>
    var color: SIMD4<Float>
    var velocity: SIMD4<Float>
}

/// What the room gives the renderer each frame, as plain Metal values (no ARKit here, so the
/// macOS harness can fake it): the camera image, LiDAR depth, the environment probe, how the
/// image maps to the screen, the projection, and the light.
struct RoomInput {
    /// The camera image: luma (with `cameraChroma`) or RGB (without).
    var camera: MTLTexture
    var cameraChroma: MTLTexture?
    /// Depth in metres, aligned with the camera image.
    var depth: MTLTexture?
    /// A cube map of the room, for reflections.
    var environment: MTLTexture?
    /// From the view's normalized coordinates (0...1, y down) to the camera image's.
    var imageFromView: CGAffineTransform
    /// The camera's projection, in metres.
    var projection: simd_float4x4
    var metresPerUnit: Float
    /// Exposure for the creature, matched to the room's light.
    var exposure: Float
    var whiteBalance: SIMD3<Float>
    /// 0 a dark room, 1 a bright one.
    var ambientLight: Float
    /// 0 in the pool, 1 in the room.
    var blend: Float
    /// Whether the creature is drawn in the room's view yet (after the water has poured out).
    var creatureInRoom: Bool
    /// The waterline as the pool empties or refills, 0 (top) to 1.1 (all room).
    var pour: Float
    /// Objects (camera textures) to keep alive until the GPU is done.
    var keepAlive: [AnyObject] = []
}

/// Mirrors `RoomUniforms` in Renderer.metal and Room.metal.
struct RoomUniforms {
    var mode = SIMD4<Float>()
    var image0 = SIMD4<Float>()
    var image1 = SIMD4<Float>()
    var projZ = SIMD4<Float>()
    var ambient = SIMD4<Float>()
    var splash = SIMD4<Float>()

    init(room: RoomInput?, time: Float) {
        guard let room else { return }
        let t = room.imageFromView
        mode = SIMD4<Float>(room.creatureInRoom ? 1 : 0, room.pour, room.cameraChroma != nil ? 1 : 0, room.depth != nil ? 1 : 0)
        image0 = SIMD4<Float>(Float(t.a), Float(t.c), Float(t.tx), 0)
        image1 = SIMD4<Float>(Float(t.b), Float(t.d), Float(t.ty), 0)
        let p = room.projection
        projZ = SIMD4<Float>(p.columns.2.z, p.columns.3.z, room.metresPerUnit, room.environment != nil ? 1 : 0)
        ambient = room.whiteBalance.w(room.ambientLight)
        splash = SIMD4<Float>(1, 0.45, time, 0)
    }
}

/// Holds objects until a command buffer completes. Only released from the completion handler.
final class KeepAlive: @unchecked Sendable {
    private var objects: [AnyObject]
    init(_ objects: [AnyObject]) { self.objects = objects }
    func release() { objects.removeAll() }
}

struct ObjectInstance {
    var model: simd_float4x4
    var color: SIMD4<Float>
    var params: SIMD4<Float>
}
