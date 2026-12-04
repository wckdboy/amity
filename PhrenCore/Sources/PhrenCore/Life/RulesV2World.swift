// Part of RulesV2: growing up and its world (spec, *Growing up* and *Its world*). Same freeze
// rule as RulesV2.swift. Portable arithmetic only (AGENTS.md).

extension RulesV2 {
    private typealias M = PortableMath

    /// Patches of flora in its world.
    public static let patchCount = 6
    /// Flora never fall below this: what is left as spores can always regrow.
    public static let sporeLevel = 0.03
    /// Young growth below this is left alone, so a grazed patch can always recover.
    public static let grazeFloor = 0.1

    /// Lived seconds before each phase can begin (cell, larva, juvenile, adult, elder).
    static let phaseFloor: [Int64] = [0, 18 * 3600, 5 * 86_400, 45 * 86_400, 365 * 86_400]
    /// Distinct experiences (firsts plus distinct sensed kinds) each phase needs.
    static let experiencesNeeded = [0, 2, 6, 14, 24]
    /// Care received, ever, each phase needs.
    static let careNeeded = [0.0, 0.0, 0.2, 1.0, 3.0]
    /// Nourishment it takes to grow through each phase.
    static let phaseEnergy = [1.0, 7.0, 150.0, 600.0, 2000.0]
    /// Fastest it can turn stored energy into growth.
    static let growthPerSecond = 3.0 / 86_400
    /// Energy it keeps in reserve rather than growing into.
    static let energyReserve = 0.2

    /// How much it wants food, in [0, 1]: rises as its energy falls toward and below its reserve.
    static func hunger(_ s: CreatureState) -> Double {
        guard let g = s.growth, g.phase >= .juvenile else { return 0 }
        return M.clamp((2 * energyReserve - g.energy) / (2 * energyReserve))
    }

    // MARK: What each phase can do

    /// Which senses reach it at each phase (spec, *Growing up*). A cell feels light, warmth
    /// (weather, power), touch through the glass (handling) and nearness. From the larva on it
    /// perceives everything: it hears, notices faces, and, pocket-first (spec, *Sensing the
    /// world*), feels being carried, places, and what you did while away, all of which feed it.
    public static func perceives(_ channel: Sense.Channel, at phase: Phase) -> Bool {
        switch channel {
        case .light, .weather, .handling, .proximity, .power: true
        case .sound, .presence, .motion, .place, .activity: phase >= .larva
        }
    }

    /// What it can do at each phase. A larva starts to play and collect (its first traces); a
    /// juvenile builds, and its gathering grazes the flora.
    public static func can(_ activity: Activity, at phase: Phase) -> Bool {
        switch activity {
        case .sleep, .drift, .explore, .approach, .watch, .hide: true
        case .play, .gather: phase >= .larva
        case .build: phase >= .juvenile
        }
    }

    public static func refusal(of event: Event, in s: CreatureState) -> LifeError? {
        guard case .sensed(let sense) = event else { return nil }
        guard sense.isValid else { return .invalidSense(sense) }
        let phase = s.growth?.phase ?? .cell
        guard perceives(sense.channel, at: phase) else {
            return .senseNotYetPerceived(sense.channel, phase: phase)
        }
        return nil
    }

    static func phase(_ s: CreatureState) -> Phase { s.growth?.phase ?? .cell }

    /// Distinct things it has lived through: firsts and distinct kinds sensed. Never decreases.
    static func experiences(_ s: CreatureState) -> Int {
        s.firsts.count + (s.mind?.noticed.count ?? 0)
    }

    /// Younger bodies are shaped more by what they live through.
    static func plasticity(_ g: Growth) -> Double { 1 - 0.18 * Double(g.phase.rawValue) }

    /// Moves a saturating exposure toward 1 by `amount` of the remaining gap.
    static func expose(_ x: inout Double, _ amount: Double) {
        x = M.clamp(x + (1 - x) * M.clamp(amount))
    }

    // MARK: Birth and migration

    /// Makes sure everything RulesV2 keeps exists. For a creature migrating from RulesV1 this is
    /// where its mind, growth and world begin.
    static func ensure(_ s: inout CreatureState, genome: Genome) {
        if s.mind == nil { s.mind = Mind() }
        if s.world == nil { s.world = initialWorld(s, genome: genome) }
        if s.growth == nil { s.growth = seededGrowth(s, genome: genome) }
    }

