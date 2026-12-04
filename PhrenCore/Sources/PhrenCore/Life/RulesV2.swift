// NOT FROZEN YET. RulesV2 freezes when the first creature hatches under it (or migrates to it)
// on a device. Until then its golden values in RulesV2GoldenTests may change, but only
// explicitly: every change states the old and new values in its commit message. From then on,
// do not change behavior here; put new behavior in RulesV3. Portable arithmetic only (AGENTS.md).

/// The second laws of a Phren's life. RulesV1's laws, copied unchanged where nothing new touches
/// them so a migrated creature keeps its nature, plus:
///
/// - **Senses.** Each `Sense` moves pressures, wants and what it does, scaled by temperament.
/// - **Habituation.** Familiarity per sensed kind grows with exposure and slowly recovers;
///   familiar things move it less.
/// - **Association.** A sense that co-occurs with how it is treated takes on that feeling, and
///   later moves it on its own. Learning is slower for what is already familiar.
/// - **Anticipation.** It learns when you tend to arrive and, near that time, leans toward the
///   glass. Internal only: nothing about it asks you back or sours if you don't come.
/// - **Boredom.** Falling into the same sequence of activities makes it seek something new.
/// - **Growing up** and **its world** (RulesV2World.swift): one continuous maturity from cell to
///   elder, fed by light, food, care and your life outside, gated by lived time and life; a form
///   bent by experience; a pool of water, light and flora that it grazes and that the real world
///   reaches into. What it can sense and do widens as it grows.
///
/// Absence still never lowers trust, and no sense does either: only treatment does.
public enum RulesV2: LifeRules {
    public static let version = 2

    private typealias M = PortableMath

    /// Most percepts it keeps; the least meaningful is forgotten to make room.
    public static let perceptCapacity = 32
    /// Most sense firsts it remembers.
    public static let noticedCapacity = 64
    /// Activities remembered for noticing its own routines.
    public static let recentCapacity = 48
    /// Seconds a sense still counts as "around" when a treatment happens.
    public static let cooccurrenceWindow: Int64 = 900
    /// Seconds after a treatment in which a new sense still takes on its feeling.
    public static let afterTreatmentWindow: Int64 = 120

    // MARK: Birth

    public static func initialState(genome: Genome, moment: Moment) -> CreatureState {
        let b = genome.temperament.baseline
        var p = b
        // Just hatched: a little more awake and curious than it will usually be.
        p.arousal = M.clamp(b.arousal + 0.1)
        p.curiosity = M.clamp(b.curiosity + 0.2)
        p.fatigue = 0.2

        var s = CreatureState(
            tick: 0,
            birthUnixTime: moment.unixTime,
            utcOffsetSeconds: moment.utcOffsetSeconds,
            pressures: p,
            wants: Wants(novelty: 0.3),
            activity: .drift,
            activityStartTick: 0,
            activityEndTick: 0,
            activityStartValence: p.valence,
            habits: Array(repeating: 0, count: Activity.allCases.count),
            lastActivity: nil,
            bond: Bond(),
            userPresent: false,
            hibernating: false,
            memories: [],
            traces: [],
            firsts: [],
            nextID: 1,
            rng: Rng(seed: genome.seed),
            mind: Mind()
        )
        ensure(&s, genome: genome)
        noteFirst(.hatching, in: &s)
        return s
    }

    // MARK: Time

