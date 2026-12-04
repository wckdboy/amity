import PhrenCore
import SwiftUI

/// Comb jelly. The world (deep water, marine snow, the things it made, its trailing tentacles,
/// sparks of its light) is drawn under the body; the body is a Metal layer effect over it
/// (`Creature.metal`): nearly invisible glass, defined by how it bends the world, with comb rows
/// that break light into travelling rainbows.
///
/// Shared with the offscreen harness in `App/Snapshot`, so it must stay free of UIKit.
@MainActor
enum World {
    /// Where the shaders come from. The app uses the default library; tools may load another.
    static var shaders: ShaderLibrary = .default

    static func isOnBody(_ point: CGPoint, size: CGSize, life: Life, body: BodyModel) -> Bool {
        let (a, c) = body.axes
        let r = max(a, c) * 1.35
        let dx = (point.x - body.position.x) * size.width
        let dy = (point.y - body.position.y) * size.height
        return dx * dx + dy * dy < r * r
    }

    static func hue(_ h: Double, s: Double, b: Double, a: Double = 1) -> Color {
        Color(hue: h, saturation: s, brightness: b, opacity: a)
    }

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

    // MARK: The scene

    /// The whole scene for one frame: water, the drawn world, and the glass body over both.
    static func scene(size: CGSize, life: Life, body: BodyModel) -> some View {
        Canvas { ctx, sz in draw(in: &ctx, size: sz, life: life, body: body) }
            .frame(width: size.width, height: size.height)
        .layerEffect(creature(size: size, life: life, body: body), maxSampleOffset: CGSize(width: 48, height: 48))
    }

    // MARK: The body

    static func creature(size: CGSize, life: Life, body: BodyModel) -> Shader {
        shaders.creature(.floatArray(parameters(size: size, life: life, body: body)))
    }

