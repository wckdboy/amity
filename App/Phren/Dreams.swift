import Foundation
import PhrenCore

// Dreams: while it sleeps, Phren's imagination goes over its real memories. A dream is a
// `Thought` (memories it is about, a tone, a glyph) recorded as an `.imagined` event; the core
// strengthens what was recalled and nudges its mood by the tone. How the dream plays as light is
// the view's business (`DreamLight.swift`).
//
// This file is the pure part: what a dream may be made of, how a proposal is checked before it is
// recorded, when it dreams, and the rule-based dreamer used when the on-device model isn't there.
// No UIKit, no FoundationModels, so the app tests compile it as it is.

// MARK: What a dream is made of

/// How a dream moves: the choreography the light follows. Chosen by the dreamer; used only by
/// the view, never recorded in the creature.
enum DreamShape: String, CaseIterable, Codable, Sendable {
    case returning, falling, warmth, chase, drifting, rain

    /// Seconds each remembered moment holds the stage.
    var segmentSeconds: Double {
        switch self {
        case .chase: 9
        case .drifting: 20
        case .warmth: 16
        case .returning, .falling, .rain: 14
        }
    }

    var index: Int { Self.allCases.firstIndex(of: self) ?? 0 }
}

/// How a memory shows inside the bell while it is dreamt.
enum DreamMotif: Int, CaseIterable, Codable, Sendable {
    /// Its hatching, or growing: the original palette swirling.
    case hatch = 0
    /// A touch: a warm, hand-shaped bloom.
    case hand
    /// Being held or rocked: a slow swaying wave.
    case rocked
    /// A reunion or recognising you: two lights meeting.
    case meeting
    /// A scare: a dark flicker.
    case scare
    /// Being stroked: a soft band passing over it.
    case caress
    /// Sleep and hibernation: embers drifting.
    case drift
    /// Something it made or noticed: a small cluster of stars.
    case cluster

    init(_ kind: MemoryItem.Kind) {
        switch kind {
        case .first(let f):
            switch f {
            case .hatching: self = .hatch
            case .touch: self = .hand
            case .stroke: self = .caress
            case .held: self = .rocked
            case .scare: self = .scare
            case .reunion, .recognition: self = .meeting
            case .nightSleep, .hibernation: self = .drift
            case .made: self = .cluster
            }
        case .touch(let t):
            switch t {
            case .poke: self = .hand
            case .stroke: self = .caress
            case .hold: self = .rocked
            case .shake: self = .scare
            }
        case .reunion: self = .meeting
        case .made: self = .cluster
        case .scare: self = .scare
        case .firstSensed(let channel, let kind):
            self = channel == .handling && kind == "rocked" ? .rocked : .cluster
        case .grew: self = .hatch
        }
    }

    /// How it felt, -1...1: what the rule-based dreamer's tone leans toward.
    var affect: Double {
        switch self {
        case .hatch: 0.45
        case .hand: 0.5
        case .rocked: 0.8
        case .meeting: 0.9
        case .scare: -0.8
        case .caress: 0.7
        case .drift: 0.25
        case .cluster: 0.35
        }
    }
}

/// The glyphs a dream may carry: small symbols, never words. The only values `Thought.glyph`
/// takes from a dream.
enum DreamGlyph {
    static let allowed = ["✶", "✧", "◌", "◍", "☾", "∿", "⁂", "≈"]

    static func isAllowed(_ glyph: String) -> Bool { allowed.contains(glyph) }

    /// The rule-based dreamer's choice for a motif.
    static func forMotif(_ m: DreamMotif) -> String {
        switch m {
        case .hatch: "✶"
        case .hand: "◍"
        case .rocked: "∿"
        case .meeting: "⁂"
        case .scare: "◌"
        case .caress: "≈"
        case .drift: "☾"
        case .cluster: "✧"
        }
    }
}

/// Short labels for a memory's kind: for the model's context and the journal. Never shown as
/// speech; the journal lists them as data.
enum DreamWords {
    static func kind(_ k: MemoryItem.Kind) -> String {
        switch k {
        case .first(let f):
            switch f {
            case .hatching: "hatching"
            case .touch: "first touch"
            case .stroke: "first stroke"
            case .held: "first held"
            case .scare: "first scare"
            case .reunion: "first reunion"
            case .recognition: "recognised you"
            case .nightSleep: "first night"
            case .made: "first made"
            case .hibernation: "first long sleep"
            }
        case .touch(let t):
            switch t {
            case .poke: "poked"
            case .stroke: "stroked"
            case .hold: "held"
            case .shake: "shaken"
            }
        case .reunion: "reunion"
        case .made: "made something"
        case .scare: "scare"
        case .firstSensed(let channel, let kind): "first \(channel.rawValue) \(kind)"
        case .grew(let phase): "grew \(phase)"
        }
    }