    /// Growth for a creature that already has a past: seeded from its age, and from how much life
    /// it has had. A newborn starts at maturity 0.
    ///
    /// Migrating never takes away what it could already do. Under RulesV1 it could play, gather
    /// and build from birth, so once it is old enough for a phase's time floor it starts at least
    /// in that phase (juvenile from 5 days, larva from 18 hours), whatever the life gates say. The
    /// gates still apply to growing further.
    static func seededGrowth(_ s: CreatureState, genome: Genome) -> Growth {
        let days = Double(s.tick) / 86_400
        var m: Double
        if days < 1 {
            m = 0.9 * days
        } else if days < 5 {
            m = 1 + 0.95 * (days - 1) / 4
        } else if days < 45 {
            m = 2 + 0.95 * (days - 5) / 40
        } else if days < 365 {
            m = 3 + 0.95 * (days - 45) / 320
        } else {
            m = 4 + min(0.9, (days - 365) / 1000)
        }
        let care = min(10, Double(s.bond.secondsTogether) / 3600 * 0.02 + s.bond.familiarity)
        let lived = experiences(s)
        // A fuller life so far carries it further within its phase.
        let history = M.clamp(0.5 * Double(lived) / 20 + 0.5 * s.bond.familiarity)
        let whole = Double(Int(m))
        m = whole + (m - whole) * (0.5 + 0.5 * history)
        // Life (not time) may hold it back a phase...
        while m >= 2 {
            let p = Int(m)
            if lived >= experiencesNeeded[p] && care >= careNeeded[p] { break }
            m = Double(p) - 0.05
        }
        // ...but never below a phase whose time floor it has passed, so it keeps its abilities.
        if s.tick >= phaseFloor[Phase.juvenile.rawValue] {
            m = max(m, Double(Phase.juvenile.rawValue))
        } else if s.tick >= phaseFloor[Phase.larva.rawValue] {
            m = max(m, Double(Phase.larva.rawValue))
        }
        var g = Growth(maturity: M.clamp(m, 0, 4.999), energy: 0.3, care: care)
        g.form = form(g, genome: genome, experiences: lived)
        return g
    }

    static func initialWorld(_ s: CreatureState, genome: Genome) -> World {
        // Its own stream, so laying out the world doesn't disturb the creature's random choices.
        var r = Rng(seed: genome.seed ^ 0x5752_4C44_574F_524C)
        let first = r.below(3)
        var patches: [World.Patch] = []
        for i in 0..<patchCount {
            patches.append(
                World.Patch(
                    kind: World.Flora.allCases[(first + i) % 3],
                    x: 0.08 + 0.84 * (Double(i) + 0.2 + 0.6 * r.unit()) / Double(patchCount),
                    y: 0.6 + 0.3 * r.unit(),
                    biomass: 0.3 + 0.3 * r.unit(), substrate: 0.1 * r.unit(), pressure: 0))
        }
        let season = season(s)
        let light = worldLight(s, daylight: daylight(s, season: season))
        return World(
            water: World.Water(
                clarity: 0.8, warmth: M.clamp(0.15 + 0.55 * season), oxygen: 0.6, nutrients: 0.4, ripple: 0),
            light: light, season: season, winter: 0, patches: patches, target: nil)
    }

    // MARK: Calendar and light

    /// 0 in deep winter, 1 in high summer, from the real calendar at the logged UTC offset.
    /// Assumes the northern hemisphere (the owner lives in Copenhagen).
    static func season(_ s: CreatureState) -> Double {
        let year: Int64 = 31_556_952  // mean Gregorian year in seconds
        var r = (s.birthUnixTime + s.tick + Int64(s.utcOffsetSeconds)) % year
        if r < 0 { r += year }
        let fraction = Double(r) / Double(year)  // 0 is about January 1
        var d = abs(fraction - 0.54)  // the warmest time is about mid-July
        d = min(d, 1 - d)
        return M.smoothstep(0, 1, 1 - 2 * d)
    }

    /// Daylight from local time: about 8 hours in midwinter to 17 in midsummer (around 55° N).
    static func daylight(_ s: CreatureState, season: Double) -> Double {
        let hour = Double(s.localSecondOfDay) / 3600
        let length = 8 + 9 * season
        let rise = 12 - length / 2
        let set = 12 + length / 2
        return M.smoothstep(rise - 0.5, rise + 0.5, hour) * (1 - M.smoothstep(set - 0.5, set + 0.5, hour))
    }

