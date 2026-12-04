import PhrenCore
import SwiftUI

/// Draws the scene. The world (depth, drifting motes, the light pool, the things it made) is drawn
/// here with a Canvas; the body is a Metal layer effect over it (`Creature.metal`), so the body
/// can bend the world behind it like glass.
@MainActor
enum World {
    /// Where the shaders come from. The app uses the default library; tools may load another.
    static var shaders: ShaderLibrary = .default

    static func bodyRadius(size: CGSize, genome: Genome) -> CGFloat {
        min(size.width, size.height) * (0.16 + 0.1 * genome.body.size)
    }

    static func isOnBody(_ point: CGPoint, size: CGSize, life: Life, body: BodyModel) -> Bool {
        let r = bodyRadius(size: size, genome: life.genome) * 1.3
        let dx = (point.x - body.position.x) * size.width
        let dy = (point.y - body.position.y) * size.height
        return dx * dx + dy * dy < r * r
    }

    static func hue(_ h: Double, s: Double, b: Double, a: Double = 1) -> Color {
        Color(hue: h, saturation: s, brightness: b, opacity: a)
    }

    /// HSB to linear-ish RGB components, for the shader.
    static func rgb(_ h: Double, _ s: Double, _ v: Double) -> (Float, Float, Float) {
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
        return (Float(r), Float(g), Float(b))
    }

    // MARK: The body

    /// The Metal layer effect that draws the body over the world.
    static func creature(size: CGSize, life: Life, body: BodyModel) -> Shader {
        shaders.creature(.floatArray(parameters(size: size, life: life, body: body)))
    }

    static func parameters(size: CGSize, life: Life, body: BodyModel) -> [Float] {
        let g = life.genome.body
        let s = life.state
        let p = s.pressures
        let sleeping = s.activity == .sleep
        let hiding = s.activity == .hide
        let r = bodyRadius(size: size, genome: life.genome) * (hiding ? 0.84 : 1)
        let breath = 1 + sin(body.breathPhase) * (sleeping ? 0.035 : 0.022)
        let sy = (sleeping ? 0.86 : 1) * (1 - body.squash) * breath
        let sx = (sleeping ? 1.08 : 1) * (1 + body.squash * 0.6) * (2 - breath)
        // Skin, depth and light: its three colors from the hatching moment.
        let h0 = rgb(g.hues[0], g.saturation * 0.85, min(g.lightness + 0.2, 1))
        let h1 = rgb(g.hues[1], min(g.saturation + 0.1, 1), g.lightness * 0.7)
        let h2 = rgb(g.hues[2], 0.55, 1)
        let ripples = g.ripplePhases + Array(repeating: 0.0, count: max(0, 4 - g.ripplePhases.count))
        return [
            Float(body.position.x * size.width), Float(body.position.y * size.height),
            Float(r), Float(sx), Float(sy), Float(body.time),
            h0.0, h0.1, h0.2, h1.0, h1.1, h1.2, h2.0, h2.1, h2.2,
            Float(g.translucency), Float(g.glow), Float(g.wobble), Float(g.roundness),
            Float(ripples[0]), Float(ripples[1]), Float(ripples[2]), Float(ripples[3]),
            Float(p.arousal), Float(p.valence), Float(p.warmth), Float(p.unease),
            Float(body.look.dx), Float(body.look.dy),
            Float(body.blink), sleeping ? 1 : 0, Float(g.eyeSpacing), Float(g.eyeSize),
            s.isNight ? 1 : 0, Float(p.fatigue), Float(body.flinch),
        ]
    }

    // MARK: The world

