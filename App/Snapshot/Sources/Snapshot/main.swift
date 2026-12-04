import AppKit
import Metal
import PhrenCore
import SwiftUI
import simd

// Renders the app's own BodyModel through the app's own 3D Renderer offscreen, into PNG sheets, so
// visual changes can be checked without a device; and measures GPU frame time at iPhone resolution.
// Usage: Snapshot <out-dir> <metallib> [name]
// Writes <name>.png (four states), .close.png (close-up with depth of field), .sleep.png,
// .strip.png (motion), .pulse.png (one beat), .touch.png, .genomes.png (six adults),
// .growth.png (maturity 0 to 5), .life.png (a real RulesV2 life from hatching to day 400),
// .world.png (summer, winter, grazed, lush), .tilt.png (the phone tilted and shaken) and
// .egg.png (the hatch screen's egg).
//
// The adult sheets use RulesV1 lives, which do not grow and so show the adult form; the life
// sheet uses real RulesV2 lives.

let args = CommandLine.arguments
let outDir = URL(fileURLWithPath: args[1], isDirectory: true)
let name = args.count > 3 ? args[3] : "phren"
try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
func out(_ suffix: String) -> URL { outDir.appending(path: name + suffix + ".png") }

/// iPhone 17 Pro Max class portrait resolution, in pixels.
let phoneSize = (w: 1320, h: 2868)

func moment(_ hues: [Double], sat: Double = 0.55, unix: Int64, bright: Double = 0.5) -> Moment {
    Moment(unixTime: unix, utcOffsetSeconds: 3600,
           palette: hues.enumerated().map { .init(hue: $1, saturation: sat, brightness: 0.6, weight: 0.4 - Double($0) * 0.1) },
           brightness: bright, loudness: nil)
}

let phone = Moment(
    unixTime: 1_796_385_011, utcOffsetSeconds: 3600,
    palette: [.init(hue: 0.091, saturation: 0.573, brightness: 0.665, weight: 0.358),
              .init(hue: 0.568, saturation: 0.331, brightness: 0.51, weight: 0.347),
              .init(hue: 0.07, saturation: 0.466, brightness: 0.562, weight: 0.19)],
    brightness: 0.519, loudness: nil)

/// A life that has been away and come back: awake, two days old, with some traces. RulesV1 unless
/// asked, so it is a grown medusa.
func awake(from m: Moment, rules: any LifeRules.Type = RulesV1.self) -> Life {
    var life = Life.hatch(from: m, rules: rules)
    try! life.record(.sessionEnded, at: 60)
    life.advance(to: 2 * 86_400 - 3 * 3600)
    try! life.record(.sessionBegan, at: 2 * 86_400 - 3 * 3600)
    for t in stride(from: Int64(600), to: 4000, by: 30) {
        var o = life
        o.advance(to: life.state.tick + t)
        if o.state.activity != .sleep && o.state.activity != .hide { return o }
    }
    life.advance(to: life.state.tick + 900)
    return life
}

@MainActor
final class Offscreen {
    let device: MTLDevice
    let renderer: Renderer
    var targets: [String: MTLTexture] = [:]

    init(library: URL) throws {
        guard let d = MTLCreateSystemDefaultDevice() else { throw RendererError.setup("no Metal device") }
        device = d
        renderer = try Renderer(device: d, library: try d.makeLibrary(URL: library), outputFormat: .rgba8Unorm)
    }

    func target(_ w: Int, _ h: Int) -> MTLTexture {
        let key = "\(w)x\(h)"
        if let t = targets[key] { return t }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = .shared
        let t = device.makeTexture(descriptor: d)!
        targets[key] = t
        return t
    }

    func frame(state: CreatureState, genome: Genome, body: BodyModel, w: Int, h: Int, wait: Bool = true,
               room: RoomInput? = nil) -> MTLTexture {
        let t = target(w, h)
        let cb = renderer.makeCommandBuffer()!
        renderer.encode(cb, state: state, genome: genome, body: body, output: t, room: room)
        cb.commit()
        if wait { cb.waitUntilCompleted() }
        return t
    }

