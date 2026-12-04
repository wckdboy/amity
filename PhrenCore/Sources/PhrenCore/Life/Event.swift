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

/// Something the phone sensed, reduced on the device to a derived signal before it is recorded.
/// Raw sensor data (audio, images, coordinates) never becomes an event.
///
/// The app sends one when a channel changes meaningfully, not continuously. `level` is quantized
/// to hundredths so logs stay small and decode exactly.
public struct Sense: Codable, Equatable, Sendable {
    public enum Channel: String, Codable, CaseIterable, Sendable {
        /// How the phone itself moves: `still`, `held`, `walking`, `running`, `cycling`, `vehicle`.
        /// Level: intensity.
        case motion
        /// Being handled: `lifted`, `tilted`, `turned`, `rocked`, `dropped`. Level: how much.
        case handling
        /// The sound around it, from on-device sound classification: a class label such as
        /// `quiet`, `speech`, `laughter`, `music`, `rain`, `dog`, `traffic`, `crowd`. Level: loudness.
        case sound
        /// Ambient light: `dark`, `dim`, `room`, `bright`, `sun`. Level: brightness.
        case light
        /// Someone's face in front of the screen: `face` (looking), `away`. Level: attention.
        case presence
        /// Something right against the screen: `near`, `clear`. Level: 1 or 0.
        case proximity
        /// Weather where the phone is: `clear`, `cloudy`, `rain`, `snow`, `storm`, `fog`, `wind`.
        /// Level: temperature band, 0 freezing to 1 hot.
        case weather
        /// Where the phone is: `home`, `familiar`, `new`. Level: novelty.
        case place
        /// The phone's energy: `charging`, `full`, `low`, `draining`. Level: battery.
        case power
        /// What the person did while it was away, from motion history: `walked`, `ran`, `travelled`,
        /// `rested`. Level: amount relative to a full day.
        case activity
    }

    public var channel: Channel
    /// A short stable label from the channel's vocabulary.
    public var kind: String
    /// In [0, 1], quantized to hundredths.
    public var level: Double

    public init(_ channel: Channel, _ kind: String, level: Double = 1) {
        self.channel = channel
        self.kind = kind
        self.level = (PortableMath.clamp(level) * 100).rounded() / 100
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
    /// Something sensed in the world. Lives born under rules before version 2 ignore senses.
    case sensed(Sense)
    /// The person chose to move it to a newer rule version (spec, determinism contract rule 9).
    /// From this event on, its life follows those rules. Only forward; recorded with
    /// `Life.migrate(toRules:at:)`, which refuses a downgrade or an unknown version.
    case migrated(toRules: Int)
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