    /// Daylight, brightened or dimmed by the real light around the phone when it was sensed in the
    /// last three hours; dark in a pocket.
    static func worldLight(_ s: CreatureState, daylight: Double) -> Double {
        var light = daylight
        if let m = s.mind {
            if let sensed = m.current(.light), s.tick - sensed.tick <= 3 * 3600 {
                let brightness = 1 - darkness(sensed.kind, level: sensed.level)
                light += 0.6 * (brightness - daylight)
            }
            if m.current(.proximity)?.kind == "near" { light *= 0.3 }
        }
        return M.clamp(light)
    }

    // MARK: The world, step by step

    /// Steps the world and growth by `seconds` (a whole number of minutes; an hour while
    /// hibernating). Coarse on purpose: the world changes over minutes and days.
    static func stepWorld(_ s: inout CreatureState, genome: Genome, seconds: Double) {
        ensure(&s, genome: genome)
        var w = s.world!
        var g = s.growth!
        let h = seconds / 3600
        let bodyScale = 0.3 + 0.7 * M.smoothstep(0, 4, g.maturity)

        w.season = season(s)
        w.light = worldLight(s, daylight: daylight(s, season: w.season))

        // A long absence brings winter; your return brings spring. Never anything worse.
        let away: Int64 = s.userPresent ? 0 : s.bond.lastSeenTick.map { s.tick - $0 } ?? 0
        let winterTarget = M.smoothstep(2 * 86_400, 5 * 86_400, Double(away))
        // Winter settles in over half a day; spring comes faster once you are back.
        w.winter = M.clamp(M.approach(w.winter, winterTarget, winterTarget < w.winter ? h / 4 : h / 12))

        // Water.
        var weather = 0.0
        if let sensed = s.mind?.current(.weather), s.tick - sensed.tick <= 6 * 3600 {
            weather = 0.3 * (sensed.level - 0.5)
        }
        w.water.warmth = M.approach(w.water.warmth, M.clamp(0.15 + 0.55 * w.season + weather), h / 6)
        w.water.ripple = M.approach(w.water.ripple, 0, seconds / 600)
        // Its waste and its glow feed the flora.
        w.water.nutrients += h * (0.004 * bodyScale + 0.002 * genome.body.glow)

        // Flora: bounded logistic growth on light and nutrients; spores through the winter.
        var photosynthesis = 0.0
        var plankton = 0.0
        for i in w.patches.indices {
            var p = w.patches[i]
            let capacity = M.clamp(0.35 + 0.5 * p.substrate + (p.kind == .reef ? 0.15 * p.substrate : 0))
            let feed = w.water.nutrients / (0.15 + w.water.nutrients)
            let rate = M.clamp(2 * seconds / 86_400 * (0.3 + 0.7 * w.light) * feed * (1 - w.winter))
            var grow = rate * p.biomass * (1 - p.biomass / capacity)
            if grow > 0 {
                grow = min(grow, 2 * w.water.nutrients)
                w.water.nutrients -= 0.5 * grow
            }
            p.biomass += grow
            p.biomass = M.approach(p.biomass, sporeLevel, seconds / 86_400 * 1.5 * w.winter)
            p.biomass = M.clamp(p.biomass, sporeLevel, 1)
            p.pressure = M.clamp(M.approach(p.pressure, 0, seconds / (6 * 3600)))
            // Untended ground slowly erodes; gardens last where it keeps building.
            p.substrate = M.clamp(M.approach(p.substrate, 0, seconds / (20 * 86_400)))
            photosynthesis += p.biomass * w.light
            if p.kind == .plankton { plankton += p.biomass }
            w.patches[i] = p
        }
        let n = Double(patchCount)
        w.water.nutrients = M.approach(M.clamp(w.water.nutrients), 0.3, h / 24 * w.winter)
        w.water.oxygen = M.approach(
            w.water.oxygen,
            M.clamp(0.45 + 0.5 * photosynthesis / n - 0.1 * bodyScale + 0.2 * w.water.ripple), h / 2)
        let murk = M.clamp(1 - 0.4 * w.water.nutrients - 0.3 * w.water.ripple - 0.3 * plankton / n)
        w.water.clarity = M.approach(w.water.clarity, M.lerp(murk, 1, w.winter), h / 3)

        // Grazing: a juvenile's gathering eats from the patch it went to.
        var depleted = false
        if s.activity == .gather, g.phase >= .juvenile, let t = w.target, w.patches.indices.contains(t) {
            let bite = min(max(0, w.patches[t].biomass - grazeFloor), 0.005 * seconds / 60)
            w.patches[t].biomass -= bite
            w.patches[t].pressure = M.clamp(w.patches[t].pressure + 4 * bite)
            w.water.nutrients = M.clamp(w.water.nutrients + 0.15 * bite)
            g.energy += 2 * bite
            expose(&g.exposure.food, 0.3 * bite * plasticity(g))
            depleted = w.patches[t].biomass <= grazeFloor + 0.02
        }

        // Light feeds the symbionts in its skin.
        let symbionts = 0.6 + 0.4 * genome.body.translucency
        g.energy += h * 0.15 * w.light * symbionts * (1 - 0.5 * w.winter)
        expose(&g.exposure.light, h / 24 * 0.05 * w.light * plasticity(g))
        if let motion = s.mind?.current(.motion) {
            expose(&g.exposure.carried, h * 0.01 * speed(motion.kind) * plasticity(g))
        }
        if s.userPresent { g.care += h * 0.02 }
        g.energy = M.clamp(g.energy)

        w.water.clarity = M.clamp(w.water.clarity)
        w.water.oxygen = M.clamp(w.water.oxygen)
        w.water.warmth = M.clamp(w.water.warmth)
        w.water.ripple = M.clamp(w.water.ripple)
        s.world = w
        grow(&g, in: &s, genome: genome, seconds: seconds)
        s.growth = g
        // A grazed-out patch: it leaves and the patch recovers.
        if depleted { interrupt(&s) }
    }