    func image(_ t: MTLTexture, crop: CGRect? = nil) -> CGImage {
        let w = t.width, h = t.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        t.getBytes(&bytes, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        let img = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                          provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
        return crop.map { img.cropping(to: $0)! } ?? img
    }
}

@MainActor
final class Sim {
    /// The creature's state; tools may stage a copy (the world sheet does), the body only reads it.
    var state: CreatureState
    let genome: Genome
    let body: BodyModel
    var date = Date(timeIntervalSince1970: 0)

    init(_ life: Life, seed: UInt64 = 7, maturity: Double? = nil, framing: Float = 0) {
        state = life.state
        genome = life.genome
        body = BodyModel(seed: seed)
        body.aspect = Float(phoneSize.w) / Float(phoneSize.h)
        body.maturityOverride = maturity
        body.framing = framing
    }

    func run(_ s: Double, touch: ((Double) -> CGPoint?)? = nil) {
        let n = Int((s * 60).rounded())
        for i in 0..<n {
            date += 1.0 / 60
            body.finger = touch?(Double(i) / 60)
            body.update(to: date, state: state, genome: genome)
        }
    }

    /// Where a world point appears on screen (0...1, y down).
    func screen(_ p: SIMD3<Float>) -> CGPoint {
        let c = body.camera.viewProj * SIMD4<Float>(p, 1)
        return CGPoint(x: Double(c.x / c.w) * 0.5 + 0.5, y: 0.5 - Double(c.y / c.w) * 0.5)
    }