    public static func step(_ s: inout CreatureState, genome: Genome, dt: Int64) {
        ensure(&s, genome: genome)
        let t = genome.temperament
        let d = Double(dt)
        // Whole minutes crossed by this step: slow processes (drift, memory fading) run per minute.
        let minutes = (s.tick + dt) / 60 - s.tick / 60

        if !s.hibernating, !s.userPresent, let last = s.bond.lastSeenTick,
            s.tick - last >= Rules.hibernateAfter
        {
            s.hibernating = true
            begin(.sleep, until: Int64.max / 4, in: &s)
            noteFirst(.hibernation, in: &s)
        }

        if s.hibernating {
            hibernate(&s, genome: genome, d: d, minutes: minutes)
            s.tick += dt
            return
        }

        var p = s.pressures
        var w = s.wants
        let b = t.baseline
        let sleeping = s.activity == .sleep
        let night = s.isNight

        // What its senses say right now.
        let world = Surroundings(s)

        // Inner weather.
        let arousalTarget = M.clamp(
            b.arousal * (night ? 0.7 : 1) + activityArousal(s.activity) - 0.3 * p.fatigue
                + (s.userPresent ? 0.05 : 0) + (world.lookedAt ? 0.05 : 0) - 0.1 * world.darkness
                - (world.pocketed ? 0.12 : 0) + 0.08 * world.carried
                - 0.08 * M.smoothstep(4, 4.5, s.growth!.maturity))
        p.arousal = M.approach(p.arousal, arousalTarget, d / 300)

        if sleeping {
            p.fatigue -= d / (5 * 3600) * (world.charging ? 1.2 : 1)
        } else {
            p.fatigue += d / (15 * 3600) * (0.5 + p.arousal) * (1 + 0.4 * world.darkness)
        }

        let valenceTarget = M.clamp(
            b.valence + 0.15 * (p.warmth - 0.5) - 0.3 * p.unease * (0.5 + t.coupling))
        p.valence = M.approach(p.valence, valenceTarget, d / 1800)

        let curiosityTarget = M.clamp(
            b.curiosity + 0.3 * w.novelty - 0.4 * p.unease * (0.5 + t.coupling) - 0.3 * p.fatigue
                + 0.1 * world.carried)
        p.curiosity = M.approach(p.curiosity, curiosityTarget, d / 900)

        let calmTarget = b.unease * (1 - 0.5 * s.bond.trust)
        p.unease = M.approach(p.unease, calmTarget, d / (600 + 1200 * (1 - t.boldness)))

        let warmthTarget = M.clamp(
            b.warmth
                + (s.userPresent ? 0.25 * s.bond.familiarity + 0.1 * s.bond.trust : 0)
                - 0.2 * p.unease)
        p.warmth = M.approach(p.warmth, warmthTarget, d / 1200)

        // Its own drift: inner weather that moves without a cause.
        if minutes > 0 {
            let k = 0.03 * t.volatility
            p.arousal += s.rng.soft() * k
            p.valence += s.rng.soft() * k
            p.curiosity += s.rng.soft() * k
            p.unease += s.rng.soft() * k * 0.5
            p.warmth += s.rng.soft() * k * 0.5
        }

        // Wants build. Sleep pressure follows the clock, and the light when it knows it.
        w.rest = M.clamp(
            p.fatigue * 0.8 + world.circadian(night: night) + (world.pocketed ? 0.1 : 0)
                + (world.charging ? 0.05 : 0))
        if s.userPresent {
            w.closeness += d / 1800 * t.sociability
        } else {
            // Missing you settles at a gentle level; it never piles up into need. Near a time you
            // usually come, it settles a little higher.
            let waiting = anticipation(s)
            w.closeness = M.approach(
                w.closeness, 0.6 * t.sociability + 0.3 * t.sociability * waiting, d / (6 * 3600))
        }
        w.novelty += d / 5400 * (0.5 + t.curiosity) + d / 3600 * 0.5 * s.mind!.boredom
        w.play += d / 7200 * t.playfulness * (0.5 + p.arousal)
        if s.userPresent {
            w.solitude += d / 2400 * (1 - t.sociability) * (0.5 + p.arousal)
        } else {
            w.solitude -= d / 1800
        }
        w.making += d / 10_800 * (0.4 + t.makerness)

        // What it is doing eases what it wants.
        switch s.activity {
        case .explore: w.novelty -= d / 600
        case .approach: w.closeness -= d / 400
        case .watch:
            w.closeness -= d / 900
            w.novelty -= d / 1800
        case .hide:
            w.solitude -= d / 300
            p.unease -= d / 1200
        case .play:
            w.play -= d / 300
            p.fatigue += d / 3600
            p.valence += d / 1200
        case .sleep, .drift, .gather, .build: break
        }

        p.clampAll()
        w.clampAll()
        s.pressures = p
        s.wants = w

        // The bond: time together, calmly spent, builds familiarity and a little trust.
        s.bond.roughness = max(0, s.bond.roughness - d / 300)
        if s.userPresent {
            s.bond.secondsTogether += dt
            s.bond.familiarity += d / (20 * 3600) * (1 - s.bond.familiarity)
            s.bond.trust += d / (40 * 3600) * (1 - s.bond.trust) * (1 - p.unease)
            if s.bond.familiarity >= 0.3 { noteFirst(.recognition, in: &s) }
        }

        if minutes > 0 {
            let seconds = Double(minutes * 60)
            fadeMemories(&s, seconds: seconds)
            recover(&s, seconds: seconds)
            stepWorld(&s, genome: genome, seconds: seconds)
        }

        s.tick += dt

        if s.tick >= s.activityEndTick {
            finish(&s, genome: genome)
            choose(&s, genome: genome)
        }
    }

    private static func hibernate(_ s: inout CreatureState, genome: Genome, d: Double, minutes: Int64) {
        let b = genome.temperament.baseline
        var p = s.pressures
        p.arousal = M.approach(p.arousal, 0.05, d / 7200)
        p.fatigue = M.approach(p.fatigue, 0.1, d / 7200)
        p.unease = M.approach(p.unease, b.unease * 0.5, d / 7200)
        p.valence = M.approach(p.valence, b.valence, d / 7200)
        p.curiosity = M.approach(p.curiosity, b.curiosity, d / 7200)
        p.warmth = M.approach(p.warmth, b.warmth, d / 7200)
        p.clampAll()
        s.pressures = p
        s.wants.rest = M.approach(s.wants.rest, 0.1, d / 7200)
        s.wants.solitude = M.approach(s.wants.solitude, 0, d / 7200)
        s.bond.roughness = 0
        if minutes > 0 {
            fadeMemories(&s, seconds: Double(minutes * 60) * 0.25)
            recover(&s, seconds: Double(minutes * 60))
            stepWorld(&s, genome: genome, seconds: Double(minutes * 60))
        }
    }

    /// Habituation wears off, learned meanings fade very slowly, and boredom lifts.
    private static func recover(_ s: inout CreatureState, seconds: Double) {
        for i in s.mind!.percepts.indices {
            s.mind!.percepts[i].familiarity = M.approach(
                s.mind!.percepts[i].familiarity, 0, seconds / (36 * 3600))
            s.mind!.percepts[i].liking = M.approach(s.mind!.percepts[i].liking, 0, seconds / (60 * 86_400))
        }
        s.mind!.boredom = M.approach(s.mind!.boredom, 0, seconds / 7200)
    }

    private static func activityArousal(_ a: Activity) -> Double {
        switch a {
        case .sleep: -0.25
        case .drift: 0
        case .explore: 0.1
        case .approach: 0.05
        case .watch: 0
        case .hide: -0.05
        case .play: 0.25
        case .gather, .build: 0.05
        }
    }

    /// The standing signals its senses report, reduced to what the laws use.
    private struct Surroundings {
        /// 0 in daylight or unknown, 1 in the dark.
        var darkness = 0.0
        var lightKnown = false
        /// In a pocket or face down: something right against the screen.
        var pocketed = false
        var charging = false
        /// Being carried along: 0 when still, up to 1 in a vehicle.
        var carried = 0.0
        /// Someone is looking at it right now.
        var lookedAt = false