    /// Everything the shader needs that does not vary per pixel. The order must match `unpack`
    /// in `Creature.metal`; `maturity` stays last.
    static func parameters(size: CGSize, life: Life, body: BodyModel) -> [Float] {
        let g = life.genome.body
        let form = body.form ?? Form(g)
        let s = life.state
        let p = s.pressures
        let m = body.maturity
        let sleeping = s.activity == .sleep
        let hiding = s.activity == .hide
        let shrink = (hiding ? 0.86 : 1) * (1 - 0.12 * p.unease)
        let (a0, c0) = body.axes
        let a = a0 * shrink, c = c0 * shrink
        let breath = 1 + sin(body.breathPhase) * (sleeping ? 0.03 : 0.02)
        let sy = (1 - body.squash) * breath
        let sx = (1 + body.squash * 0.6) * (2 - breath)
        let h0 = rgb(g.hues[0], min(g.saturation + 0.15, 1), 1)
        let h1 = rgb(g.hues[1], min(g.saturation + 0.25, 1), 1)
        let h2 = rgb(g.hues[2], min(g.saturation + 0.2, 1), 1)
        let ripples = g.ripplePhases + Array(repeating: 0.0, count: max(0, 4 - g.ripplePhases.count))
        let tau = body.tilt * 1.2
        let ct = cos(tau), st = sin(tau)
        let tau2 = 2 * Double.pi

        let light = (0.35 + 0.65 * p.arousal + 0.2 * p.curiosity) * (1 - 0.9 * (sleeping ? 1 : 0)) * (s.isNight ? 0.55 : 1)
        let organGain = 3 * (0.25 + 0.6 * form.organGlow) * (0.4 + 0.9 * p.warmth) * (0.55 + 0.45 * p.valence)
            * (1 - 0.45 * p.unease) * (sleeping ? 0.55 : 1) * (0.4 + 0.6 * m)

        var v: [Float] = []
        v.reserveCapacity(96)
        func put(_ xs: Double...) { for x in xs { v.append(Float(x)) } }
        put(body.position.x * size.width, body.position.y * size.height, a, c, sx, sy, body.time)
        v += [h0.0, h0.1, h0.2, h1.0, h1.1, h1.2, h2.0, h2.1, h2.2]
        put(cos(body.heading), sin(body.heading), ct, st)
        put(form.taper * m, form.flare * m, form.cleft * m, form.jiggle, ripples[1] * tau2, ripples[2] * tau2)
        put(Double(form.rows), form.plates, form.plateWidth, form.rowStart, form.rowEnd)
        put(body.spin + ripples[0] * tau2, body.combPhase, 1 + 1.7 * p.arousal, light, p.valence, p.unease, body.scatter)
        put(sleeping ? 1 : 0, s.isNight ? 1 : 0, body.flinch, body.breathPhase, p.warmth, p.arousal, p.curiosity)
        put(form.milk, organGain, form.organGlow)

        // Organs, in body units (x, y over c; z over a), with how the view ray crosses them.
        let us = 1 - 0.3 * p.unease
        let organs: [(Double, Double, Double, Double, Double, Double)] = [
            (0, form.pharynxWidth * 0.75 * us, 0, form.pharynxWidth * 1.45 * us, 0.62 - form.pharynxLength, form.pharynxLength),
            (0, form.stomachSize * us, 0, form.stomachSize * 0.9 * us, form.stomachAt, form.stomachSize * 0.8),
            (form.bulbOut, 0.09 * us, 0, 0.09, form.bulbAt, 0.3),
            (0, 0.05, 0, 0.05, -0.9, 0.05),
        ]
        for (mx, sgx, my, sgy, mz, sgz) in organs {
            let ky = ct / (c * sgy), kz = st / (a * sgz)
            let invAlpha = 1 / (ky * ky + kz * kz)
            put(mx, 1 / sgx, my, 1 / sgy, mz, 1 / sgz, ky, kz, invAlpha, (Double.pi * invAlpha).squareRoot() / c)
        }
        put(body.burstAlong, body.burstAcross, body.burstAge, body.burstStrength, body.burstWarm)
        put(body.strokeAt, body.strokeLevel, body.strokePhase)
        put(body.hold, body.holdPulse)

        // The water: gradient from the second hue, five drifting shafts of light from above.
        let dim = s.isNight ? 0.6 : 1.0
        let wh = g.hues[1]
        for (sat, b) in [(0.55, 0.11 * dim), (0.6, 0.04 * dim), (0.5, 0.015 * dim), (0.2, 1.0)] {
            let c = rgb(wh, sat, b)
            v += [c.0, c.1, c.2]
        }
        put(size.height)
        for i in 0..<5 {
            let fi = Double(i)
            put(size.width * (0.15 + 0.18 * fi + 0.04 * sin(body.time * 0.07 + fi * 1.7)) + 2)
        }
        for i in 0..<5 {
            let fi = Double(i)
            put((0.035 + 0.025 * sin(body.time * 0.21 + fi * 2.3)) * dim)
        }
        put(m)
        return v
    }

    // MARK: The world

    static func draw(in ctx: inout GraphicsContext, size: CGSize, life: Life, body: BodyModel) {
        let g = life.genome.body
        let s = life.state
        let dim = s.isNight ? 0.6 : 1.0

        drawSnow(in: &ctx, size: size, time: body.time, dim: dim)

        // Its own light on the water around it, warm when it is warm.
        let r = max(body.axes.a, body.axes.c)
        let center = CGPoint(x: body.position.x * size.width, y: body.position.y * size.height)
        let pool = (0.05 + 0.1 * g.glow) * (0.4 + s.pressures.warmth + 0.6 * body.hold)
        ctx.fill(
            Path(ellipseIn: CGRect(x: center.x - r * 2, y: center.y - r * 2, width: r * 4, height: r * 4)),
            with: .radialGradient(
                Gradient(colors: [hue(g.hues[0], s: 0.6, b: 1, a: pool), hue(g.hues[0], s: 0.6, b: 1, a: pool * 0.4), .clear]),
                center: center, startRadius: 0, endRadius: r * 2))

        for trace in s.traces {
            drawTrace(trace, in: &ctx, size: size, genome: life.genome, now: s.tick, time: body.time, dim: dim)
        }

        drawTentacles(in: &ctx, life: life, body: body)
        drawSparks(in: &ctx, body: body)
    }