    /// "3h", "2d": how long ago, for the model's context and the journal.
    static func ago(_ seconds: Int64) -> String {
        let s = max(seconds, 0)
        if s < 3600 { return "\(s / 60)m" }
        if s < 86_400 { return "\(s / 3600)h" }
        return "\(s / 86_400)d"
    }
}

// MARK: A proposal, and checking it

/// A memory offered to the dreamer: real, existing now.
struct DreamMemory: Equatable, Sendable {
    var id: Int64
    var kind: MemoryItem.Kind
    var tick: Int64
    var salience: Double
    var pinned: Bool

    var motif: DreamMotif { DreamMotif(kind) }

    init(id: Int64, kind: MemoryItem.Kind, tick: Int64, salience: Double, pinned: Bool) {
        self.id = id
        self.kind = kind
        self.tick = tick
        self.salience = salience
        self.pinned = pinned
    }

    init(_ m: MemoryItem) {
        self.init(id: m.id, kind: m.kind, tick: m.tick, salience: m.salience, pinned: m.pinned)
    }

    /// The memories a dream may draw on: the most salient, firsts and other kept ones first, and,
    /// after a day that felt one way, recent memories that felt the same way (a rough day brings
    /// its scares up past the old firsts).
    static func offered(from state: CreatureState, mood: DreamMood = .neutral, limit: Int = 12) -> [DreamMemory] {
        let scored = state.memories.map { m -> (DreamMemory, Double) in
            let d = DreamMemory(m)
            return (d, d.salience + (d.pinned ? 0.3 : 0) + mood.relevance(of: d))
        }
        let ranked = scored.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.id < $1.0.id }
        return ranked.prefix(limit).map(\.0)
    }
}

// MARK: How the day felt

/// Something that happened lately that colours tonight's dream, read from the log.
struct DreamMoment: Equatable, Sendable {
    enum Kind: String, CaseIterable, Sendable {
        case shaken, dropped, startled, poked, stroked, held, praised, rocked
    }

    var kind: Kind
    /// How strong it was, 0...1.
    var strength: Double
    /// Seconds before now.
    var age: Int64

    /// How it felt, signed: rough things below 0, gentle ones above. Rough weighs more.
    var feeling: Double {
        let s = min(max(strength, 0), 1)
        switch kind {
        case .shaken: return -(0.6 + 0.6 * s)
        case .dropped: return -(0.5 + 0.5 * s)
        case .startled: return -0.6 * s
        case .poked: return -0.1 * s
        case .stroked: return 0.3 * (0.5 + s)
        case .held: return 0.4
        case .praised: return 0.45
        case .rocked: return 0.25 * (0.5 + s)
        }
    }

    /// The moments of the last `window` seconds before `now`, oldest first. A loud sound out of
    /// quiet counts as a startle, read the way the core reads it.
    static func read(_ log: [LoggedEvent], now: Int64, window: Int64 = 86_400) -> [DreamMoment] {
        var start = log.endIndex
        while start > log.startIndex && log[start - 1].tick >= now - window { start -= 1 }
        var out: [DreamMoment] = []
        var lastSound = 0.0
        for e in log[start...] where e.tick <= now {
            let age = now - e.tick
            switch e.event {
            case .touch(let t):
                let kind: Kind = switch t.kind {
                case .shake: .shaken
                case .poke: .poked
                case .stroke: .stroked
                case .hold: .held
                }
                out.append(DreamMoment(kind: kind, strength: t.strength, age: age))
            case .praise:
                out.append(DreamMoment(kind: .praised, strength: 1, age: age))
            case .sensed(let x) where x.channel == .handling && (x.kind == "dropped" || x.kind == "rocked"):
                out.append(DreamMoment(kind: x.kind == "dropped" ? .dropped : .rocked, strength: x.level, age: age))
            case .sensed(let x) where x.channel == .sound:
                let sudden = PortableMath.clamp((x.level - lastSound - 0.25) / 0.5) * PortableMath.smoothstep(0.5, 0.9, x.level)
                if sudden > 0.2 { out.append(DreamMoment(kind: .startled, strength: sudden, age: age)) }
                lastSound = x.level
            default:
                break
            }
        }
        return out
    }
}

