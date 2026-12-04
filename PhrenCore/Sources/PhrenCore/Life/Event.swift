/// A touch from the person, already classified by the app.
public struct Touch: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        /// Gentle movement across its body.
        case stroke
        /// A quick tap.
        case poke
        /// A long, still press.
        case hold
        /// A violent fling or shake: rough handling.
        case shake
    }

    public var kind: Kind
    /// In [0, 1].
    public var strength: Double

    public init(_ kind: Kind, strength: Double = 0.5) {
        self.kind = kind
        self.strength = PortableMath.clamp(strength)
    }
}

/// A private thought from the imagination layer (on-device model or rule-based), as structured
/// data. It is recorded as an event and never regenerated, so model updates can't change history.
public struct Thought: Codable, Equatable, Sendable {
    /// Memories it is about. Each must exist when the thought is recorded.
    public var memoryRefs: [Int64]
    /// How it feels about them, in [-1, 1].
    public var tone: Double
    /// A small symbol the app may show; never human-language speech.
    public var glyph: String?

    public init(memoryRefs: [Int64], tone: Double, glyph: String? = nil) {
        self.memoryRefs = memoryRefs
        self.tone = PortableMath.clamp(tone, -1, 1)
        self.glyph = glyph
    }
}

/// Everything that enters a Phren's life from outside. The log of these, plus the genome and
/// rule version, is the creature.
public enum Event: Codable, Equatable, Sendable {
    /// The person opened the app.
    case sessionBegan
    /// The person left.
    case sessionEnded
    case touch(Touch)
    /// The person approved of what it just did.
    case praise
    /// The local UTC offset changed (travel, daylight saving).
    case clock(utcOffsetSeconds: Int32)
    case imagined(Thought)
}

public struct LoggedEvent: Codable, Equatable, Sendable {
    /// Seconds since birth.
    public var tick: Int64
    public var event: Event

    public init(tick: Int64, event: Event) {
        self.tick = tick
        self.event = event
    }
}
