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

    /// The memories a dream may draw on: the most salient, firsts and other kept ones first.
    static func offered(from state: CreatureState, limit: Int = 12) -> [DreamMemory] {
        let ranked = state.memories.sorted {
            let a = $0.salience + ($0.pinned ? 0.3 : 0), b = $1.salience + ($1.pinned ? 0.3 : 0)
            return a != b ? a > b : $0.id < $1.id
        }
        return ranked.prefix(limit).map(DreamMemory.init)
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

/// Dreams without the model: a few salient memories, weighted by how much they matter, a tone
/// leaning toward how they felt, and a shape that suits them.
enum RuleDreamer {
    static func dream(from offered: [DreamMemory], using rng: inout some RandomNumberGenerator) -> DreamProposal? {
        guard !offered.isEmpty else { return nil }
        let count = min(offered.count, Int.random(in: 1...DreamCheck.maxRefs, using: &rng))
        var pool = offered
        var picked: [DreamMemory] = []
        for _ in 0..<count {
            let weights = pool.map { 0.15 + $0.salience + ($0.pinned ? 0.25 : 0) }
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
        let tone = min(max(affect + Double.random(in: -0.25...0.25, using: &rng), -1), 1)
        let lead = picked[0].motif
        return DreamProposal(
            memoryRefs: picked.map(\.id), tone: tone, glyph: DreamGlyph.forMotif(lead),
            shape: shape(for: lead, tone: tone, using: &rng), source: .rules)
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