        init(_ s: CreatureState) {
            guard let m = s.mind else { return }
            if let light = m.current(.light) {
                lightKnown = true
                darkness = RulesV2.darkness(light.kind, level: light.level)
            }
            pocketed = m.current(.proximity)?.kind == "near"
            charging = m.current(.power)?.kind == "charging"
            if let motion = m.current(.motion) { carried = RulesV2.speed(motion.kind) }
            lookedAt = s.userPresent && m.current(.presence)?.kind == "face"
        }

        /// The clock's pull toward sleep, softened by light and deepened by darkness.
        func circadian(night: Bool) -> Double {
            (night ? 0.3 : 0) * (lightKnown ? 0.6 + 0.4 * darkness : 1) + 0.15 * darkness
        }
    }

    static func darkness(_ kind: String, level: Double) -> Double {
        switch kind {
        case "dark": 1
        case "dim": 0.6
        case "room": 0.2
        case "bright", "sun": 0
        default: 1 - level
        }
    }

    /// How fast a kind of motion carries it along, 0 for staying put.
    static func speed(_ kind: String) -> Double {
        switch kind {
        case "walking": 0.4
        case "cycling": 0.6
        case "running": 0.7
        case "vehicle": 0.8
        default: 0
        }
    }

    // MARK: Anticipation

    /// How much now is near a time you usually arrive, in [0, 1]. Looks twenty minutes ahead.
    /// Needs a few arrivals before it means anything.
    static func anticipation(_ s: CreatureState) -> Double {
        // Anticipating you comes with being a juvenile; arrivals are noted from the start.
        guard phase(s) >= .juvenile, let bins = s.mind?.arrivals, bins.count == 24 else { return 0 }
        var total = 0.0
        for x in bins { total += x }
        guard total >= 2 else { return 0 }
        let hour = Int(((s.localSecondOfDay + 1200) / 3600) % 24)
        let around = bins[hour] + 0.5 * (bins[(hour + 23) % 24] + bins[(hour + 1) % 24])
        let share = around / total
        return M.clamp(M.smoothstep(0.15, 0.5, share) * min(1, total / 6))
    }

    // MARK: Mind

    private static func finish(_ s: inout CreatureState, genome: Genome) {
        let t = genome.temperament
        let a = s.activity
        var reward = s.pressures.valence - s.activityStartValence

        switch a {
        case .gather:
            // Most gathering comes to nothing you'd notice; sometimes it leaves something behind.
            // A grazer is mostly eating, so it leaves less than a collecting larva.
            if s.rng.unit() < (phase(s) >= .juvenile ? 0.1 : 0.2) {
                makeTrace(s.rng.unit() < 0.7 ? .pebble : .nest, in: &s)
                reward += 0.05
            }
            s.wants.making = M.clamp(s.wants.making - 0.3)
        case .build:
            if s.rng.unit() < 0.45 {
                makeTrace(s.rng.unit() < 0.6 ? .stack : .scribble, in: &s)
                reward += 0.08
            }
            s.wants.making = M.clamp(s.wants.making - 0.5)
        case .explore:
            s.wants.novelty = M.clamp(s.wants.novelty - 0.2)
        default:
            break
        }

        // Habits drift toward what went well, and slowly forget, so no single habit runs away.
        s.adjustHabit(a, by: -0.04 * s.habit(a) + t.learning * 0.2 * reward)
        if s.activityEndTick > s.activityStartTick { s.lastActivity = a }

        // Noticing its own routine: a sequence it has just been through again wears on it, and the
        // weariness turns into wanting something new. Sleep is a need, not a routine.
        let recent = s.mind!.recent
        if a != .sleep, recent.count >= 3 {
            let n = recent.count
            let seen = echoes(recent, recent[n - 3], recent[n - 2], recent[n - 1], before: n - 3)
            if seen > 0 {
                s.mind!.boredom = M.clamp(s.mind!.boredom + 0.12 * (0.5 + t.curiosity) * Double(min(seen, 3)))
            } else {
                s.mind!.boredom = M.clamp(s.mind!.boredom - 0.08)
            }
        }
        s.wants.novelty = M.clamp(s.wants.novelty + 0.1 * s.mind!.boredom)
    }

    /// How often the sequence `x, y, z` starts at an index below `limit` in `recent`.
    private static func echoes(_ recent: [Activity], _ x: Activity, _ y: Activity, _ z: Activity, before limit: Int) -> Int {
        var count = 0
        var j = 0
        while j < limit && j + 2 < recent.count {
            if recent[j] == x && recent[j + 1] == y && recent[j + 2] == z { count += 1 }
            j += 1
        }
        return count
    }

