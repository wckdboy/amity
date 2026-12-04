/// Inner pressures: a small weather system. Names are for us, not labels it shows.
/// All in [0, 1]; valence 0.5 is neutral.
public struct Pressures: Codable, Equatable, Sendable {
    public var arousal: Double
    public var valence: Double
    public var curiosity: Double
    public var fatigue: Double
    public var unease: Double
    public var warmth: Double

    public init(
        arousal: Double, valence: Double, curiosity: Double, fatigue: Double, unease: Double,
        warmth: Double
    ) {
        self.arousal = arousal
        self.valence = valence
        self.curiosity = curiosity
        self.fatigue = fatigue
        self.unease = unease
        self.warmth = warmth
    }

    public mutating func clampAll() {
        arousal = PortableMath.clamp(arousal)
        valence = PortableMath.clamp(valence)
        curiosity = PortableMath.clamp(curiosity)
        fatigue = PortableMath.clamp(fatigue)
        unease = PortableMath.clamp(unease)
        warmth = PortableMath.clamp(warmth)
    }
}

/// Soft pulls that build over time and ease when acted on. All in [0, 1].
public struct Wants: Codable, Equatable, Sendable {
    public var rest: Double
    public var closeness: Double
    public var novelty: Double
    public var play: Double
    public var solitude: Double
    public var making: Double

    public init(
        rest: Double = 0, closeness: Double = 0, novelty: Double = 0, play: Double = 0,
        solitude: Double = 0, making: Double = 0
    ) {
        self.rest = rest
        self.closeness = closeness
        self.novelty = novelty
        self.play = play
        self.solitude = solitude
        self.making = making
    }

    public mutating func clampAll() {
        rest = PortableMath.clamp(rest)
        closeness = PortableMath.clamp(closeness)
        novelty = PortableMath.clamp(novelty)
        play = PortableMath.clamp(play)
        solitude = PortableMath.clamp(solitude)
        making = PortableMath.clamp(making)
    }
}

/// What it is doing. Behavior is how it moves while doing these, which the app's body layer decides.
public enum Activity: String, Codable, CaseIterable, Sendable {
    case sleep
    case drift
    case explore
    case approach
    case watch
    case hide
    case play
    case gather
    case build

    /// Needs the person to be there.
    public var needsCompany: Bool {
        self == .approach || self == .watch
    }
}

/// The relationship, kept apart from the creature. Changed only by treatment, never by absence.
public struct Bond: Codable, Equatable, Sendable {
    /// How safe it feels with you, in [0, 1].
    public var trust: Double
    /// How well it knows you, in [0, 1].
    public var familiarity: Double
    /// Recent roughness; decays over minutes.
    public var roughness: Double
    /// Seconds spent together, ever.
    public var secondsTogether: Int64
    /// When you were last there, or nil if it has never been left alone.
    public var lastSeenTick: Int64?

    public init(
        trust: Double = 0.25, familiarity: Double = 0, roughness: Double = 0,
        secondsTogether: Int64 = 0, lastSeenTick: Int64? = nil
    ) {
        self.trust = trust
        self.familiarity = familiarity
        self.roughness = roughness
        self.secondsTogether = secondsTogether
        self.lastSeenTick = lastSeenTick
    }
}

/// A first, noticed once and kept for good.
public enum First: String, Codable, CaseIterable, Sendable {
    case hatching
    case touch
    case stroke
    case held
    case scare
    case reunion
    case recognition
    case nightSleep
    case made
    case hibernation
}

public struct MemoryItem: Codable, Equatable, Sendable, Identifiable {
    public enum Kind: Codable, Equatable, Sendable {
        case first(First)
        case touch(Touch.Kind)
        case reunion(awaySeconds: Int64)
        case made(traceID: Int64)
        case scare
        /// The first time it sensed this kind of thing (rule versions from 2 on).
        case firstSensed(channel: Sense.Channel, kind: String)
        /// It grew into a new phase (rule versions from 2 on).
        case grew(Phase)
    }

    public var id: Int64
    public var tick: Int64
    public var kind: Kind
    /// How much it matters, in [0, 1]. Fades unless pinned.
    public var salience: Double
    public var pinned: Bool
}

/// Evidence of its life: things it gathered or made, which you find when you return.
public struct Trace: Codable, Equatable, Sendable, Identifiable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case pebble
        case stack
        case nest
        case scribble
    }

    public var id: Int64
    public var tick: Int64
    public var kind: Kind
    /// Position in the scene, each in [0, 1].
    public var x: Double
    public var y: Double
    /// Visual variation for the app.
    public var variant: UInt64
    /// Made while you were away.
    public var madeAlone: Bool
}

/// Everything that changes over a Phren's life. Snapshots of this make loading fast; the event
/// log remains the truth.
public struct CreatureState: Codable, Equatable, Sendable {
    /// Seconds since birth.
    public var tick: Int64
    /// Birth time, seconds since 1970 UTC; with `utcOffsetSeconds` gives local time of day.
    public var birthUnixTime: Int64
    public var utcOffsetSeconds: Int32

    public var pressures: Pressures
    public var wants: Wants

    public var activity: Activity
    public var activityStartTick: Int64
    public var activityEndTick: Int64
    /// Valence when the current activity began; the difference at the end teaches habits.
    public var activityStartValence: Double
    /// Learned leanings, one per `Activity.allCases`, in [-1, 1].
    public var habits: [Double]
    /// The last finished activity, for praise.
    public var lastActivity: Activity?

    public var bond: Bond
    public var userPresent: Bool
    public var hibernating: Bool

    public var memories: [MemoryItem]
    public var traces: [Trace]
    public var firsts: [First]
    public var nextID: Int64

    public var rng: Rng

    /// What rule versions from 2 on add. Nil under RulesV1; a nil optional is skipped when
    /// encoding, so V1 fingerprints and files are unchanged. Keep it the last property.
    public var mind: Mind?
    /// Growing up (rule versions from 2 on). Nil under RulesV1, like `mind`.
    public var growth: Growth?
    /// Its world (rule versions from 2 on). Nil under RulesV1, like `mind`.
    public var world: World?

    public func has(_ first: First) -> Bool { firsts.contains(first) }

    /// Local second of the day, 0..<86400.
    public var localSecondOfDay: Int64 {
        let s = (birthUnixTime + tick + Int64(utcOffsetSeconds)) % 86_400
        return s < 0 ? s + 86_400 : s
    }

    /// Local night: 22:00 to 07:00.
    public var isNight: Bool {
        let s = localSecondOfDay
        return s >= 22 * 3600 || s < 7 * 3600
    }

    public func habit(_ a: Activity) -> Double {
        habits[Activity.allCases.firstIndex(of: a)!]
    }

    public mutating func adjustHabit(_ a: Activity, by delta: Double) {
        let i = Activity.allCases.firstIndex(of: a)!
        habits[i] = PortableMath.clamp(habits[i] + delta, -1, 1)
    }

    public func memory(id: Int64) -> MemoryItem? {
        memories.first { $0.id == id }
    }
}
