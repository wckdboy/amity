import PhrenCore
import SwiftUI

/// Draws the scene: a dim world, the traces it left, and a soft, glowing, translucent body.
@MainActor
enum World {
    static func bodyRadius(size: CGSize, genome: Genome) -> CGFloat {
        min(size.width, size.height) * (0.12 + 0.12 * genome.body.size)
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

    static func draw(in ctx: inout GraphicsContext, size: CGSize, life: Life, body: BodyModel) {
        let g = life.genome.body
        let s = life.state
        let p = s.pressures
        let night = s.isNight

        // World: near black, tinted by its second hue, darker at night.
        let top = hue(g.hues[1], s: 0.35, b: night ? 0.05 : 0.1)
        let bottom = hue(g.hues[2], s: 0.3, b: night ? 0.02 : 0.05)
        ctx.fill(
            Path(CGRect(origin: .zero, size: size)),
            with: .linearGradient(
                Gradient(colors: [top, bottom]), startPoint: .zero,
                endPoint: CGPoint(x: 0, y: size.height)))

        for trace in s.traces {
            drawTrace(trace, in: &ctx, size: size, genome: life.genome, now: s.tick)
        }

        let r = bodyRadius(size: size, genome: life.genome)
        let center = CGPoint(x: body.position.x * size.width, y: body.position.y * size.height)
        let sleeping = s.activity == .sleep
        let hiding = s.activity == .hide
        let breath = 1 + sin(body.breathPhase) * (sleeping ? 0.035 : 0.025)
        let squashY = (sleeping ? 0.86 : 1) * (1 - body.squash) * breath
        let squashX = (sleeping ? 1.08 : 1) * (1 + body.squash * 0.6) * breath
        let shrink = hiding ? 0.82 : 1.0

        // Shadow on the ground.
        let shadow = Path(
            ellipseIn: CGRect(
                x: center.x - r * 0.9, y: center.y + r * 0.85 * squashY, width: r * 1.8, height: r * 0.35))
        ctx.fill(shadow, with: .color(.black.opacity(0.35)))

        let outline = blob(
            center: center, radius: r * shrink, sx: squashX, sy: squashY, genome: life.genome,
            time: body.time, arousal: p.arousal)

        // Glow: a blurred copy in its third hue, brighter with warmth.
        ctx.drawLayer { layer in
            layer.addFilter(.blur(radius: r * 0.45))
            layer.fill(
                outline,
                with: .color(
                    hue(g.hues[2], s: g.saturation, b: 0.9, a: 0.2 + 0.45 * g.glow * (0.5 + p.warmth))))
        }

        // Skin: translucent, lit from the upper left, deepening toward the edge.
        let alpha = 1 - g.translucency * 0.45
        let skin = Gradient(stops: [
            .init(color: hue(g.hues[0], s: g.saturation * 0.55, b: min(g.lightness + 0.25, 1), a: alpha), location: 0),
            .init(color: hue(g.hues[0], s: g.saturation, b: g.lightness, a: alpha * 0.9), location: 0.45),
            .init(color: hue(g.hues[1], s: g.saturation, b: g.lightness * 0.6, a: alpha * 0.75), location: 1),
        ])
        ctx.fill(
            outline,
            with: .radialGradient(
                skin, center: CGPoint(x: center.x - r * 0.3, y: center.y - r * 0.35),
                startRadius: 0, endRadius: r * 1.5))

        // Bioluminescent spots that pulse with its inner state.
        for (i, phase) in g.ripplePhases.enumerated() {
            let angle = phase * 2 * .pi
            let dist = r * (0.25 + 0.4 * Double(i % 2))
            let spot = CGPoint(x: center.x + cos(angle) * dist, y: center.y + sin(angle) * dist * 0.8 + r * 0.15)
            let pulse = 0.5 + 0.5 * sin(body.time * (0.6 + p.arousal * 2) + phase * 6)
            let spotR = r * (0.05 + 0.04 * pulse)
            ctx.fill(
                Path(ellipseIn: CGRect(x: spot.x - spotR, y: spot.y - spotR, width: spotR * 2, height: spotR * 2)),
                with: .color(hue(g.hues[2], s: 0.5, b: 1, a: (0.15 + 0.4 * p.valence) * (0.4 + 0.6 * pulse))))
        }

        drawEyes(in: &ctx, center: center, r: r * shrink, sy: squashY, life: life, body: body)
    }

    /// An organic outline: a circle rippled by a few slow waves whose phases come from the genome.
    static func blob(
        center: CGPoint, radius: CGFloat, sx: Double, sy: Double, genome: Genome, time: Double, arousal: Double
    ) -> Path {
        let g = genome.body
        let points = 72
        var path = Path()
        for i in 0...points {
            let theta = Double(i) / Double(points) * 2 * .pi
            var ripple = 0.0
            for (k, phase) in g.ripplePhases.enumerated() {
                let freq = Double(k + 2)
                ripple += sin(theta * freq + phase * 2 * .pi + time * (0.3 + 0.25 * Double(k)) * (0.5 + arousal))
                    / freq
            }
            let rr = radius * (1 + (0.03 + 0.07 * g.wobble) * ripple * (1.4 - g.roundness))
            let pt = CGPoint(x: center.x + cos(theta) * rr * sx, y: center.y + sin(theta) * rr * sy)
            if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
        }
        path.closeSubpath()
        return path
    }

    static func drawEyes(
        in ctx: inout GraphicsContext, center: CGPoint, r: CGFloat, sy: Double, life: Life, body: BodyModel
    ) {
        let g = life.genome.body
        let s = life.state
        let spacing = r * (0.28 + 0.2 * g.eyeSpacing)
        let eyeR = r * (0.12 + 0.1 * g.eyeSize) * (1 + 0.2 * s.pressures.unease)
        let eyeY = center.y - r * 0.12 * sy
        let look = body.look

        for side in [-1.0, 1.0] {
            let c = CGPoint(x: center.x + side * spacing + look.dx * r * 0.06, y: eyeY + look.dy * r * 0.05)
            if s.activity == .sleep {
                var lid = Path()
                lid.move(to: CGPoint(x: c.x - eyeR * 0.8, y: c.y))
                lid.addQuadCurve(
                    to: CGPoint(x: c.x + eyeR * 0.8, y: c.y), control: CGPoint(x: c.x, y: c.y + eyeR * 0.6))
                ctx.stroke(lid, with: .color(.black.opacity(0.55)), style: .init(lineWidth: max(eyeR * 0.22, 1.5), lineCap: .round))
                continue
            }
            let open = max(body.blink, 0.08)
            let eye = CGRect(x: c.x - eyeR, y: c.y - eyeR * open, width: eyeR * 2, height: eyeR * 2 * open)
            ctx.fill(Path(ellipseIn: eye), with: .color(.black.opacity(0.82)))
            // Pupil glint: the bit that makes it look back at you.
            let pupil = eyeR * (0.42 - 0.12 * s.pressures.unease)
            let glint = CGPoint(x: c.x + look.dx * eyeR * 0.35 - eyeR * 0.25, y: c.y + look.dy * eyeR * 0.3 * open - eyeR * 0.3 * open)
            ctx.fill(
                Path(ellipseIn: CGRect(x: glint.x - pupil / 2, y: glint.y - pupil / 2, width: pupil, height: pupil * open)),
                with: .color(.white.opacity(0.85)))
        }
    }

    static func drawTrace(_ t: Trace, in ctx: inout GraphicsContext, size: CGSize, genome: Genome, now: Int64) {
        let g = genome.body
        let c = CGPoint(x: t.x * size.width, y: t.y * size.height)
        let unit = min(size.width, size.height) * 0.018
        let v = Double(t.variant % 1000) / 1000
        let h = g.hues[Int(t.variant % 3)]
        // Older things fade a little, but never vanish while they are kept.
        let age = Double(now - t.tick) / 86_400
        let a = max(0.35, 0.8 - age * 0.05)
        let color = hue(h, s: g.saturation * 0.6, b: 0.75, a: a)

        switch t.kind {
        case .pebble:
            let w = unit * (1.1 + v)
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - w, y: c.y - w * 0.7, width: w * 2, height: w * 1.4)), with: .color(color))
        case .nest:
            var nest = Path()
            for i in 0..<9 {
                let a0 = Double(i) / 9 * .pi
                nest.move(to: CGPoint(x: c.x - cos(a0) * unit * 3, y: c.y + sin(a0) * unit * 0.9))
                nest.addLine(to: CGPoint(x: c.x + cos(a0 + 0.8) * unit * 3, y: c.y + sin(a0 + 0.8) * unit * 1.1))
            }
            ctx.stroke(nest, with: .color(color), lineWidth: max(unit * 0.25, 1))
        case .stack:
            let count = 2 + Int(t.variant % 3)
            for i in 0..<count {
                let w = unit * (1.6 - Double(i) * 0.35)
                let y = c.y - Double(i) * unit * 1.3
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - w + v * 2, y: y - w * 0.6, width: w * 2, height: w * 1.2)), with: .color(color))
            }
        case .scribble:
            var line = Path()
            line.move(to: CGPoint(x: c.x - unit * 3, y: c.y))
            for i in 1...8 {
                let x = c.x - unit * 3 + Double(i) * unit * 0.75
                let y = c.y + sin(Double(i) * (1.3 + v * 2)) * unit * 0.9
                line.addLine(to: CGPoint(x: x, y: y))
            }
            ctx.stroke(line, with: .color(color), style: .init(lineWidth: max(unit * 0.3, 1), lineCap: .round, lineJoin: .round))
        }
    }
}