    private static func choose(_ s: inout CreatureState, genome: Genome) {
        let t = genome.temperament
        let p = s.pressures
        let w = s.wants
        let present = s.userPresent
        let night = s.isNight
        let trust = s.bond.trust
        let world = Surroundings(s)
        let mind = s.mind!
        let waiting = present ? 0 : anticipation(s)
        let boredom = mind.boredom
        let recent = mind.recent
        let faceFamiliarity = mind.percept(.presence, "face")?.familiarity ?? 0
        let stage = phase(s)
        let hunger = hunger(s)
        let light = s.world?.light ?? 0
        let food = s.world?.patches.map(\.biomass).max() ?? 0

        func utility(_ a: Activity) -> Double? {
            guard can(a, at: stage) else { return nil }
            if a.needsCompany && !present {
                // Waiting by the glass near a time you usually come. Only watching; it never
                // approaches someone who isn't there.
                guard a == .watch, waiting > 0.15 else { return nil }
            }
            var u: Double
            switch a {
            case .sleep:
                u = w.rest * 1.2 + (night ? 0.4 : 0) - (present ? 0.15 : 0) - 0.3 * p.arousal
                if p.fatigue > 0.85 { u += 0.5 }
            case .drift:
                u = 0.15 + 0.1 * (1 - p.arousal)
            case .explore:
                u = w.novelty * 0.9 + p.curiosity * 0.4 - p.unease * 0.4 - p.fatigue * 0.3
            case .approach:
                u = w.closeness * 0.9 + p.warmth * 0.4 + trust * 0.3 - p.unease * 0.5
                    - w.solitude * 0.5
            case .watch:
                if present {
                    u = 0.2 + p.curiosity * 0.3 + s.bond.familiarity * 0.2 - w.solitude * 0.3
                } else {
                    u = 0.05 + 0.5 * waiting * (0.5 + t.sociability) + p.curiosity * 0.1
                        - w.solitude * 0.3
                }
            case .hide:
                u = p.unease + w.solitude * 0.8 + (present ? (1 - trust) * 0.25 : 0) - 0.1
            case .play:
                u = w.play * 0.9 + p.arousal * 0.3 + (present ? 0.15 * trust : 0) - p.fatigue * 0.5
                    - p.unease * 0.4
            case .gather:
                u = w.making * (present ? 0.5 : 0.7) + p.curiosity * 0.15 - p.fatigue * 0.3
            case .build:
                u = w.making * (present ? 0.6 : 0.9) - 0.1 - p.fatigue * 0.3 - p.unease * 0.3
            }
            u += s.habit(a) * 0.25

            // What the senses say.
            if world.pocketed {
                switch a {
                case .sleep: u += 0.2
                case .drift: u += 0.1
                case .explore, .play, .gather, .build, .approach: u -= 0.25
                default: break
                }
            }
            if a == .sleep { u += 0.15 * world.darkness }
            if a == .explore { u += 0.2 * world.carried * (0.5 + t.curiosity) }
            if a == .hide { u += 0.1 * world.carried * (1 - t.boldness) }
            if world.lookedAt {
                // Being looked at: it looks back, less so once your face is old news.
                if a == .watch { u += 0.3 * (1 - 0.6 * faceFamiliarity) }
                if a == .approach { u += 0.1 * t.sociability }
            }

            // Boredom: steer away from repeating a recent sequence, toward something new.
            if a != .sleep, recent.count >= 2 {
                let n = recent.count
                let seen = echoes(recent, recent[n - 2], recent[n - 1], a, before: n - 2)
                u -= 0.2 * Double(min(seen, 4)) * (0.5 + boredom)
            }
            if a == .explore { u += 0.25 * boredom }
            if a == .play { u += 0.15 * boredom * (0.5 + t.playfulness) }

            // Its body and its world: a cell turns toward light; a hungry grazer goes for food.
            if a == .explore && stage == .cell { u += 0.15 * light }
            // Hunger pulls it to graze only where there is something to eat; otherwise it roams.
            if a == .gather && stage >= .juvenile { u += (0.5 * hunger + 0.1) * M.smoothstep(0.05, 0.4, food) }
            return u
        }

        // Weighted choice. Decisive temperaments sharpen the weights (integer power, no exp).
        let sharpness = 1 + Int(t.decisiveness * 5)
        var options: [(Activity, Double)] = []
        var total = 0.0
        for a in Activity.allCases {
            guard let u = utility(a) else { continue }
            let weight = M.ipow(max(u, 0) + 0.02, sharpness)
            options.append((a, weight))
            total += weight
        }
        var pick = s.rng.unit() * total
        var chosen = options[options.count - 1].0
        for (a, weight) in options {
            if pick < weight {
                chosen = a
                break
            }
            pick -= weight
        }

        if chosen == .sleep && night { noteFirst(.nightSleep, in: &s) }
        let (lo, hi) = duration(chosen, night: night)
        begin(chosen, until: s.tick + lo + Int64(s.rng.unit() * Double(hi - lo)), in: &s)
        if chosen == .gather || chosen == .build { pickPatch(for: chosen, in: &s) }
    }

    private static func duration(_ a: Activity, night: Bool) -> (Int64, Int64) {
        switch a {
        case .sleep: night ? (1800, 3600) : (600, 1800)
        case .drift: (20, 90)
        case .explore: (60, 400)
        case .approach: (15, 60)
        case .watch: (20, 120)
        case .hide: (30, 300)
        case .play: (20, 120)
        case .gather: (120, 900)
        case .build: (300, 1800)
        }
    }

    private static func begin(_ a: Activity, until end: Int64, in s: inout CreatureState) {
        s.activity = a
        s.activityStartTick = s.tick
        s.activityEndTick = end
        s.activityStartValence = s.pressures.valence
        if s.mind == nil { s.mind = Mind() }
        // Heading somewhere only while gathering or building (`choose` picks the patch).
        if a != .gather && a != .build { s.world?.target = nil }
        // Only changes of activity make a sequence; carrying on doesn't.
        if s.mind!.recent.last != a {
            s.mind!.recent.append(a)
            if s.mind!.recent.count > recentCapacity { s.mind!.recent.removeFirst() }
        }
    }

    /// Ends the current activity now; the next step picks a new one.
    static func interrupt(_ s: inout CreatureState) {
        s.activityEndTick = s.tick
    }

    // MARK: Events