/// What the day says tonight's dream should feel like: a target tone and how sure of it the day
/// is. Derived from the log, the creature's pressures (and how they ran while the app watched)
/// and its recent memories. App-side only: it steers a proposal before the dream is recorded,
/// and the recorded `Thought` is what replay uses.
struct DreamMood: Equatable, Sendable {
    /// Where the dream's tone should sit, -1...1.
    var target: Double
    /// How strongly the day says so, 0...1: how tightly the dream is held to the target, and how
    /// much matching memories are favoured.
    var certainty: Double
    /// Recency-weighted rough and gentle experience, for the model's context.
    var rough: Double
    var gentle: Double
    /// The tick the mood was read at.
    var now: Int64

    static let neutral = DreamMood(target: 0, certainty: 0, rough: 0, gentle: 0, now: 0)

    /// Half the weight after this many seconds.
    static let halfLife = 4.0 * 3600

    static func recency(_ age: Int64) -> Double { 1 / (1 + Double(max(age, 0)) / halfLife) }

    /// How the pressures feel, -1...1.
    static func feeling(_ p: Pressures, roughness: Double = 0) -> Double {
        let valence = (p.valence - 0.5) * 1.4
        let felt = valence + 0.5 * p.warmth - 0.9 * p.unease - 0.4 * min(max(roughness, 0), 1)
        return min(max(felt, -1), 1)
    }

    static func make(
        moments: [DreamMoment], pressures: Pressures, roughness: Double, trajectory: [Pressures] = [],
        memories: [DreamMemory], now: Int64, window: Int64 = 86_400
    ) -> DreamMood {
        var rough = 0.0, gentle = 0.0
        for m in moments {
            let w = recency(m.age) * m.feeling
            if w < 0 { rough -= w } else { gentle += w }
        }
        // Frightening memories of the day that still matter: a scare stays after the shaking is
        // over. (Warm memories are mostly old firsts; the warm side is what happened.)
        for m in memories where now - m.tick <= window && m.motif.affect < 0 {
            rough -= 0.4 * m.salience * recency(now - m.tick) * m.motif.affect
        }
        let total = rough + gentle
        let balance = (gentle - rough) / max(total, 0.75)
        let evidence = total / (total + 1)
        // How it has been inside: now, and how it ran while watched (later samples count more).
        var inside = feeling(pressures, roughness: roughness)
        if !trajectory.isEmpty {
            var sum = 0.0, weights = 0.0
            for (i, p) in trajectory.enumerated() {
                let w = Double(i + 1)
                sum += w * feeling(p)
                weights += w
            }
            inside = 0.5 * inside + 0.5 * sum / weights
        }
        let target = min(max(0.8 * evidence * balance + 0.2 * inside, -1), 1)
        let certainty = min(max(evidence, 0.5 * abs(inside)), 1)
        return DreamMood(target: target, certainty: certainty, rough: rough, gentle: gentle, now: now)
    }

    /// How much this memory belongs in tonight's dream beyond its salience: memories that felt
    /// like the day did, recent ones most.
    func relevance(of m: DreamMemory) -> Double {
        let agreement = max(0, m.motif.affect * target)
        guard agreement > 0 else { return 0 }
        return 2 * certainty * agreement * (0.4 + 0.6 * Self.recency(now - m.tick))
    }

    /// How far the tone may stray from the target: free on a quiet day, narrow after a clear one.
    var spread: Double { 1 - 0.8 * min(max(certainty, 0), 1) }

    /// A tone held within `spread` of the target.
    func hold(_ tone: Double) -> Double {
        let t = tone.isNaN ? target : tone
        return min(max(target + min(max(t - target, -spread), spread), -1), 1)
    }

    /// Whether the day is clear enough that the dream should return to something that felt the
    /// same way.
    var isClear: Bool { certainty >= 0.35 && abs(target) >= 0.25 }

    /// The tone band the model is given, in its -10...10 steps.
    var band: (low: Int, high: Int) {
        let low = Int((max(target - spread, -1) * 10).rounded())
        let high = Int((min(target + spread, 1) * 10).rounded())
        return (low, high)
    }