    static func drawSnow(in ctx: inout GraphicsContext, size: CGSize, time: Double, dim: Double) {
        for i in 0..<70 {
            let seed = Double(i) * 12.9898
            let fx = abs((sin(seed) * 43_758.5453).truncatingRemainder(dividingBy: 1))
            let fy = abs((sin(seed * 1.7) * 24_634.6345).truncatingRemainder(dividingBy: 1))
            let depth = Double(i % 3) / 2
            let speed = 0.003 + 0.008 * depth
            let x = (fx + sin(time * 0.09 + seed) * 0.02).truncatingRemainder(dividingBy: 1)
            var y = (fy + time * speed).truncatingRemainder(dividingBy: 1)
            if y < 0 { y += 1 }
            let pt = CGPoint(x: x * size.width, y: y * size.height)
            let rr = 0.4 + 1.1 * depth
            ctx.fill(
                Path(ellipseIn: CGRect(x: pt.x - rr, y: pt.y - rr * 0.8, width: rr * 2, height: rr * 1.6)),
                with: .color(.white.opacity((0.04 + 0.1 * depth) * dim)))
        }
    }

    /// The two tentacles: fine glass threads, fringed with tentilla that curl. The body model keeps
    /// them outside the body's outline; they fade in from the sheath.
    static func drawTentacles(in ctx: inout GraphicsContext, life: Life, body: BodyModel) {
        let g = life.genome.body
        let p = life.state.pressures
        let form = body.form ?? Form(g)
        let r = body.radius
        let m = body.maturity
        guard m > 0.05 else { return }
        for (k, tentacle) in body.tentacles.enumerated() {
            let pts = tentacle.points
            guard pts.count > 3 else { continue }
            var line = Path()
            line.move(to: pts[0])
            for i in 1..<pts.count - 1 {
                let mid = CGPoint(x: (pts[i].x + pts[i + 1].x) / 2, y: (pts[i].y + pts[i + 1].y) / 2)
                line.addQuadCurve(to: mid, control: pts[i])
            }
            var fringe = Path()
            let curl = 0.6 + 1.6 * p.unease
            for i in stride(from: 2, to: pts.count - 1, by: form.fringeEvery) {
                let a = pts[i], b = pts[i + 1]
                let dx = b.x - a.x, dy = b.y - a.y
                let len = max((dx * dx + dy * dy).squareRoot(), 0.001)
                let nx = -dy / len, ny = dx / len
                let fi = Double(i) / Double(pts.count)
                let side: Double = (i / form.fringeEvery) % 2 == 0 ? 1 : -1
                let l = r * form.fringeLength * body.reach * (1 - fi * 0.55)
                let sway = sin(body.time * 1.7 + Double(i) * 0.9 + Double(k) * 2)
                let tip = CGPoint(x: a.x + nx * side * l + dx / len * l * 0.6 * (1 + 0.3 * sway),
                                  y: a.y + ny * side * l + dy / len * l * 0.6 * (1 + 0.3 * sway))
                let ctrl = CGPoint(x: a.x + nx * side * l * 0.9 - dx / len * l * 0.2 * curl,
                                   y: a.y + ny * side * l * 0.9 - dy / len * l * 0.2 * curl)
                fringe.move(to: a)
                fringe.addQuadCurve(to: tip, control: ctrl)
            }
            let tint = hue(g.hues[(k + 1) % 3], s: 0.35, b: 1, a: 1)
            // A soft halo from two wide faint strokes instead of a blur layer.
            ctx.stroke(line, with: .color(tint.opacity(0.06 * m)), style: .init(lineWidth: 6, lineCap: .round))
            ctx.stroke(line, with: .color(tint.opacity(0.14 * m)), style: .init(lineWidth: 2.6, lineCap: .round))
            ctx.stroke(fringe, with: .color(tint.opacity(0.08 * m)), style: .init(lineWidth: 2, lineCap: .round))
            ctx.stroke(fringe, with: .color(.white.opacity(0.15 * m)), style: .init(lineWidth: 0.4, lineCap: .round))
            ctx.stroke(line, with: .color(.white.opacity(0.4 * m)), style: .init(lineWidth: 0.6, lineCap: .round))
        }
    }