    /// Turns stored energy into maturity, within the time floor and the life each phase needs.
    /// Maturity never decreases.
    static func grow(_ g: inout Growth, in s: inout CreatureState, genome: Genome, seconds: Double) {
        let k = g.phase.rawValue
        let lived = experiences(s)
        var cap = 4.999
        if k < 4 {
            let next = k + 1
            let open = s.tick >= phaseFloor[next] && lived >= experiencesNeeded[next] && g.care >= careNeeded[next]
            if !open { cap = Double(next) - 0.001 }
        }
        if g.maturity < cap {
            let draw = min(max(0, g.energy - energyReserve), growthPerSecond * seconds)
            let next = min(g.maturity + draw / phaseEnergy[k], cap)
            g.energy = M.clamp(g.energy - (next - g.maturity) * phaseEnergy[k])
            let before = g.phase
            g.maturity = next
            if g.phase > before {
                remember(.grew(g.phase), salience: 1, pinned: true, in: &s)
            }
        }
        g.form = form(g, genome: genome, experiences: lived)
    }

    /// Its body: the genome's tendencies bent by what it has lived through, unfolding with age.
    static func form(_ g: Growth, genome: Genome, experiences: Int) -> Form {
        let b = genome.body
        let e = g.exposure
        let m = g.maturity
        let combs = M.smoothstep(0.7, 1.5, m)
        let juvenile = M.smoothstep(1.7, 2.5, m)
        let organs = juvenile > 0.5 ? min(6, 1 + experiences / 8 + Int(3 * e.food)) : 0
        return Form(
            elongation: M.clamp((0.5 * (1 - b.roundness) + 0.5 * e.carried) * M.smoothstep(0.5, 3, m)),
            pigment: M.clamp((0.35 * b.saturation + 0.65 * e.light) * juvenile),
            combVividness: M.clamp((0.4 * b.glow + 0.6 * e.music) * combs),
            tentacleLength: M.clamp((0.35 * b.wobble + 0.65 * e.touch) * juvenile),
            softness: M.clamp(0.4 * b.translucency + 0.6 * e.touch),
            size: M.clamp((0.15 + 0.85 * M.smoothstep(0, 4, m)) * (0.8 + 0.2 * e.food)),
            organs: organs,
            patina: M.smoothstep(4, 5, m))
    }

    // MARK: Where it goes

    /// Picks the patch to graze or build at: plenty and good ground, away from where it has
    /// recently grazed, with a little chance.
    static func pickPatch(for activity: Activity, in s: inout CreatureState) {
        guard var w = s.world else { return }
        var best = 0
        var bestScore = -Double.greatestFiniteMagnitude
        for (i, p) in w.patches.enumerated() {
            let base =
                activity == .build
                ? 0.6 * p.substrate + 0.4 * p.biomass - 0.2 * p.pressure
                : p.biomass * (1 + 0.3 * p.substrate) - 0.8 * p.pressure
            let score = base + 0.1 * s.rng.unit()
            if score > bestScore {
                best = i
                bestScore = score
            }
        }
        w.target = best
        s.world = w
    }

