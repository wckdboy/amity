import AppKit
import Metal
import PhrenCore
import simd

// The owner's reference look: a side-by-side of the reference image with our creature in a
// pink-magenta genome and in a violet one like the owner's own, at a similar framing; and both at
// night. The reference is read from `PHREN_REFERENCE` (not in the repo).

@MainActor
func renderReferenceScenes(_ o: Offscreen, out: (String) -> URL) {
    let pink = awake(from: moment([0.955, 0.8, 0.88], sat: 0.85, unix: 1_796_901_000, bright: 0.6))
    let violet = awake(from: moment([0.62, 0.69, 0.56], sat: 0.7, unix: 1_796_902_000, bright: 0.55))
    var shots: [CGImage] = []
    if let path = ProcessInfo.processInfo.environment["PHREN_REFERENCE"],
       let img = NSImage(contentsOfFile: path)?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
        shots.append(fit(img, w: phoneSize.w, h: phoneSize.h))
    }
    var nights: [CGImage] = []
    for life in [pink, violet] {
        let s = Sim(life, seed: 31, framing: 0.62); s.run(5)
        shots.append(shot(o, s))
        // Night needs a world (RulesV2) whose light can be staged; adult form pinned.
        var v2 = Life.hatch(from: life.moment)
        _ = try? v2.record(.sessionBegan, at: 120)
        v2.advance(to: 600)
        let n = Sim(v2, seed: 31, maturity: 3.5, framing: 0.62)
        if var w = n.state.world { w.light = 0.04; n.state.world = w }
        n.run(5)
        nights.append(shot(o, n))
    }
    sheet(shots, scale: 0.3, to: out(".reference"))
    sheet(nights, scale: 0.3, to: out(".reference.night"))
}

/// Scales and centre-crops an image to fill w x h.
func fit(_ img: CGImage, w: Int, h: Int) -> CGImage {
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let s = max(Double(w) / Double(img.width), Double(h) / Double(img.height))
    let dw = Double(img.width) * s, dh = Double(img.height) * s
    ctx.interpolationQuality = .high
    ctx.draw(img, in: CGRect(x: (Double(w) - dw) / 2, y: (Double(h) - dh) / 2, width: dw, height: dh))
    return ctx.makeImage()!
}