    /// The offered memories that fit tonight best, if the day is clear: for a rough day, its
    /// scares. Best first.
    func fitting(in offered: [DreamMemory], limit: Int = 4) -> [DreamMemory] {
        guard isClear else { return [] }
        let scored = offered.filter { $0.motif.affect * target > 0 }.map { ($0, relevance(of: $0) + 0.1 * $0.salience) }
        let ranked = scored.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0.id < $1.0.id }
        return ranked.prefix(limit).map(\.0)
    }

    /// The offered memory that best fits tonight, if the day is clear.
    func lead(in offered: [DreamMemory]) -> DreamMemory? { fitting(in: offered, limit: 1).first }

    /// Bends a proposal (the model's or the rules') toward what happened: tone held near the
    /// target, a fitting memory among its references when it has none, and no warm glow for a
    /// troubled dream. References only ever come from `offered`; `DreamCheck` still validates.
    func steer(_ p: DreamProposal, offered: [DreamMemory], using rng: inout some RandomNumberGenerator) -> DreamProposal {
        var out = p
        out.tone = hold(p.tone)
        if let lead = lead(in: offered) {
            let byID = Dictionary(offered.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let fits = p.memoryRefs.contains { byID[$0].map { $0.motif.affect * target > 0 } ?? false }
            if !fits {
                out.memoryRefs = [lead.id] + p.memoryRefs.filter { $0 != lead.id }.prefix(DreamCheck.maxRefs - 1)
            }
        }
        if out.tone < -0.3 && out.shape == .warmth {
            out.shape = [.falling, .chase].randomElement(using: &rng) ?? .falling
        } else if out.tone > 0.3 && out.shape == .falling {
            out.shape = [.drifting, .warmth].randomElement(using: &rng) ?? .drifting
        }
        return out
    }

    static let allLeans = ["tender", "restless", "strange", "longing", "playful", "uneasy", "peaceful", "curious"]

    /// Leans for tonight that fit the day.
    var leans: [String] {
        guard isClear else { return Self.allLeans }
        return target < 0 ? ["uneasy", "restless", "strange", "longing"] : ["tender", "peaceful", "playful", "curious"]
    }

    /// A word for the day, for the model.
    var word: String {
        if !isClear { return "mixed or quiet" }
        if target <= -0.5 { return "rough and frightening" }
        if target < 0 { return "uneasy" }
        return target >= 0.5 ? "warm and safe" : "gentle"
    }
}

/// Where a dream came from: the on-device model, or the rule-based dreamer.
enum DreamSource: String, Codable, Sendable {
    case model, rules
}

/// What a dreamer proposes. Nothing here is trusted until `DreamCheck.validate` has passed it.
struct DreamProposal: Equatable, Sendable {
    var memoryRefs: [Int64]
    var tone: Double
    var glyph: String?
    var shape: DreamShape
    var source: DreamSource
}

/// A dream ready to record: a valid `Thought`, and the shape for the view.
struct Dream: Equatable, Sendable {
    var thought: Thought
    var shape: DreamShape
    var source: DreamSource
}

enum DreamCheck {
    static let maxRefs = 3

    /// Checks a proposal against the memories offered and the memories that exist now. Memory IDs
    /// must be both (contract rule 8); duplicates are dropped and at most three kept. Tone is
    /// clamped to -1...1 (NaN becomes 0). A glyph outside the allowed set is dropped. Nil when no
    /// real memory is left: a dream about nothing is not recorded.
    static func validate(_ p: DreamProposal, offered: [DreamMemory], existing: Set<Int64>) -> Dream? {
        let offeredIDs = Set(offered.map(\.id))
        var refs: [Int64] = []
        for id in p.memoryRefs where offeredIDs.contains(id) && existing.contains(id) && !refs.contains(id) {
            refs.append(id)
            if refs.count == maxRefs { break }
        }
        guard !refs.isEmpty else { return nil }
        let tone = p.tone.isNaN ? 0 : min(max(p.tone, -1), 1)
        let glyph = p.glyph.flatMap { DreamGlyph.isAllowed($0) ? $0 : nil }
        return Dream(thought: Thought(memoryRefs: refs, tone: tone, glyph: glyph), shape: p.shape, source: p.source)
    }
}

// MARK: When it dreams

/// When to dream. At most one dream every 20 to 30 minutes of sleep while the app is open; and
/// once, on opening, after a sleep while you were away. Pure, so the tests can drive it.
struct DreamSchedule: Equatable, Sendable {
    static let minInterval = 1200.0
    static let maxInterval = 1800.0
    /// Sleep while away needed for a remembered dream.
    static let minAwaySleep: Int64 = 1200
    /// The longest step one observation may add, so a stalled clock never counts as sleep.
    static let maxStep = 60.0

    /// Seconds of sleep the next dream needs, in `minInterval...maxInterval`.
    private(set) var interval: Double
    /// Seconds of sleep seen since the last dream.
    private(set) var slept = 0.0

    init(interval: Double) {
        self.interval = Self.clampInterval(interval)
    }