    static func draw(in ctx: inout GraphicsContext, size: CGSize, life: Life, body: BodyModel) {
        let g = life.genome.body
        let s = life.state
        let night = s.isNight
        let dim = night ? 0.55 : 1.0

        // Depth: a dark water-like column tinted by its second hue, lighter far above.
        ctx.fill(
            Path(CGRect(origin: .zero, size: size)),
            with: .linearGradient(
                Gradient(stops: [
                    .init(color: hue(g.hues[1], s: 0.45, b: 0.13 * dim), location: 0),
                    .init(color: hue(g.hues[1], s: 0.5, b: 0.06 * dim), location: 0.45),
                    .init(color: hue(g.hues[2], s: 0.4, b: 0.025 * dim), location: 1),
                ]),
                startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))

        // A faint shaft of light from above.
        ctx.drawLayer { layer in
            layer.addFilter(.blur(radius: size.width * 0.18))
            var shaft = Path()
            let top = size.width * (0.42 + 0.05 * sin(body.time * 0.05))
            shaft.move(to: CGPoint(x: top - size.width * 0.12, y: -20))
            shaft.addLine(to: CGPoint(x: top + size.width * 0.14, y: -20))
            shaft.addLine(to: CGPoint(x: size.width * 0.78, y: size.height * 0.95))
            shaft.addLine(to: CGPoint(x: size.width * 0.22, y: size.height * 0.95))
            shaft.closeSubpath()
            layer.fill(shaft, with: .color(hue(g.hues[1], s: 0.25, b: 0.9, a: 0.05 * dim)))
        }

        // A soft floor far below, where things settle.
        ctx.fill(
            Path(CGRect(x: 0, y: size.height * 0.6, width: size.width, height: size.height * 0.4)),
            with: .linearGradient(
                Gradient(colors: [.clear, hue(g.hues[0], s: 0.3, b: 0.12 * dim, a: 0.55)]),
                startPoint: CGPoint(x: 0, y: size.height * 0.6), endPoint: CGPoint(x: 0, y: size.height)))

        // Motes drifting in the deep, at three depths.
        drawMotes(in: &ctx, size: size, genome: life.genome, time: body.time, dim: dim)

        // The ground it rests on, lit by its own glow.
        let r = bodyRadius(size: size, genome: life.genome)
        let center = CGPoint(x: body.position.x * size.width, y: body.position.y * size.height)
        let groundY = center.y + r * 1.05
        ctx.drawLayer { layer in
            layer.addFilter(.blur(radius: r * 0.5))
            let pool = CGRect(x: center.x - r * 1.9, y: groundY - r * 0.28, width: r * 3.8, height: r * 0.56)
            layer.fill(
                Path(ellipseIn: pool),
                with: .color(hue(g.hues[2], s: 0.5, b: 0.9, a: (0.08 + 0.14 * g.glow) * (0.5 + s.pressures.warmth))))
            let shadow = CGRect(x: center.x - r * 0.85, y: groundY - r * 0.1, width: r * 1.7, height: r * 0.22)
            layer.fill(Path(ellipseIn: shadow), with: .color(.black.opacity(0.45)))
        }

        for trace in s.traces {
            drawTrace(trace, in: &ctx, size: size, genome: life.genome, now: s.tick, time: body.time)
        }

        // Vignette: the edges of the glass.
        ctx.fill(
            Path(CGRect(origin: .zero, size: size)),
            with: .radialGradient(
                Gradient(colors: [.clear, .clear, .black.opacity(0.55)]),
                center: CGPoint(x: size.width / 2, y: size.height * 0.55),
                startRadius: 0, endRadius: max(size.width, size.height) * 0.75))
    }

    static func drawMotes(in ctx: inout GraphicsContext, size: CGSize, genome: Genome, time: Double, dim: Double) {
        let g = genome.body
        for i in 0..<46 {
            let seed = Double(i) * 12.9898
            let fx = (sin(seed) * 43_758.5453).truncatingRemainder(dividingBy: 1)
            let fy = (sin(seed * 1.7) * 24_634.6345).truncatingRemainder(dividingBy: 1)
            let depth = Double(i % 3) / 2  // 0 far, 1 near
            let speed = 0.004 + 0.01 * depth
            let x = (abs(fx) + sin(time * 0.05 + seed) * 0.03).truncatingRemainder(dividingBy: 1)
            let y = (abs(fy) - time * speed).truncatingRemainder(dividingBy: 1)
            let pt = CGPoint(x: x * size.width, y: (y < 0 ? y + 1 : y) * size.height)
            let rr = 0.6 + 1.6 * depth
            let twinkle = 0.5 + 0.5 * sin(time * (0.4 + depth) + seed)
            ctx.fill(
                Path(ellipseIn: CGRect(x: pt.x - rr, y: pt.y - rr, width: rr * 2, height: rr * 2)),
                with: .color(hue(g.hues[i % 3], s: 0.25, b: 1, a: (0.05 + 0.12 * depth) * (0.5 + 0.5 * twinkle) * dim)))
        }
    }

    // MARK: Things it made

