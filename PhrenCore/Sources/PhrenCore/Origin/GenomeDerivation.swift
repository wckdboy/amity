/// Turns a hatching moment into a genome. Runs once, at birth; the result is stored.
///
/// Changing this function only changes creatures hatched afterwards, so it may evolve freely.
/// Bump `version` whenever its output for the same moment changes; the creature file records it.
public enum GenomeDerivation {
    public static let version = 1

    public static func derive(from moment: Moment) -> Genome {
        typealias M = PortableMath

        // The seed comes from the moment itself: uniqueness from a life, not a dice roll.
        var h = Fnv1a()
        h.add(moment.unixTime)
        h.add(Int64(moment.utcOffsetSeconds))
        for s in moment.palette {
            h.add(s.hue); h.add(s.saturation); h.add(s.brightness); h.add(s.weight)
        }
        h.add(moment.brightness ?? -1)
        h.add(moment.loudness ?? -1)
        let seed = h.value
        var rng = Rng(seed: seed)

        // What the moment says.
        let brightness = moment.brightness ?? 0.5
        let loudness = moment.loudness ?? 0.3
        let swatches = moment.palette.prefix(3)
        let saturation = swatches.isEmpty
            ? 0.55
            : swatches.map(\.saturation).reduce(0, +) / Double(swatches.count)
        let local = Double(moment.localSecondOfDay) / 86_400
        // 1 at midnight, 0 at noon.
        let nightness = abs(local - 0.5) * 2

        // Hues come from the moment's colors. Grey or missing colors fall back to a hue seeded
        // by the moment, so a dark-room Phren still gets a color of its own.
        var hues: [Double] = swatches.filter { $0.saturation > 0.12 }.map(\.hue)
        if hues.isEmpty { hues = [rng.unit()] }
        while hues.count < 3 {
            let base = hues[0]
            var h = base + 0.06 + rng.unit() * 0.12 * Double(hues.count)
            if h >= 1 { h -= 1 }
            hues.append(h)
        }

        func jitter(_ x: Double, _ amount: Double = 0.12) -> Double {
            M.clamp(x + rng.soft() * amount)
        }

        // Warm hues (reds, oranges) lean warm; cool hues lean calm and curious.
        let warmHue = hues[0] < 0.12 || hues[0] > 0.9 ? 1.0 : (hues[0] < 0.2 ? 0.6 : 0.2)

        let baseline = Pressures(
            arousal: jitter(0.3 + 0.3 * brightness + 0.2 * loudness - 0.15 * nightness),
            valence: jitter(0.5 + 0.1 * brightness),
            curiosity: jitter(0.45 + 0.2 * (1 - warmHue)),
            fatigue: 0.2,
            unease: jitter(0.15 + 0.1 * nightness - 0.05 * brightness, 0.08),
            warmth: jitter(0.35 + 0.25 * warmHue)
        )

        let temperament = Genome.Temperament(
            baseline: baseline,
            coupling: jitter(0.5, 0.25),
            volatility: jitter(0.35 + 0.3 * loudness, 0.2),
            decisiveness: jitter(0.5, 0.3),
            sociability: jitter(0.5 + 0.15 * warmHue, 0.25),
            boldness: jitter(0.3 + 0.4 * brightness - 0.1 * nightness, 0.2),
            playfulness: jitter(0.3 + 0.5 * saturation, 0.2),
            makerness: jitter(0.45, 0.3),
            curiosity: baseline.curiosity,
            learning: jitter(0.5, 0.25)
        )

        var phases: [Double] = []
        for _ in 0..<4 { phases.append(rng.unit()) }

        let body = Genome.Body(
            hues: Array(hues.prefix(3)),
            saturation: M.clamp(0.35 + 0.55 * saturation, 0.25, 0.95),
            lightness: M.clamp(0.45 + 0.3 * brightness, 0.4, 0.85),
            size: jitter(0.35, 0.08),
            roundness: jitter(0.85, 0.1),
            translucency: jitter(0.55, 0.2),
            glow: jitter(0.4 + 0.3 * nightness, 0.15),
            eyeSpacing: jitter(0.5, 0.2),
            // Baby schema: big eyes to start.
            eyeSize: jitter(0.7, 0.15),
            wobble: jitter(0.3 + 0.3 * loudness, 0.15),
            ripplePhases: phases
        )

        let voice = Genome.Voice(
            pitch: 380 + 420 * jitter(0.5 + 0.2 * brightness, 0.25),
            breathiness: jitter(0.5, 0.25),
            interval: [3, 4, 5, 7, 9][rng.below(5)]
        )

        return Genome(seed: seed, body: body, temperament: temperament, voice: voice)
    }
}