    public static func apply(_ event: Event, to s: inout CreatureState, genome: Genome) {
        ensure(&s, genome: genome)
        let t = genome.temperament
        switch event {
        case .migrated:
            // Coming from an older rule version: `ensure` gave it an empty mind, a world, and
            // growth seeded from its age and life so far. Its nature is otherwise unchanged.
            return

        case .sensed(let sense):
            perceive(sense, in: &s, genome: genome)

        case .sessionBegan:
            let away = s.bond.lastSeenTick.map { s.tick - $0 } ?? 0
            let wasHibernating = s.hibernating
            let wasPresent = s.userPresent
            let waiting = wasPresent ? 0 : anticipation(s)
            s.userPresent = true
            s.hibernating = false
            if !wasPresent, s.mind!.arrivals.count == 24 {
                // When you came: older arrivals count for less and less.
                let hour = Int(s.localSecondOfDay / 3600)
                for i in s.mind!.arrivals.indices { s.mind!.arrivals[i] *= 0.95 }
                s.mind!.arrivals[hour] += 1
            }
            // Absence never changes trust. A reunion is only ever glad.
            if s.bond.lastSeenTick != nil && away >= 600 {
                let days = min(Double(away) / 86_400, 3)
                let joy = M.clamp(
                    0.1 + 0.3 * t.sociability + 0.2 * s.bond.familiarity + 0.1 * days / 3)
                s.pressures.arousal += joy * (wasHibernating ? 0.3 : 1)
                s.pressures.warmth += joy * 0.5 + 0.1 * waiting
                s.pressures.valence += joy * 0.3
                s.pressures.clampAll()
                s.wants.closeness = max(s.wants.closeness, 0.4 + 0.3 * t.sociability)
                remember(
                    .reunion(awaySeconds: away),
                    salience: M.clamp(0.2 + Double(away) / (7 * 86_400) * 0.5), in: &s)
                noteFirst(.reunion, in: &s)
                if wasHibernating {
                    // A slow, glad waking.
                    begin(.sleep, until: s.tick + 30 + Int64(s.rng.unit() * 60), in: &s)
                } else if !(s.activity == .sleep && s.isNight) {
                    interrupt(&s)
                }
            }

        case .sessionEnded:
            s.userPresent = false
            s.bond.lastSeenTick = s.tick
            // Nobody is looking or handling it any more.
            s.mind!.current.removeAll { $0.channel == .presence || $0.channel == .handling }
            if s.activity.needsCompany { interrupt(&s) }

        case .touch(let touch):
            applyTouch(touch, to: &s, genome: genome)

        case .praise:
            let a = s.lastActivity ?? s.activity
            s.adjustHabit(a, by: 0.15 * (0.5 + t.learning))
            s.pressures.valence = M.clamp(s.pressures.valence + 0.05)
            s.bond.familiarity += 0.004 * (1 - s.bond.familiarity)
            s.growth!.care += 0.01
            associate(tone: 0.7, in: &s, genome: genome)

        case .clock(let offset):
            s.utcOffsetSeconds = offset

        case .imagined(let thought):
            // Recalling a memory strengthens it.
            for id in thought.memoryRefs {
                if let i = s.memories.firstIndex(where: { $0.id == id }) {
                    s.memories[i].salience = M.clamp(s.memories[i].salience + 0.1)
                }
            }
            s.pressures.valence = M.clamp(s.pressures.valence + 0.05 * thought.tone)
        }
    }

    private static func applyTouch(_ touch: Touch, to s: inout CreatureState, genome: Genome) {
        let t = genome.temperament
        let st = touch.strength
        let sleeping = s.activity == .sleep
        noteFirst(.touch, in: &s)
        // How the treatment felt, for what it learns about whatever is around.
        var tone = 0.0

        switch touch.kind {
        case .stroke:
            s.pressures.warmth += 0.04 * (0.5 + s.bond.trust) * st
            s.pressures.unease -= 0.05 * st
            s.pressures.valence += 0.02 * st
            s.wants.closeness -= 0.08
            if s.bond.roughness < 0.5 {
                s.bond.trust += 0.012 * (1 - s.bond.trust) * st
                s.bond.familiarity += 0.006 * (1 - s.bond.familiarity)
                tone = st
            }
            if sleeping { s.pressures.arousal += 0.02 }
            noteFirst(.stroke, in: &s)

        case .poke:
            s.pressures.arousal += 0.12 * st
            s.pressures.curiosity += 0.05
            s.bond.roughness += 0.25 * st
            s.bond.familiarity += 0.003 * (1 - s.bond.familiarity)
            if sleeping {
                s.pressures.unease += 0.04
                interrupt(&s)
            }

        case .hold:
            s.pressures.warmth += 0.06
            s.pressures.arousal -= 0.05
            s.wants.closeness -= 0.2
            if s.bond.trust < 0.2 && t.boldness < 0.4 {
                // Held by someone it doesn't know yet.
                s.pressures.unease += 0.05
            } else {
                s.bond.trust += 0.015 * (1 - s.bond.trust) * (1 - s.pressures.unease)
                tone = 0.6
            }
            noteFirst(.held, in: &s)

        case .shake:
            s.bond.roughness += st
            s.pressures.unease += 0.35 * st
            s.pressures.arousal += 0.3 * st
            s.pressures.valence -= 0.15 * st
            s.bond.trust -= 0.06 * st * (1 - 0.5 * s.bond.familiarity)
            remember(.scare, salience: 0.5 + 0.4 * st, in: &s)
            noteFirst(.scare, in: &s)
            begin(.hide, until: s.tick + 60 + Int64(s.rng.unit() * 240), in: &s)
            tone = -(0.5 + 0.5 * st)
        }

        // Many pokes in a short time add up to rough handling.
        if touch.kind != .shake && s.bond.roughness > 1 {
            s.pressures.unease += 0.1
            s.bond.trust -= 0.01
            s.bond.roughness = 0.5
            tone = -0.4
        }

        if st >= 0.8 && touch.kind != .shake {
            remember(.touch(touch.kind), salience: 0.3, in: &s)
        }

        s.pressures.clampAll()
        s.wants.clampAll()
        s.bond.trust = M.clamp(s.bond.trust)
        s.bond.familiarity = M.clamp(s.bond.familiarity)

        worldTouched(touch, gentle: tone > 0, in: &s)
        if tone != 0 { associate(tone: tone, in: &s, genome: genome) }
    }