    /// Comb light thrown into the water by a touch.
    static func drawSparks(in ctx: inout GraphicsContext, body: BodyModel) {
        guard !body.sparks.isEmpty else { return }
        ctx.drawLayer { layer in
            layer.blendMode = .plusLighter
            for s in body.sparks where s.delay <= 0 && s.alpha > 0 {
                let twinkle = 0.65 + 0.35 * sin(body.time * 9 + s.hue * 40)
                let a = min(s.alpha, 1) * twinkle
                let color: Color = switch s.tone {
                case 1: hue(0.08 + 0.04 * s.hue, s: 0.6, b: 1)
                case 2: hue(0.45 + 0.05 * s.hue, s: 0.7, b: 1)
                default: spectral((s.hue + body.time * 0.35).truncatingRemainder(dividingBy: 1), a: 1)
                }
                let rad = 8 * s.size
                let pt = CGPoint(x: s.x, y: s.y)
                layer.fill(
                    Path(ellipseIn: CGRect(x: pt.x - rad, y: pt.y - rad, width: rad * 2, height: rad * 2)),
                    with: .radialGradient(Gradient(colors: [color.opacity(0.8 * a), color.opacity(0.25 * a), color.opacity(0)]),
                                          center: pt, startRadius: 0, endRadius: rad))
                // A short streak along its motion, like a plate catching the light.
                let v = max((s.vx * s.vx + s.vy * s.vy).squareRoot(), 1)
                let l = min(v * 0.03, 6) + 0.8
                var streak = Path()
                streak.move(to: CGPoint(x: pt.x - s.vx / v * l, y: pt.y - s.vy / v * l))
                streak.addLine(to: CGPoint(x: pt.x + s.vx / v * l, y: pt.y + s.vy / v * l))
                layer.stroke(streak, with: .color(.white.opacity(0.7 * a)), style: .init(lineWidth: 0.9, lineCap: .round))
            }
        }
    }

    // MARK: Things it made

    /// A small spectrum, the same one its combs throw: used for glints on the things it made.
    static func spectral(_ x: Double, a: Double) -> Color {
        hue((0.95 - x * 0.85).truncatingRemainder(dividingBy: 1), s: 0.75, b: 1, a: a)
    }