    /// A point on the bell, offset in bell radii in screen-ish axes.
    func onBody(_ dx: Float, _ dy: Float) -> CGPoint {
        screen(body.position + SIMD3<Float>(dx, -dy, 0) * body.bell.R)
    }
}

/// Renders full frames at phone resolution, or a square crop around the creature (for framed shots).
@MainActor
func shot(_ o: Offscreen, _ s: Sim, square: Bool = false) -> CGImage {
    let t = o.frame(state: s.state, genome: s.genome, body: s.body, w: phoneSize.w, h: phoneSize.h)
    guard square else { return o.image(t) }
    let c = s.screen(s.body.position - SIMD3<Float>(0, s.body.bell.R * 0.5, 0))
    let side = phoneSize.w
    let y = min(max(Int(c.y * Double(phoneSize.h)) - side / 2, 0), phoneSize.h - side)
    return o.image(t, crop: CGRect(x: 0, y: y, width: side, height: side))
}

/// Lays images out in rows of `columns`, scaled by `scale`, on black, and writes a PNG.
func sheet(_ images: [CGImage], columns: Int? = nil, scale: CGFloat = 0.5, to url: URL) {
    let cols = columns ?? images.count
    let w = Int(CGFloat(images.map(\.width).max()!) * scale), h = Int(CGFloat(images.map(\.height).max()!) * scale), gap = 4
    let rows = (images.count + cols - 1) / cols
    let ctx = CGContext(data: nil, width: cols * (w + gap) - gap, height: rows * (h + gap) - gap, bitsPerComponent: 8,
                        bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .high
    ctx.setFillColor(.black)
    ctx.fill(CGRect(x: 0, y: 0, width: ctx.width, height: ctx.height))
    for (i, img) in images.enumerated() {
        let col = i % cols, row = i / cols
        ctx.draw(img, in: CGRect(x: col * (w + gap), y: ctx.height - (row + 1) * (h + gap) + gap, width: w, height: h))
    }
    try! NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!.write(to: url)
    print("wrote", url.path)
}

MainActor.assumeIsolated {
    let libURL = URL(fileURLWithPath: args[2])
    World.shaders = ShaderLibrary(url: libURL)
    let o = try! Offscreen(library: libURL)
    print("MetalFX:", o.renderer.renderScale < 1 ? "requested" : "off")

    let hatched = Life.hatch(from: phone, rules: RulesV1.self)
    let awakeLife = awake(from: phone)
    // `render.sh dreams` renders only the dream sheets (DreamScenes.swift).
    if name == "dreams" { dreamSheets(o, life: awakeLife); return }
    var asleep = Life.hatch(from: phone, rules: RulesV1.self)
    try! asleep.record(.sessionEnded, at: 60)
    asleep.advance(to: 2 * 86_400)
    let other = awake(from: moment([0.78, 0.45, 0.33], unix: 1_796_440_000))
    var rough = awakeLife
    for i in 0..<6 { try! rough.record(.touch(Touch(.shake, strength: 1)), at: rough.state.tick + 2 + Int64(i) * 3) }
    rough.advance(to: rough.state.tick + 4)
    print("awake:", awakeLife.state.activity, "asleep:", asleep.state.activity, "other:", other.state.activity)

    // GPU time at phone resolution: 240 frames of the awake adult, pipelined three deep; at the
    // shipping render scale with MetalFX, then at native resolution for comparison.
    print("GPU:", o.device.name)
    for scale: Float in [1.0, 0.67] {
        o.renderer.renderScale = scale
        let timed = Sim(awakeLife); timed.run(3)
        for _ in 0..<30 { _ = o.frame(state: timed.state, genome: timed.genome, body: timed.body, w: phoneSize.w, h: phoneSize.h) }
        o.renderer.timing.reset()
        for _ in 0..<240 {
            timed.run(1.0 / 60)
            _ = o.frame(state: timed.state, genome: timed.genome, body: timed.body, w: phoneSize.w, h: phoneSize.h, wait: false)
        }
        _ = o.frame(state: timed.state, genome: timed.genome, body: timed.body, w: phoneSize.w, h: phoneSize.h)
        let g = o.renderer.timing.summary
        print(String(format: "GPU frame at %dx%d (render scale %.2f, MetalFX %@): median %.2f ms, p95 %.2f ms",
                     phoneSize.w, phoneSize.h, scale, o.renderer.usesMetalFX ? "on" : "off", g.median, g.p95))
    }

    // Four states: newly hatched (adult form by default), with a finger near, asleep, another genome.
    let a = Sim(hatched); a.run(4)
    let b = Sim(awakeLife); b.run(2); b.run(2) { _ in CGPoint(x: 0.5, y: 0.75) }
    let c = Sim(asleep); c.run(5)
    let d = Sim(other); d.run(4)
    sheet([shot(o, a), shot(o, b), shot(o, c), shot(o, d)], scale: 0.35, to: out(""))

    // Close-up, with depth of field and refraction.
    let cl = Sim(awakeLife, framing: 1); cl.run(4)
    sheet([shot(o, cl, square: true)], scale: 1, to: out(".close"))
    let sl = Sim(asleep, framing: 0.9); sl.run(5)
    sheet([shot(o, sl, square: true)], scale: 0.6, to: out(".sleep"))

    // Motion: six frames 0.4 s apart (a finger to the left from the fourth), then rough handling.
    let m = Sim(hatched, framing: 0.6); m.run(4)
    var frames: [CGImage] = []
    for i in 0..<6 {
        if i > 0 { m.run(0.4) { _ in i >= 3 ? CGPoint(x: 0.15, y: 0.45) : nil } }
        frames.append(shot(o, m, square: true))
    }
    let r = Sim(rough, framing: 0.6); r.run(4)
    r.body.react(to: .shake); r.run(0.35)
    frames.append(shot(o, r, square: true))
    r.run(2.5)
    frames.append(shot(o, r, square: true))
    sheet(frames, scale: 0.3, to: out(".strip"))

    // One beat: eight frames across a pulse.
    let pb = Sim(awakeLife, framing: 0.85); pb.run(4)
    while pb.body.pulsePhase > 0.05 { pb.run(1.0 / 60) }
    let period = 1 / max(pb.body.pulseRate, 0.1)
    var beat: [CGImage] = []
    for _ in 0..<8 {
        beat.append(shot(o, pb, square: true))
        pb.run(period / 8)
    }
    sheet(beat, scale: 0.3, to: out(".pulse"))
    print("pulse rate:", pb.body.pulseRate)

    // Touch: a poke and its burst draining back; a stroke; a hold and its release; a shake.
    var touch: [CGImage] = []
    let t = Sim(awakeLife, framing: 0.8); t.run(4)
    let pokeAt = t.onBody(0.35, -0.2)
    t.run(0.08) { _ in pokeAt }
    t.body.finger = pokeAt
    t.body.react(to: .poke)
    t.run(0.12)
    touch.append(shot(o, t, square: true))
    for dt in [0.35, 0.6, 1.0, 1.6] { t.run(dt); touch.append(shot(o, t, square: true)) }
    let s = Sim(awakeLife, framing: 0.8); s.run(4)
    let s0 = s.onBody(-0.3, -0.3)
    s.run(0.6) { tt in CGPoint(x: s0.x + 0.08 * tt / 0.6, y: s0.y + 0.04 * tt / 0.6) }
    touch.append(shot(o, s, square: true))
    let h = Sim(awakeLife, framing: 0.8); h.run(4)
    let h0 = h.onBody(0.1, -0.1)
    h.run(2.2) { _ in h0 }
    touch.append(shot(o, h, square: true))
    h.run(0.6) { _ in h0 }
    touch.append(shot(o, h, square: true))
    h.body.finger = h0
    h.body.react(to: .hold)
    h.run(0.5)
    touch.append(shot(o, h, square: true))
    let k = Sim(rough, framing: 0.8); k.run(4)
    k.body.finger = k.onBody(0, 0)
    k.body.react(to: .shake)
    k.run(0.3)
    touch.append(shot(o, k, square: true))
    sheet(touch, columns: 5, scale: 0.3, to: out(".touch"))

    // Six adult genomes.
    let moments: [Moment] = [
        moment([0.955, 0.8, 0.88], sat: 0.85, unix: 1_796_901_000, bright: 0.6),
        moment([0.62, 0.69, 0.56], sat: 0.7, unix: 1_796_902_000, bright: 0.55),
        moment([0.55, 0.6, 0.5], sat: 0.8, unix: 1_796_500_123, bright: 0.8),
        moment([0.95, 0.02, 0.12], sat: 0.7, unix: 1_796_611_777, bright: 0.3),
        moment([0.33, 0.25], sat: 0.4, unix: 1_796_722_000, bright: 0.6),
        moment([0.13, 0.6, 0.85], sat: 0.9, unix: 1_796_833_333, bright: 0.45),
    ]
    var gens: [CGImage] = []
    for (i, mo) in moments.enumerated() {
        let life = awake(from: mo)
        let f = Form(life.genome.body)
        print("genome \(i): aspect \(String(format: "%.2f", f.bellAspect)) cut \(String(format: "%.2f", f.marginCut)) tentacles \(f.tentacles) canals \(f.canals)\(f.branched ? " branched" : "") scallops \(f.scallops) frill \(String(format: "%.2f", f.frill)) gonad \(String(format: "%.2f", f.gonadShape))")
        let g = Sim(life, seed: UInt64(11 + i), framing: 0.8); g.run(4)
        gens.append(shot(o, g, square: true))
    }
    sheet(gens, columns: 3, scale: 0.4, to: out(".genomes"))

    // Growth: planula, ephyra, young medusa, medusa, elder; the same genome, densely sampled.
    var growth: [CGImage] = []
    for mt in [0.0, 0.5, 0.9, 1.1, 1.4, 1.7, 2.0, 2.3, 2.6, 3.0, 3.5, 4.0, 4.5, 5.0] {
        let g = Sim(awakeLife, maturity: mt, framing: 0.85); g.run(4)
        growth.append(shot(o, g, square: true))
    }
    sheet(growth, columns: 7, scale: 0.25, to: out(".growth"))

    // A real life (RulesV2): hatched as a cell, then lived day by day: mornings of light, music
    // and touch, a face now and then, and walks; rendered at days 0, 1, 5, 20, 60 and 400.
    var life = Life.hatch(from: phone)
    var lifeFrames: [CGImage] = []
    var lifeFull: [CGImage] = []
    var day = 0
    func live(until last: Int) {
        while day < last {
            let base = Int64(day) * 86_400
            var t = base + 8 * 3600
            func at(_ e: Event) { _ = try? life.record(e, at: t); t += 30 }
            func sense(_ c: Sense.Channel, _ k: String, _ l: Double) {
                if life.perceives(c, at: t) { at(.sensed(Sense(c, k, level: l))) }
            }
            at(.sessionBegan)
            sense(.light, "bright", 0.8)
            sense(.presence, "face", 0.7)
            if day % 2 == 0 { sense(.sound, "music", 0.6) }
            for i in 0..<5 { at(.touch(Touch(i % 3 == 2 ? .hold : .stroke, strength: 0.6))) }
            if day % 3 == 0 { sense(.motion, "walking", 0.5) }
            t += 1200
            at(.sessionEnded)
            life.advance(to: base + 86_400)
            day += 1
        }
    }
    for d in [0, 1, 5, 20, 60, 400] {
        live(until: d)
        let wake = life
        var shown = wake
        _ = try? shown.record(.sessionBegan, at: shown.state.tick + 60)
        shown.advance(to: shown.state.tick + 600)
        let g = shown.state.growth
        print(String(format: "day %3d: maturity %.2f phase %@ size %.2f tentacles %.2f organs %d pigment %.2f vivid %.2f",
                     d, g?.maturity ?? -1, "\(g?.phase ?? .cell)", g?.form.size ?? 0, g?.form.tentacleLength ?? 0,
                     g?.form.organs ?? 0, g?.form.pigment ?? 0, g?.form.combVividness ?? 0))
        let sim = Sim(shown, seed: 21, framing: 0.85); sim.run(4)
        lifeFrames.append(shot(o, sim, square: true))
        let wide = Sim(shown, seed: 21); wide.run(4)
        lifeFull.append(shot(o, wide))
        life = wake
    }
    sheet(lifeFrames, columns: 6, scale: 0.3, to: out(".life"))
    sheet(lifeFull, columns: 6, scale: 0.22, to: out(".life.wide"))

    // Its world: high summer and deep winter (a long absence), a grazed world and a lush one.
    // Summer and winter are real lives; grazed and lush stage the same 60-day life's patches.
    func lived(_ m: Moment, days: Int) -> Life {
        var l = Life.hatch(from: m)
        for d in 0..<days {
            let base = Int64(d) * 86_400
            _ = try? l.record(.sessionBegan, at: base + 9 * 3600)
            _ = try? l.record(.sensed(Sense(.light, "sun", level: 0.9)), at: base + 9 * 3600 + 30)
            _ = try? l.record(.touch(Touch(.stroke, strength: 0.6)), at: base + 9 * 3600 + 60)
            _ = try? l.record(.sessionEnded, at: base + 9 * 3600 + 900)
            l.advance(to: base + 86_400)
        }
        return l
    }
    let summerMoment = Moment(unixTime: 1_781_000_000, utcOffsetSeconds: 7200, palette: phone.palette, brightness: 0.6, loudness: nil)
    let winterMoment = Moment(unixTime: 1_797_000_000, utcOffsetSeconds: 3600, palette: phone.palette, brightness: 0.4, loudness: nil)
    var summer = lived(summerMoment, days: 40)
    _ = try? summer.record(.sessionBegan, at: summer.state.tick + 60); summer.advance(to: summer.state.tick + 600)
    var winter = lived(winterMoment, days: 40)
    winter.advance(to: winter.state.tick + 12 * 86_400)
    _ = try? winter.record(.sessionBegan, at: winter.state.tick + 60); winter.advance(to: winter.state.tick + 300)
    print(String(format: "summer: season %.2f winter %.2f light %.2f | winter: season %.2f winter %.2f light %.2f",
                 summer.state.world?.season ?? -1, summer.state.world?.winter ?? -1, summer.state.world?.light ?? -1,
                 winter.state.world?.season ?? -1, winter.state.world?.winter ?? -1, winter.state.world?.light ?? -1))
    var worldShots: [CGImage] = []
    for l in [summer, winter] { let s = Sim(l, seed: 5); s.run(4); worldShots.append(shot(o, s)) }
    for lush in [false, true] {
        let s = Sim(summer, seed: 5)
        if var w = s.state.world {
            for i in w.patches.indices {
                w.patches[i].biomass = lush ? 0.9 : 0.12
                w.patches[i].pressure = lush ? 0 : 0.9
                w.patches[i].substrate = lush ? 0.8 : 0.05
            }
            s.state.world = w
        }
        s.run(4)
        worldShots.append(shot(o, s))
    }
    sheet(worldShots, scale: 0.35, to: out(".world"))

    // Day and night: the same creature at noon and in a dark room (the world's light staged on a
    // copy of the state), wide and close.
    var dayNight: [CGImage] = []
    for light in [0.95, 0.04] {
        for framing: Float in [0, 0.8] {
            let s = Sim(summer, seed: 3, framing: framing)
            if var w = s.state.world { w.light = light; s.state.world = w }
            s.run(5)
            dayNight.append(shot(o, s, square: framing > 0))
        }
    }
    sheet([dayNight[0], dayNight[2]], scale: 0.35, to: out(".daynight"))
    sheet([dayNight[1], dayNight[3]], scale: 0.5, to: out(".daynight.close"))

    // Camera choreography: the wide shot over 50 seconds of an adult's day, one frame every 10 s.
    let cam = Sim(awakeLife, seed: 17); cam.run(2)
    var camFrames: [CGImage] = []
    for _ in 0..<6 {
        camFrames.append(shot(o, cam))
        cam.run(10)
    }
    sheet(camFrames, scale: 0.22, to: out(".camera"))

    // Wake and ripples: a pulse pushing the snow behind it, the surface rippling above, the
    // caustics bending on the sand. Close frames across two beats, then a wide frame of the surface.
    let wk = Sim(summer, seed: 4, framing: 0.55); wk.run(4)
    var wakeFrames: [CGImage] = []
    while wk.body.pulsePhase > 0.05 { wk.run(1.0 / 60) }
    let beatT = 1 / max(wk.body.pulseRate, 0.1)
    for _ in 0..<6 {
        wakeFrames.append(shot(o, wk, square: true))
        wk.run(beatT / 3)
    }
    sheet(wakeFrames, scale: 0.3, to: out(".wake"))
    let rp = Sim(summer, seed: 4); rp.run(3)
    rp.body.finger = rp.onBody(0, 0); rp.body.react(to: .poke); rp.body.finger = nil
    rp.run(0.8)
    let rippleA = shot(o, rp)
    rp.run(1.5)
    sheet([rippleA, shot(o, rp)], scale: 0.35, to: out(".ripple"))

    // Every kind of flora, lush, on one seabed.
    let fl = Sim(summer, seed: 6)
    if var w = fl.state.world {
        let kinds: [PhrenCore.World.Flora] = [.algae, .moss, .plankton, .reef, .bloom, .lace]
        for i in w.patches.indices {
            w.patches[i].kind = kinds[i % kinds.count]
            w.patches[i].biomass = 0.85
            w.patches[i].pressure = 0
            w.patches[i].substrate = 0.5
            w.patches[i].x = 0.1 + 0.8 * Double(i) / 5
            w.patches[i].y = 0.7 + 0.1 * Double(i % 2)
        }
        fl.state.world = w
    }
    fl.run(4)
    var floraShots = [shot(o, fl)]
    if var w = fl.state.world { w.light = 0.04; fl.state.world = w }
    fl.run(1)
    floraShots.append(shot(o, fl))
    sheet(floraShots, scale: 0.35, to: out(".flora"))

    // Tilt: the phone level, tipped right, held, tipped back and left, then shaken.
    let tl = Sim(summer, seed: 9, framing: 0.3); tl.run(3)
    var tilts: [CGImage] = []
    let poses: [(SIMD3<Double>, Double, Double)] = [
        (SIMD3(0, -0.8, -0.6), 0, 0), (SIMD3(0.5, -0.65, -0.55), 0, 0.5), (SIMD3(0.5, -0.65, -0.55), 0, 1.5),
        (SIMD3(-0.45, -0.7, -0.55), 0, 0.5), (SIMD3(0, -0.8, -0.6), 1.2, 0.4), (SIMD3(0, -0.8, -0.6), 0, 2.0),
    ]
    tl.body.ambient = Ambient(gravity: SIMD3(0, -0.8, -0.6), shake: 0, loudness: 0, face: false)
    tl.run(2)
    for (g, shake, secs) in poses {
        tl.body.ambient = Ambient(gravity: g, shake: shake, loudness: 0.3, face: false)
        tl.run(max(secs, 1.0 / 60))
        tilts.append(shot(o, tl, square: true))
    }
    sheet(tilts, scale: 0.3, to: out(".tilt"))

    renderReferenceScenes(o, out: out)

    // Into the room: the creature over a synthetic room with depth (ARKit can't run here).
    renderRoomScenes(o, life: awakeLife, out: out)

    // The egg on the hatch screen, three moments.
    var eggs: [CGImage] = []
    for tt in [0.5, 2.0, 3.5] {
        let v = ZStack { Color.black; World.egg(side: 220, time: tt) }.frame(width: 260, height: 260)
        let rr = ImageRenderer(content: v)
        rr.scale = 2
        eggs.append(rr.cgImage!)
    }
    sheet(eggs, scale: 1, to: out(".egg"))

    // Body language and the light language (ExpressionScenes.swift).
    expressionSheets(o, life: awakeLife)

    // Dreams, played as light (DreamScenes.swift).
    dreamSheets(o, life: awakeLife)
}