    // MARK: Senses

    /// Takes in one sensed signal. Never touches trust, familiarity with you or roughness: a sense
    /// is not treatment, so even a fall can scare it but not make it trust you less.
    private static func perceive(_ sense: Sense, in s: inout CreatureState, genome: Genome) {
        // `Life.record` refuses malformed senses; a hand-edited log could still hold one.
        guard Sense.isValidKind(sense.kind) else { return }
        let t = genome.temperament
        let ch = sense.channel
        let kind = sense.kind
        let lv = Sense.quantize(sense.level)
        let previous = s.mind!.current(ch)
        let i = perceptIndex(ch, kind, in: &s)
        let familiarity = s.mind!.percepts[i].familiarity
        // Habituation: what it knows well moves it less. Deep asleep, the world barely reaches it.
        let damp = s.hibernating ? 0.3 : 1
        let g = (1 - 0.8 * familiarity) * damp
        // Danger habituates more slowly.
        let gDanger = (1 - 0.7 * familiarity) * damp
        let trust = s.bond.trust
        let before = s.pressures
        let wantsBefore = s.wants
        var p = s.pressures
        var w = s.wants
        // How hard it was jolted; enough of a jolt makes it drop what it is doing.
        var jolt = 0.0
        // Gentle signals that change what it should be doing now, without a fright.
        var reconsider = false

        switch ch {
        case .motion:
            let v = speed(kind)
            if v > 0 {
                // Carried along: the world goes by.
                w.novelty += 0.15 * g * v * (0.5 + t.curiosity)
                p.curiosity += 0.08 * g * v
                p.arousal += 0.06 * g * v
                if v > 0.5 { p.unease += 0.06 * g * v * (1 - t.boldness) }
                reconsider = previous.map { speed($0.kind) == 0 } ?? true
            } else if kind == "held" {
                p.warmth += 0.03 * g
                w.closeness -= 0.05 * g
            } else if kind == "still" {
                p.arousal -= 0.02 * g
            } else {
                p.curiosity += 0.03 * g
            }

        case .handling:
            let amount = 0.5 + 0.5 * lv
            switch kind {
            case "lifted":
                p.arousal += 0.05 * g
                p.curiosity += 0.03 * g
            case "tilted", "turned":
                p.curiosity += 0.04 * g
                p.arousal += 0.03 * g
                w.play += 0.06 * g * t.playfulness
            case "rocked":
                // Soothing.
                p.unease -= 0.08 * g * amount
                p.arousal -= 0.05 * g * amount
                p.warmth += 0.03 * g
                p.fatigue += 0.02 * g
            case "dropped":
                // A scare, not a treatment: it doesn't know whose fault a fall is.
                let fright = amount * gDanger
                p.unease += 0.35 * fright * (1 - 0.4 * t.boldness)
                p.arousal += 0.3 * fright
                p.valence -= 0.1 * fright
                jolt = fright
                remember(.scare, salience: 0.4 + 0.3 * amount, in: &s)
                noteFirst(.scare, in: &s)
            default:
                p.curiosity += 0.02 * g
            }

        case .sound:
            // A loud sound out of quiet startles; how much depends on how bold it is.
            let jump = lv - (previous?.level ?? 0)
            let sudden = M.clamp((jump - 0.25) / 0.5) * M.smoothstep(0.5, 0.9, lv)
            let startle = sudden * gDanger * (1 - 0.6 * t.boldness)
            p.unease += 0.3 * startle
            p.arousal += 0.25 * startle
            p.curiosity += 0.1 * sudden * g * t.boldness
            jolt = startle
            switch kind {
            case "quiet":
                p.arousal -= 0.03 * g
                p.unease -= 0.02 * g
            case "speech", "laughter":
                if trust > 0.35 {
                    // Your voice, or voices near you, when it feels safe with you.
                    w.closeness += 0.12 * g * t.sociability * trust
                    p.warmth += 0.03 * g * trust
                    if kind == "laughter" { p.valence += 0.03 * g * trust }
                } else {
                    p.curiosity += 0.03 * g
                    p.unease += 0.03 * g * (1 - t.boldness)
                }
            case "music":
                p.arousal += 0.08 * g * (0.3 + 0.7 * lv) * (0.5 + t.playfulness)
                w.play += 0.15 * g * t.playfulness
                p.valence += 0.02 * g
                reconsider = t.playfulness > 0.5
            case "crying":
                // Someone in distress: unsettling, and if it trusts you, it draws nearer.
                p.arousal += 0.04 * g
                p.unease += 0.04 * g * (1 - t.boldness)
                w.closeness += 0.1 * g * t.sociability * trust
            case "rain":
                rain(&p, &w, g: 0.5 * g, t)
            case "water":
                rain(&p, &w, g: 0.4 * g, t)
            case "wind":
                p.arousal += 0.03 * g
                p.curiosity += 0.03 * g
            case "bird", "cat":
                // Another creature: fascinating if curious and bold, a little alarming if not.
                p.curiosity += 0.08 * g * t.curiosity
                w.novelty += 0.05 * g
                p.unease += 0.03 * g * (1 - t.boldness)
            default:
                p.curiosity += 0.05 * g * t.curiosity
                p.arousal += 0.04 * g * lv
                p.unease += 0.03 * g * lv * (1 - t.boldness)
            }

        case .light:
            let dark = darkness(kind, level: lv)
            let wasDark = previous.map { darkness($0.kind, level: $0.level) } ?? 0.3
            if dark > wasDark {
                p.arousal -= 0.04 * g * dark
            } else {
                p.arousal += 0.04 * g * (1 - dark)
                if kind == "sun" { p.valence += 0.02 * g }
            }

        case .presence:
            if kind == "face" {
                // Being looked at.
                w.closeness += 0.06 * g * t.sociability
                p.warmth += 0.03 * g * (0.5 + trust)
                p.arousal += 0.03 * g
                if trust < 0.25 && t.boldness < 0.4 { p.unease += 0.03 * g }
                reconsider = s.activity == .drift
            }

        case .proximity:
            if kind == "near" {
                // In the dark of a pocket: it goes quiet.
                p.arousal -= 0.06 * g
                switch s.activity {
                case .play, .explore, .approach, .watch, .gather, .build: reconsider = true
                default: break
                }
            } else {
                p.curiosity += 0.04 * g
                p.arousal += 0.02 * g
            }

        case .weather:
            let cold = M.clamp((0.3 - lv) / 0.3)
            let hot = M.clamp((lv - 0.75) / 0.25)
            w.closeness += 0.06 * g * cold * t.sociability
            p.fatigue += 0.03 * g * hot
            switch kind {
            case "rain": rain(&p, &w, g: g, t)
            case "snow":
                p.curiosity += 0.1 * g
                w.novelty += 0.1 * g
                p.valence += 0.03 * g
            case "storm":
                let fear = g * (1 - 0.5 * t.boldness)
                p.unease += 0.15 * fear
                p.arousal += 0.08 * g
                w.closeness += 0.05 * g * t.sociability * trust
                jolt = 0.5 * fear
            case "clear": p.valence += 0.02 * g
            case "cloudy": p.arousal -= 0.02 * g
            case "fog":
                p.curiosity += 0.04 * g
                p.unease += 0.03 * g * (1 - t.boldness)
            case "wind":
                p.arousal += 0.04 * g
                w.play += 0.03 * g * t.playfulness
            default: p.curiosity += 0.02 * g
            }

        case .place:
            switch kind {
            case "new":
                let novelty = 0.5 + 0.5 * lv
                w.novelty += 0.2 * g * novelty
                p.curiosity += 0.1 * g
                p.unease += 0.12 * g * (1 - t.boldness) * novelty
                reconsider = true
            case "familiar": p.curiosity += 0.03 * g
            case "home":
                p.unease -= 0.05 * g
                p.warmth += 0.02 * g
            default: p.curiosity += 0.03 * g
            }

        case .power:
            switch kind {
            case "charging": p.arousal -= 0.03 * g
            case "low": p.fatigue += 0.02 * g
            default: break
            }

        case .activity:
            // Where did you go? It is curious about your life out there.
            let amount = (0.3 + 0.7 * lv) * (kind == "travelled" ? 1.3 : 1)
            switch kind {
            case "rested": p.warmth += 0.02 * g
            default:
                p.curiosity += 0.08 * g * amount
                w.novelty += 0.1 * g * amount
                w.closeness += 0.05 * g * amount * t.sociability
            }
        }

        // What it has learned this means.
        let liking = s.mind!.percepts[i].liking
        let weight = 0.5 + 0.5 * g
        p.valence += 0.08 * liking * weight
        if liking > 0 {
            w.closeness += 0.1 * liking * weight * t.sociability
            w.play += 0.05 * liking * weight * t.playfulness
            p.warmth += 0.03 * liking * weight
        } else {
            p.unease += 0.1 * -liking * weight * (1 - 0.5 * t.boldness)
            w.solitude += 0.05 * -liking * weight
        }

        p.clampAll()
        w.clampAll()
        s.pressures = p
        s.wants = w

        // It just happened alongside a treatment: take on some of that feeling.
        if let at = s.mind!.lastTreatmentTick, s.tick - at <= afterTreatmentWindow, phase(s) >= .juvenile {
            learn(i, tone: s.mind!.lastTreatmentTone, in: &s, genome: genome)
        }

        worldFeels(Sense(ch, kind, level: lv), gain: g, in: &s, genome: genome)

        // Habituation: each exposure makes it more familiar.
        s.mind!.percepts[i].familiarity += 0.2 * (1 - familiarity)
        s.mind!.percepts[i].lastTick = s.tick
        let now = Mind.Current(channel: ch, kind: kind, level: lv, tick: s.tick)
        if let c = s.mind!.current.firstIndex(where: { $0.channel == ch }) {
            s.mind!.current[c] = now
        } else {
            s.mind!.current.append(now)
        }

        // A first is kept for good (bounded by `noticedCapacity`); how much it matters is how much
        // it moved it.
        let key = ch.rawValue + ":" + kind
        if !s.mind!.noticed.contains(key) && s.mind!.noticed.count < noticedCapacity {
            s.mind!.noticed.append(key)
            let impact = change(before, s.pressures) + 0.5 * change(wantsBefore, s.wants)
            let salience = M.clamp(0.3 + 1.5 * impact + 0.2 * lv)
            remember(.firstSensed(channel: ch, kind: kind), salience: salience, pinned: true, in: &s)
        }

        if !s.hibernating {
            let sleeping = s.activity == .sleep
            if jolt > (sleeping ? 0.25 : 0.1) || (reconsider && !sleeping) { interrupt(&s) }
        }
    }