    static func drawTrace(
        _ t: Trace, in ctx: inout GraphicsContext, size: CGSize, genome: Genome, now: Int64, time: Double, dim: Double
    ) {
        let g = genome.body
        let c = CGPoint(x: t.x * size.width, y: t.y * size.height)
        let unit = min(size.width, size.height) * 0.02
        let v = Double(t.variant % 1000) / 1000
        let h = g.hues[Int(t.variant % 3)]
        let age = Double(now - t.tick) / 86_400
        let a = max(0.5, 0.95 - age * 0.05) * dim

        /// A glass bead: an egg of its own glass, with a seed of its colour and a travelling glint.
        func bead(_ center: CGPoint, _ rad: CGFloat, _ hv: Double, _ phase: Double) {
            let rect = CGRect(x: center.x - rad, y: center.y - rad, width: rad * 2, height: rad * 2)
            ctx.fill(Path(ellipseIn: rect), with: .radialGradient(
                Gradient(colors: [hue(hv, s: 0.5, b: 0.25, a: 0.25 * a), hue(hv, s: 0.4, b: 0.08, a: 0.15 * a), .white.opacity(0.18 * a)]),
                center: center, startRadius: 0, endRadius: rad))
            ctx.stroke(Path(ellipseIn: rect.insetBy(dx: 0.3, dy: 0.3)), with: .color(.white.opacity(0.35 * a)), lineWidth: 0.6)
            // The seed inside, glowing.
            let seed = CGPoint(x: center.x, y: center.y + rad * 0.15)
            ctx.fill(Path(ellipseIn: CGRect(x: seed.x - rad * 0.55, y: seed.y - rad * 0.55, width: rad * 1.1, height: rad * 1.1)),
                     with: .radialGradient(Gradient(colors: [hue(hv, s: 0.7, b: 1, a: 0.9 * a), hue(hv, s: 0.7, b: 1, a: 0)]),
                                           center: seed, startRadius: 0, endRadius: rad * 0.55))
            // A sliver of spectrum on the rim, sliding round slowly.
            let ang = time * 0.4 + phase * 6
            var arc = Path()
            arc.addArc(center: center, radius: rad * 0.86, startAngle: .radians(ang), endAngle: .radians(ang + 0.9), clockwise: false)
            ctx.stroke(arc, with: .linearGradient(
                Gradient(colors: [spectral(0, a: 0.0), spectral(0.3, a: 0.8 * a), spectral(0.7, a: 0.8 * a), spectral(1, a: 0)]),
                startPoint: CGPoint(x: center.x + cos(ang) * rad, y: center.y + sin(ang) * rad),
                endPoint: CGPoint(x: center.x + cos(ang + 0.9) * rad, y: center.y + sin(ang + 0.9) * rad)),
                lineWidth: 1.1)
        }

        switch t.kind {
        case .pebble:
            bead(c, unit * (0.75 + 0.5 * v), h, v)
        case .stack:
            let count = 2 + Int(t.variant % 3)
            var y = c.y
            for i in 0..<count {
                let rad = unit * (0.95 - Double(i) * 0.15)
                bead(CGPoint(x: c.x + (v - 0.5) * unit * Double(i) * 0.5, y: y), rad, g.hues[(i + Int(t.variant % 3)) % 3], v + Double(i) * 0.3)
                y -= rad * 1.75
            }
        case .nest:
            // A ring woven from shed tentacle: fine threads with tentilla, seen from a little above.
            var ring = Path()
            var hairs = Path()
            for i in 0..<14 {
                let a0 = Double(i) / 14 * 2 * .pi + v * 6
                let a1 = a0 + 2.2 + v
                let r0 = unit * (2.2 + 0.3 * sin(Double(i) * 1.7))
                let p0 = CGPoint(x: c.x + cos(a0) * r0, y: c.y + sin(a0) * r0 * 0.4)
                let p1 = CGPoint(x: c.x + cos(a1) * r0, y: c.y + sin(a1) * r0 * 0.4)
                ring.move(to: p0)
                ring.addQuadCurve(to: p1, control: CGPoint(x: c.x + cos((a0 + a1) / 2) * unit * 3, y: c.y + sin((a0 + a1) / 2) * unit * 1.2))
                for j in 0..<3 {
                    let aa = a0 + Double(j) * 0.25
                    let q = CGPoint(x: c.x + cos(aa) * r0 * 1.05, y: c.y + sin(aa) * r0 * 0.42)
                    hairs.move(to: q)
                    hairs.addQuadCurve(to: CGPoint(x: q.x + cos(aa) * unit * 0.6, y: q.y - unit * 0.5),
                                       control: CGPoint(x: q.x + cos(aa) * unit * 0.6, y: q.y))
                }
            }
            ctx.stroke(ring, with: .color(hue(h, s: 0.6, b: 1, a: 0.1 * a)), lineWidth: 6)
            ctx.stroke(ring, with: .color(hue(h, s: 0.6, b: 1, a: 0.22 * a)), lineWidth: 2.5)
            ctx.stroke(hairs, with: .color(hue(h, s: 0.3, b: 1, a: 0.25 * a)), lineWidth: 0.5)
            ctx.stroke(ring, with: .color(.white.opacity(0.5 * a)), lineWidth: 0.6)
        case .scribble:
            // A wake of shed light: comb-plate flecks along the path it swam, each a sliver of spectrum.
            for i in 0..<18 {
                let f = Double(i) / 17
                let x = c.x + (f - 0.5) * unit * 7
                let y = c.y + sin(f * (4 + v * 5) + v * 6) * unit * 1.1
                let dy = cos(f * (4 + v * 5) + v * 6) * unit * 1.1 * (4 + v * 5) / (unit * 7)
                let ang = atan(dy)
                let shimmer = 0.5 + 0.5 * sin(time * 2.2 - f * 9)
                let col = spectral((f * 1.6 + time * 0.15).truncatingRemainder(dividingBy: 1), a: a * (0.35 + 0.55 * shimmer))
                var fleck = Path()
                fleck.move(to: CGPoint(x: x - sin(ang) * unit * 0.35, y: y + cos(ang) * unit * 0.35))
                fleck.addLine(to: CGPoint(x: x + sin(ang) * unit * 0.35, y: y - cos(ang) * unit * 0.35))
                ctx.stroke(fleck, with: .color(col), style: .init(lineWidth: 1.3, lineCap: .round))
            }
        }
    }

    // MARK: Before hatching

    /// The unhatched egg at a moment in time, in a square frame of `side` points.
    static func egg(side: CGFloat, time: Double) -> some View {
        Rectangle()
            .colorEffect(shaders.egg(.float4(0, 0, side, side), .float(time)))
            .frame(width: side, height: side)
    }
}
