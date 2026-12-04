import AppKit
import PhrenCore
import SwiftUI

// Renders the app's own World, BodyModel and shaders offscreen into PNG sheets, so visual
// changes can be checked without a device. Usage: Snapshot <out-dir> <metallib> [name]
// Writes <name>.png (four states), .close.png, .sleep.png, .strip.png (motion), .pulse.png (one
// beat), .touch.png (touch light), .genomes.png (six adults), .growth.png (maturity 0 to 5) and
// .egg.png (the hatch screen's egg).

let size = CGSize(width: 393, height: 852)
let args = CommandLine.arguments
let outDir = URL(fileURLWithPath: args[1], isDirectory: true)
let name = args.count > 3 ? args[3] : "phren"
try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
func out(_ suffix: String) -> URL { outDir.appending(path: name + suffix + ".png") }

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

/// A life that has been away and come back: awake, two days old, with some traces.
func awake(from m: Moment) -> Life {
    var life = Life.hatch(from: m)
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
final class Sim {
    let life: Life
    let body: BodyModel
    var date = Date(timeIntervalSince1970: 0)

    init(_ life: Life, seed: UInt64 = 7, maturity: Double = 3.5) {
        self.life = life
        body = BodyModel(seed: seed)
        body.sceneSize = size
        body.maturity = maturity
    }

    var center: CGPoint { CGPoint(x: body.position.x * size.width, y: body.position.y * size.height) }

    /// Runs `s` seconds at 60 Hz; `touch` is a scene point (0...1) or a function of time.
    func run(_ s: Double, touch: ((Double) -> CGPoint?)? = nil) {
        let n = Int((s * 60).rounded())
        for i in 0..<n {
            date += 1.0 / 60
            body.finger = touch?(Double(i) / 60)
            body.update(to: date, state: life.state, genome: life.genome)
        }
    }

    /// A point on the body, offset in body radii (screen axes), in scene coordinates.
    func onBody(_ dx: Double, _ dy: Double) -> CGPoint {
        CGPoint(x: (center.x + dx * body.bell.R) / size.width, y: (center.y + dy * body.bell.R) / size.height)
    }

    func image(scale: CGFloat = 1) -> CGImage {
        let r = ImageRenderer(content: World.scene(size: size, life: life, body: body))
        r.scale = scale
        return r.cgImage!
    }

    /// A close crop, centred a little below the bell so tentacles show.
    func close(scale: CGFloat = 2, half: Int = 260, below: Double = 0.35) -> CGImage {
        let c = CGPoint(x: center.x, y: center.y + body.bell.R * below)
        return crop(image(scale: scale), around: c, scale: scale, half: half)
    }
}

func crop(_ img: CGImage, around p: CGPoint, scale: CGFloat, half: Int) -> CGImage {
    let cx = Int(p.x * scale), cy = Int(p.y * scale)
    let x = min(max(0, cx - half), img.width - half * 2), y = min(max(0, cy - half), img.height - half * 2)
    return img.cropping(to: CGRect(x: x, y: y, width: half * 2, height: half * 2))!
}

/// Lays images out in rows of `columns`, on black, and writes a PNG.
func sheet(_ images: [CGImage], columns: Int? = nil, to url: URL) {
    let cols = columns ?? images.count
    let w = images.map(\.width).max()!, h = images.map(\.height).max()!, gap = 4
    let rows = (images.count + cols - 1) / cols
    let ctx = CGContext(data: nil, width: cols * (w + gap) - gap, height: rows * (h + gap) - gap, bitsPerComponent: 8,
                        bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(.black)
    ctx.fill(CGRect(x: 0, y: 0, width: ctx.width, height: ctx.height))
    for (i, img) in images.enumerated() {
        let col = i % cols, row = i / cols
        ctx.draw(img, in: CGRect(x: col * (w + gap), y: ctx.height - (row + 1) * (h + gap) + gap, width: img.width, height: img.height))
    }
    try! NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!.write(to: url)
    print("wrote", url.path)
}

MainActor.assumeIsolated {
    World.shaders = ShaderLibrary(url: URL(fileURLWithPath: args[2]))

    let hatched = Life.hatch(from: phone)
    let awakeLife = awake(from: phone)
    var asleep = Life.hatch(from: phone)
    try! asleep.record(.sessionEnded, at: 60)
    asleep.advance(to: 2 * 86_400)
    let other = awake(from: moment([0.78, 0.45, 0.33], unix: 1_796_440_000))
    var rough = awakeLife
    for i in 0..<6 { try! rough.record(.touch(Touch(.shake, strength: 1)), at: rough.state.tick + 2 + Int64(i) * 3) }
    rough.advance(to: rough.state.tick + 4)
    print("awake:", awakeLife.state.activity, "asleep:", asleep.state.activity, "other:", other.state.activity)

    // Four states: newly hatched, awake with a finger near, asleep, another genome.
    let a = Sim(hatched); a.run(4)
    let b = Sim(awakeLife); b.run(2); b.run(2) { _ in CGPoint(x: 0.5, y: 0.82) }
    let c = Sim(asleep); c.run(4)
    let d = Sim(other); d.run(4)
    sheet([a.image(), b.image(), c.image(), d.image()], to: out(""))
    sheet([a.close(scale: 3, half: 330)], to: out(".close"))
    sheet([c.close(scale: 3, half: 330)], to: out(".sleep"))

    // Motion: six frames 0.4 s apart (a finger to the left from the fourth), then rough handling.
    let m = Sim(hatched); m.run(4)
    var frames: [CGImage] = []
    for i in 0..<6 {
        if i > 0 { m.run(0.4) { _ in i >= 3 ? CGPoint(x: 0.2, y: 0.5) : nil } }
        frames.append(m.close())
    }
    let r = Sim(rough); r.run(4)
    r.body.react(to: .shake); r.run(0.35)
    frames.append(r.close())
    r.run(2.5)
    frames.append(r.close())
    sheet(frames, to: out(".strip"))

    // One beat: eight frames across a pulse, contraction then the slow relaxation.
    let pb = Sim(awakeLife); pb.run(4)
    while pb.body.pulsePhase > 0.05 { pb.run(1.0 / 60) }
    let period = 1 / max(pb.body.pulseRate, 0.1)
    var beat: [CGImage] = []
    for _ in 0..<8 {
        beat.append(pb.close(scale: 2, half: 230))
        pb.run(period / 8)
    }
    sheet(beat, to: out(".pulse"))
    print("pulse rate:", pb.body.pulseRate)

    // Touch: a poke and its burst draining back; a stroke; a hold and its release; a shake.
    var touch: [CGImage] = []
    let t = Sim(awakeLife); t.run(4)
    let pokeAt = t.onBody(0.35, -0.2)
    t.run(0.08) { _ in pokeAt }
    t.body.finger = pokeAt
    t.body.react(to: .poke)
    t.run(0.12)
    touch.append(t.close())
    for dt in [0.35, 0.6, 1.0, 1.6] { t.run(dt); touch.append(t.close()) }
    let s = Sim(awakeLife); s.run(4)
    let s0 = s.onBody(-0.2, -0.6)
    s.run(0.6) { tt in CGPoint(x: s0.x + 0.06 * tt / 0.6, y: s0.y + 0.12 * tt / 0.6) }
    touch.append(s.close())
    let h = Sim(awakeLife); h.run(4)
    let h0 = h.onBody(0.1, 0.1)
    h.run(2.2) { _ in h0 }
    touch.append(h.close())
    h.run(0.6) { _ in h0 }
    touch.append(h.close())
    h.body.finger = h0
    h.body.react(to: .hold)
    h.run(0.5)
    touch.append(h.close())
    let k = Sim(rough); k.run(4)
    k.body.finger = k.onBody(0, 0)
    k.body.react(to: .shake)
    k.run(0.3)
    touch.append(k.close())
    sheet(touch, columns: 5, to: out(".touch"))

    // Genomes: six moments, awake, close up.
    let moments: [Moment] = [
        phone,
        moment([0.78, 0.45, 0.33], unix: 1_796_440_000),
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
        let g = Sim(life, seed: UInt64(11 + i)); g.run(4)
        gens.append(g.close(scale: 2, half: 260))
    }
    sheet(gens, columns: 3, to: out(".genomes"))

    // Growth: planula, ephyra, young medusa, medusa, elder; the same genome, densely sampled.
    var growth: [CGImage] = []
    for mt in [0.0, 0.5, 0.9, 1.1, 1.4, 1.7, 2.0, 2.3, 2.6, 3.0, 3.5, 4.0, 4.5, 5.0] {
        let g = Sim(awakeLife, maturity: mt); g.run(4)
        growth.append(g.close(scale: 2, half: 230))
    }
    sheet(growth, columns: 7, to: out(".growth"))

    // The egg on the hatch screen, three moments.
    var eggs: [CGImage] = []
    for tt in [0.5, 2.0, 3.5] {
        let v = ZStack { Color.black; World.egg(side: 220, time: tt) }.frame(width: 260, height: 260)
        let rr = ImageRenderer(content: v)
        rr.scale = 2
        eggs.append(rr.cgImage!)
    }
    sheet(eggs, to: out(".egg"))
}