    static func drawTrace(
        _ t: Trace, in ctx: inout GraphicsContext, size: CGSize, genome: Genome, now: Int64, time: Double
    ) {
        let g = genome.body
        let c = CGPoint(x: t.x * size.width, y: t.y * size.height)
        let unit = min(size.width, size.height) * 0.02
        let v = Double(t.variant % 1000) / 1000
        let h = g.hues[Int(t.variant % 3)]
        // Older things dim a little, but never vanish while they are kept.
        let age = Double(now - t.tick) / 86_400
        let a = max(0.45, 0.9 - age * 0.05)
        let glow = 0.5 + 0.5 * sin(time * 0.5 + v * 6)

        func stone(_ center: CGPoint, _ w: CGFloat, _ hgt: CGFloat, _ hueValue: Double) {
            let rect = CGRect(x: center.x - w, y: center.y - hgt, width: w * 2, height: hgt * 2)
            ctx.fill(
                Path(ellipseIn: rect.offsetBy(dx: 0, dy: hgt * 0.5).insetBy(dx: w * 0.1, dy: hgt * 0.35)),
                with: .color(.black.opacity(0.35 * a)))
            ctx.fill(
                Path(ellipseIn: rect),
                with: .radialGradient(
                    Gradient(colors: [
                        hue(hueValue, s: g.saturation * 0.35, b: 0.85, a: a),
                        hue(hueValue, s: g.saturation * 0.7, b: 0.45, a: a),
                        hue(hueValue, s: g.saturation * 0.8, b: 0.2, a: a),
                    ]),
                    center: CGPoint(x: center.x - w * 0.35, y: center.y - hgt * 0.45),
                    startRadius: 0, endRadius: w * 1.4))
            let glint = CGRect(x: center.x - w * 0.5, y: center.y - hgt * 0.62, width: w * 0.35, height: hgt * 0.22)
            ctx.fill(Path(ellipseIn: glint), with: .color(.white.opacity(0.35 * a)))
        }

        func luminous(_ path: Path, width: CGFloat) {
            ctx.drawLayer { layer in
                layer.addFilter(.blur(radius: width * 2.2))
                layer.stroke(
                    path, with: .color(hue(h, s: 0.6, b: 1, a: a * (0.35 + 0.25 * glow))),
                    style: .init(lineWidth: width * 2.5, lineCap: .round, lineJoin: .round))
            }
            ctx.stroke(
                path, with: .color(hue(h, s: 0.3, b: 1, a: a * 0.85)),
                style: .init(lineWidth: width, lineCap: .round, lineJoin: .round))
        }

        switch t.kind {
        case .pebble:
            let w = unit * (0.9 + 0.7 * v)
            stone(c, w, w * 0.7, h)
        case .stack:
            let count = 2 + Int(t.variant % 3)
            for i in 0..<count {
                let w = unit * (1.35 - Double(i) * 0.25)
                let y = c.y - Double(i) * unit * 1.05
                stone(CGPoint(x: c.x + (v - 0.5) * unit * Double(i) * 0.6, y: y), w, w * 0.62, g.hues[(i + Int(t.variant % 3)) % 3])
            }
        case .nest:
            // A woven ring of glowing threads, seen from a little above.
            var nest = Path()
            for i in 0..<16 {
                let a0 = Double(i) / 16 * 2 * .pi + v * 6
                let a1 = a0 + 1.9 + v
                let r0 = unit * (2.3 + 0.35 * sin(Double(i) * 1.7))
                let r1 = unit * (2.3 + 0.35 * cos(Double(i) * 2.3))
                nest.move(to: CGPoint(x: c.x + cos(a0) * r0, y: c.y + sin(a0) * r0 * 0.42))
                nest.addQuadCurve(
                    to: CGPoint(x: c.x + cos(a1) * r1, y: c.y + sin(a1) * r1 * 0.42),
                    control: CGPoint(
                        x: c.x + cos((a0 + a1) / 2) * unit * 3.1, y: c.y + sin((a0 + a1) / 2) * unit * 1.25))
            }
            ctx.fill(
                Path(ellipseIn: CGRect(x: c.x - unit * 1.8, y: c.y - unit * 0.6, width: unit * 3.6, height: unit * 1.2)),
                with: .color(.black.opacity(0.3 * a)))
            luminous(nest, width: max(unit * 0.1, 0.7))
        case .scribble:
            // A trail of light, like something drawn with a fingertip of glow.
            var line = Path()
            let start = CGPoint(x: c.x - unit * 3, y: c.y)
            line.move(to: start)
            var prev = start
            for i in 1...5 {
                let x = start.x + Double(i) * unit * 1.2
                let y = c.y + sin(Double(i) * (1.1 + v * 2.2)) * unit * 1.1
                let next = CGPoint(x: x, y: y)
                line.addQuadCurve(
                    to: next,
                    control: CGPoint(x: (prev.x + next.x) / 2, y: prev.y + (v - 0.5) * unit * 2.2))
                prev = next
            }
            luminous(line, width: max(unit * 0.22, 1))
        }
    }
}