    init(using rng: inout some RandomNumberGenerator) {
        self.init(interval: Double.random(in: Self.minInterval...Self.maxInterval, using: &rng))
    }

    static func clampInterval(_ x: Double) -> Double {
        x.isNaN ? minInterval : min(max(x, minInterval), maxInterval)
    }

    /// Counts `seconds` of being open; sleep only counts while asleep. True when a dream is due.
    mutating func observe(asleep: Bool, seconds: Double) -> Bool {
        if asleep && seconds > 0 { slept += min(seconds, Self.maxStep) }
        return slept >= interval
    }

    var isDue: Bool { slept >= interval }

    /// A dream was recorded (here or remembered): start counting again toward a new interval.
    mutating func dreamt(nextInterval: Double) {
        slept = 0
        interval = Self.clampInterval(nextInterval)
    }

    /// Whether to dream once on opening: it slept long enough while you were away, and has not
    /// dreamt since you came back.
    static func remembers(sleptAway: Int64, dreamtSinceReturn: Bool) -> Bool {
        sleptAway >= minAwaySleep && !dreamtSinceReturn
    }
}

// MARK: The rule-based dreamer

/// Dreams without the model: a few salient memories, weighted by how much they matter and how
/// well they fit the day, a tone leaning toward how they felt and how the day went, and a shape
/// that suits them.
enum RuleDreamer {
    static func dream(
        from offered: [DreamMemory], mood: DreamMood = .neutral, using rng: inout some RandomNumberGenerator
    ) -> DreamProposal? {
        guard !offered.isEmpty else { return nil }
        let count = min(offered.count, Int.random(in: 1...DreamCheck.maxRefs, using: &rng))
        var pool = offered
        var picked: [DreamMemory] = []
        for _ in 0..<count {
            let weights = pool.map { 0.15 + $0.salience + ($0.pinned ? 0.25 : 0) + 2 * mood.relevance(of: $0) }
            let total = weights.reduce(0, +)
            var r = Double.random(in: 0..<total, using: &rng)
            var i = 0
            while i < weights.count - 1 && r >= weights[i] {
                r -= weights[i]
                i += 1
            }
            picked.append(pool.remove(at: i))
        }
        let affect = picked.map(\.motif.affect).reduce(0, +) / Double(picked.count)
        let felt = (1 - 0.6 * mood.certainty) * affect + 0.6 * mood.certainty * mood.target
        let tone = mood.hold(min(max(felt + Double.random(in: -0.25...0.25, using: &rng), -1), 1))
        let proposal = DreamProposal(
            memoryRefs: picked.map(\.id), tone: tone, glyph: nil, shape: .drifting, source: .rules)
        var steered = mood.steer(proposal, offered: offered, using: &rng)
        let leadID = steered.memoryRefs.first
        let lead = (offered.first { $0.id == leadID } ?? picked[0]).motif
        steered.glyph = DreamGlyph.forMotif(lead)
        steered.shape = shape(for: lead, tone: steered.tone, using: &rng)
        return steered
    }

    static func shape(for motif: DreamMotif, tone: Double, using rng: inout some RandomNumberGenerator) -> DreamShape {
        let options: [DreamShape]
        switch motif {
        case .scare: options = [.falling, .chase]
        case .meeting: options = [.returning, .warmth]
        case .rocked, .caress: options = [.drifting, .warmth]
        case .drift: options = [.drifting, .rain]
        case .hatch: options = [.returning, .warmth, .rain]
        case .hand: options = [.warmth, .returning]
        case .cluster: options = [.rain, .chase, .drifting]
        }
        if tone < -0.3 { return [.falling, .chase, .rain].randomElement(using: &rng) ?? .falling }
        return options.randomElement(using: &rng) ?? .drifting
    }
}

// MARK: Sleep while you were away

enum AwaySleep {
    /// How often the catch-up looks at whether it is asleep, in seconds.
    static let sample: Int64 = 300

    /// Lets time pass on `life` up to `tick` in steps, counting the seconds it spent asleep while
    /// nobody was there. `Life.advance` gives the same result however often it is called, so this
    /// changes nothing about where the life ends up; it only watches on the way.
    static func measure(_ life: inout Life, until tick: Int64) -> Int64 {
        guard !life.state.userPresent else { return 0 }
        var slept: Int64 = 0
        var t = life.state.tick
        while t < tick {
            let next = min(t + sample, tick)
            life.advance(to: next)
            if life.state.activity == .sleep { slept += next - t }
            t = next
        }
        return slept
    }
}