    /// A trace left near a patch becomes substrate there: gardens grow where it builds.
    static func enrich(nearX x: Double, y: Double, in s: inout CreatureState) {
        guard var w = s.world else { return }
        for i in w.patches.indices {
            let dx = w.patches[i].x - x
            let dy = w.patches[i].y - y
            let distance = (dx * dx + dy * dy).squareRoot()
            if distance < 0.3 {
                w.patches[i].substrate = M.clamp(w.patches[i].substrate + 0.05 * (1 - distance / 0.3))
            }
        }
        s.world = w
    }

    // MARK: The real world reaching in

    /// What a sense does to its world and its growth, beyond how it feels.
    static func worldFeels(_ sense: Sense, gain g: Double, in s: inout CreatureState, genome: Genome) {
        guard var w = s.world, var gr = s.growth else { return }
        let lv = sense.level
        let plastic = plasticity(gr)
        switch sense.channel {
        case .sound:
            w.water.ripple += 0.3 * lv
            if sense.kind == "music" {
                // Music feeds it a little, and brightens its combs as they grow.
                gr.energy += 0.01 * g
                expose(&gr.exposure.music, 0.03 * plastic * (0.5 + 0.5 * lv))
            }
        case .weather:
            // Weather lived through nourishes; real rain brings nutrients.
            gr.energy += 0.03 * g
            switch sense.kind {
            case "rain": w.water.nutrients += 0.1 * (0.5 + 0.5 * g)
            case "storm":
                w.water.nutrients += 0.15
                w.water.ripple += 0.4
            case "snow": w.water.nutrients += 0.05
            default: break
            }
        case .handling:
            switch sense.kind {
            case "dropped": w.water.ripple += 0.6
            case "tilted", "turned": w.water.ripple += 0.2
            case "rocked": w.water.ripple += 0.1
            default: break
            }
        case .motion:
            expose(&gr.exposure.carried, 0.02 * speed(sense.kind) * plastic)
        case .presence:
            if sense.kind == "face" {
                gr.care += 0.004 * g
                gr.energy += 0.004 * g
            }
        case .activity:
            // Your life out there nourishes it (principle 4).
            gr.energy += sense.kind == "rested" ? 0.02 : 0.15 * (0.3 + 0.7 * lv)
        case .place:
            switch sense.kind {
            case "new":
                gr.energy += 0.1
                w.water.nutrients += 0.05
                // New drift life: the weakest patch becomes a kind it has never had.
                if let fresh = World.Flora.allCases.first(where: { k in !w.patches.contains { $0.kind == k } }) {
                    var weakest = 0
                    for (i, p) in w.patches.enumerated() where p.biomass < w.patches[weakest].biomass { weakest = i }
                    w.patches[weakest].kind = fresh
                    w.patches[weakest].biomass = max(w.patches[weakest].biomass, 0.15)
                    w.patches[weakest].pressure = 0
                }
            case "familiar": gr.energy += 0.03
            default: break
            }
        case .light, .proximity, .power:
            break
        }
        w.water.ripple = M.clamp(w.water.ripple)
        w.water.nutrients = M.clamp(w.water.nutrients)
        gr.energy = M.clamp(gr.energy)
        s.world = w
        s.growth = gr
    }

    /// What a touch does to its world and growth: it stirs and oxygenates the water, and gentle
    /// touch is care that nourishes it and softens its body over time.
    static func worldTouched(_ touch: Touch, gentle: Bool, in s: inout CreatureState) {
        guard var w = s.world, var g = s.growth else { return }
        let st = touch.strength
        switch touch.kind {
        case .stroke:
            w.water.ripple += 0.08 * st
            w.water.oxygen += 0.01
            if gentle {
                g.care += 0.01 * st
                g.energy += 0.01 * st
                expose(&g.exposure.touch, 0.01 * plasticity(g))
            }
        case .hold:
            if gentle {
                g.care += 0.015
                g.energy += 0.015
                expose(&g.exposure.touch, 0.01 * plasticity(g))
            }
        case .poke:
            w.water.ripple += 0.12 * st
        case .shake:
            w.water.ripple += 0.5 * st
            w.water.oxygen += 0.04 * st
            w.water.clarity -= 0.1 * st
        }
        w.water.ripple = M.clamp(w.water.ripple)
        w.water.oxygen = M.clamp(w.water.oxygen)
        w.water.clarity = M.clamp(w.water.clarity)
        g.energy = M.clamp(g.energy)
        s.world = w
        s.growth = g
    }
}