    private static func rain(_ p: inout Pressures, _ w: inout Wants, g: Double, _ t: Genome.Temperament) {
        // Interesting to a curious one, calming to the rest.
        let interest = t.curiosity
        p.curiosity += 0.08 * g * interest
        w.novelty += 0.06 * g * interest
        p.unease -= 0.05 * g * (1 - interest)
        p.arousal -= 0.05 * g * (1 - interest)
    }

    private static func change(_ a: Pressures, _ b: Pressures) -> Double {
        abs(a.arousal - b.arousal) + abs(a.valence - b.valence) + abs(a.curiosity - b.curiosity)
            + abs(a.fatigue - b.fatigue) + abs(a.unease - b.unease) + abs(a.warmth - b.warmth)
    }

    private static func change(_ a: Wants, _ b: Wants) -> Double {
        abs(a.rest - b.rest) + abs(a.closeness - b.closeness) + abs(a.novelty - b.novelty)
            + abs(a.play - b.play) + abs(a.solitude - b.solitude) + abs(a.making - b.making)
    }

    /// The percept for this sense, made if new. When the table is full, the least meaningful one
    /// (least familiar and least felt, then longest unseen, then first in the table) makes room.
    private static func perceptIndex(_ ch: Sense.Channel, _ kind: String, in s: inout CreatureState) -> Int {
        if let i = s.mind!.percepts.firstIndex(where: { $0.channel == ch && $0.kind == kind }) { return i }
        let fresh = Mind.Percept(channel: ch, kind: kind, familiarity: 0, liking: 0, lastTick: s.tick)
        if s.mind!.percepts.count < perceptCapacity {
            s.mind!.percepts.append(fresh)
            return s.mind!.percepts.count - 1
        }
        var weakest = 0
        for (i, x) in s.mind!.percepts.enumerated() {
            let y = s.mind!.percepts[weakest]
            let sx = x.familiarity + abs(x.liking)
            let sy = y.familiarity + abs(y.liking)
            if sx < sy || (sx == sy && x.lastTick < y.lastTick) { weakest = i }
        }
        s.mind!.percepts[weakest] = fresh
        return weakest
    }

