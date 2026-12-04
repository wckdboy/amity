// FROZEN once a creature lives under it. Do not change behavior here: the golden test in
// RulesV1GoldenTests pins it. Put new behavior in RulesV2. Portable arithmetic only (AGENTS.md).

/// The first laws of a Phren's life.
public enum RulesV1: LifeRules {
    public static let version = 1

    private typealias M = PortableMath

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
            rng: Rng(seed: genome.seed)
        )
        noteFirst(.hatching, in: &s)
        return s
    }

    // MARK: Time

    public static func step(_ s: inout CreatureState, genome: Genome, dt: Int64) {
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

        // Inner weather.
        let arousalTarget = M.clamp(
            b.arousal * (night ? 0.7 : 1) + activityArousal(s.activity) - 0.3 * p.fatigue
                + (s.userPresent ? 0.05 : 0))
        p.arousal = M.approach(p.arousal, arousalTarget, d / 300)

        if sleeping {
            p.fatigue -= d / (5 * 3600)
        } else {
            p.fatigue += d / (15 * 3600) * (0.5 + p.arousal)
        }

        let valenceTarget = M.clamp(
            b.valence + 0.15 * (p.warmth - 0.5) - 0.3 * p.unease * (0.5 + t.coupling))
        p.valence = M.approach(p.valence, valenceTarget, d / 1800)

        let curiosityTarget = M.clamp(
            b.curiosity + 0.3 * w.novelty - 0.4 * p.unease * (0.5 + t.coupling) - 0.3 * p.fatigue)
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

        // Wants build.
        w.rest = M.clamp(p.fatigue * 0.8 + (night ? 0.3 : 0))
        if s.userPresent {
            w.closeness += d / 1800 * t.sociability
        } else {
            // Missing you settles at a gentle level; it never piles up into need.
            w.closeness = M.approach(w.closeness, 0.6 * t.sociability, d / (6 * 3600))
        }
        w.novelty += d / 5400 * (0.5 + t.curiosity)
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

        if minutes > 0 { fadeMemories(&s, seconds: Double(minutes * 60)) }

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
        if minutes > 0 { fadeMemories(&s, seconds: Double(minutes * 60) * 0.25) }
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

    // MARK: Mind

    private static func finish(_ s: inout CreatureState, genome: Genome) {
        let t = genome.temperament
        let a = s.activity
        var reward = s.pressures.valence - s.activityStartValence

        switch a {
        case .gather:
            // Most gathering comes to nothing you'd notice; sometimes it leaves something behind.
            if s.rng.unit() < 0.2 {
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
    }

    private static func choose(_ s: inout CreatureState, genome: Genome) {
        let t = genome.temperament
        let p = s.pressures
        let w = s.wants
        let present = s.userPresent
        let night = s.isNight
        let trust = s.bond.trust

        func utility(_ a: Activity) -> Double? {
            if a.needsCompany && !present { return nil }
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
                u = 0.2 + p.curiosity * 0.3 + s.bond.familiarity * 0.2 - w.solitude * 0.3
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
            return u + s.habit(a) * 0.25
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
    }

    /// Ends the current activity now; the next step picks a new one.
    private static func interrupt(_ s: inout CreatureState) {
        s.activityEndTick = s.tick
    }

    // MARK: Events

    /// RulesV1 predates senses and refuses them; it accepts everything else. Explicit here so a
    /// change to the protocol's default can never alter how a V1 life is recorded or replayed.
    /// Frozen like the rest of this file.
    public static func refusal(of event: Event, in s: CreatureState) -> LifeError? {
        if case .sensed = event { return .sensesNotSupported(ruleVersion: version) }
        return nil
    }

    public static func apply(_ event: Event, to s: inout CreatureState, genome: Genome) {
        let t = genome.temperament
        switch event {
        case .sensed:
            // RulesV1 predates senses; it never sees them. (Added with the Sense event so the
            // switch stays exhaustive. No existing log contains a sense, so no life changes.)
            return
        case .migrated:
            // Never reaches a rule set: `Life` switches to the target version before applying it,
            // and nothing migrates to version 1. Added with the event so the switch stays exhaustive.
            return
        case .sessionBegan:
            let away = s.bond.lastSeenTick.map { s.tick - $0 } ?? 0
            let wasHibernating = s.hibernating
            s.userPresent = true
            s.hibernating = false
            // Absence never changes trust. A reunion is only ever glad.
            if s.bond.lastSeenTick != nil && away >= 600 {
                let days = min(Double(away) / 86_400, 3)
                let joy = M.clamp(
                    0.1 + 0.3 * t.sociability + 0.2 * s.bond.familiarity + 0.1 * days / 3)
                s.pressures.arousal += joy * (wasHibernating ? 0.3 : 1)
                s.pressures.warmth += joy * 0.5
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
            if s.activity.needsCompany { interrupt(&s) }

        case .touch(let touch):
            applyTouch(touch, to: &s, genome: genome)

        case .praise:
            let a = s.lastActivity ?? s.activity
            s.adjustHabit(a, by: 0.15 * (0.5 + t.learning))
            s.pressures.valence = M.clamp(s.pressures.valence + 0.05)
            s.bond.familiarity += 0.004 * (1 - s.bond.familiarity)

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

        switch touch.kind {
        case .stroke:
            s.pressures.warmth += 0.04 * (0.5 + s.bond.trust) * st
            s.pressures.unease -= 0.05 * st
            s.pressures.valence += 0.02 * st
            s.wants.closeness -= 0.08
            if s.bond.roughness < 0.5 {
                s.bond.trust += 0.012 * (1 - s.bond.trust) * st
                s.bond.familiarity += 0.006 * (1 - s.bond.familiarity)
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
        }

        // Many pokes in a short time add up to rough handling.
        if touch.kind != .shake && s.bond.roughness > 1 {
            s.pressures.unease += 0.1
            s.bond.trust -= 0.01
            s.bond.roughness = 0.5
        }

        if st >= 0.8 && touch.kind != .shake {
            remember(.touch(touch.kind), salience: 0.3, in: &s)
        }

        s.pressures.clampAll()
        s.wants.clampAll()
        s.bond.trust = M.clamp(s.bond.trust)
        s.bond.familiarity = M.clamp(s.bond.familiarity)
    }

    // MARK: Memory and traces

    private static let memoryCapacity = 300
    private static let traceCapacity = 12

    private static func remember(_ kind: MemoryItem.Kind, salience: Double, pinned: Bool = false, in s: inout CreatureState) {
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
        let trace = Trace(
            id: s.nextID, tick: s.tick, kind: kind,
            x: 0.1 + 0.8 * s.rng.unit(), y: 0.55 + 0.35 * s.rng.unit(),
            variant: s.rng.next(), madeAlone: !s.userPresent)
        s.nextID += 1
        s.traces.append(trace)
        if s.traces.count > traceCapacity { s.traces.removeFirst() }
        remember(.made(traceID: trace.id), salience: 0.3, in: &s)
        noteFirst(.made, in: &s)
    }
}