    /// A treatment just happened: everything still around takes on some of how it felt.
    private static func associate(tone: Double, in s: inout CreatureState, genome: Genome) {
        s.mind!.lastTreatmentTick = s.tick
        s.mind!.lastTreatmentTone = tone
        // Learning likes comes with being a juvenile.
        guard phase(s) >= .juvenile else { return }
        for c in s.mind!.current where s.tick - c.tick <= cooccurrenceWindow {
            if let i = s.mind!.percepts.firstIndex(where: { $0.channel == c.channel && $0.kind == c.kind }) {
                learn(i, tone: tone, in: &s, genome: genome)
            }
        }
    }

    /// Moves what a percept means toward `tone`. What is already familiar is learned about more
    /// slowly, so the room's light doesn't soak up every feeling.
    private static func learn(_ i: Int, tone: Double, in s: inout CreatureState, genome: Genome) {
        let familiarity = s.mind!.percepts[i].familiarity
        let rate = 0.15 * (0.5 + genome.temperament.learning) * (1 - 0.6 * familiarity)
        s.mind!.percepts[i].liking = M.clamp(M.approach(s.mind!.percepts[i].liking, tone, rate), -1, 1)
    }

    // MARK: Memory and traces

    private static let memoryCapacity = 300
    private static let traceCapacity = 12

    static func remember(_ kind: MemoryItem.Kind, salience: Double, pinned: Bool = false, in s: inout CreatureState) {
        s.memories.append(
            MemoryItem(id: s.nextID, tick: s.tick, kind: kind, salience: M.clamp(salience), pinned: pinned))
        s.nextID += 1
        if s.memories.count > memoryCapacity {
            var weakest: Int?
            for (i, m) in s.memories.enumerated() where !m.pinned {
                if weakest == nil || m.salience < s.memories[weakest!].salience { weakest = i }
            }
            if let i = weakest { s.memories.remove(at: i) }
        }
    }

    private static func noteFirst(_ first: First, in s: inout CreatureState) {
        guard !s.has(first) else { return }
        s.firsts.append(first)
        remember(.first(first), salience: 1, pinned: true, in: &s)
    }

    private static func fadeMemories(_ s: inout CreatureState, seconds: Double) {
        let fade = seconds / (10 * 86_400)
        for i in s.memories.indices where !s.memories[i].pinned {
            s.memories[i].salience -= s.memories[i].salience * fade
        }
        s.memories.removeAll { !$0.pinned && $0.salience < 0.04 }
    }

    private static func makeTrace(_ kind: Trace.Kind, in s: inout CreatureState) {
        var x = 0.1 + 0.8 * s.rng.unit()
        var y = 0.55 + 0.35 * s.rng.unit()
        // Left near the patch it went to, where it becomes substrate.
        if let patch = s.world?.targetPatch {
            x = M.clamp(patch.x + 0.2 * (x - 0.5), 0.05, 0.95)
            y = M.clamp(patch.y + 0.15 * (y - 0.725), 0.5, 0.95)
        }
        let trace = Trace(
            id: s.nextID, tick: s.tick, kind: kind, x: x, y: y,
            variant: s.rng.next(), madeAlone: !s.userPresent)
        enrich(nearX: x, y: y, in: &s)
        s.nextID += 1
        s.traces.append(trace)
        if s.traces.count > traceCapacity { s.traces.removeFirst() }
        remember(.made(traceID: trace.id), salience: 0.3, in: &s)
        noteFirst(.made, in: &s)
    }
}
