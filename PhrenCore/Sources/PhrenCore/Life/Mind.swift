/// What rule versions from 2 on add to a creature's inner life: what it has come to know about the
/// things it senses, when you tend to arrive, and what it has been doing lately.
///
/// `CreatureState.mind` is nil for creatures living under RulesV1, and a nil optional is left out
/// of both the fingerprint and the creature file, so V1 states hash and encode exactly as before.
/// Arrays only, no dictionaries or sets: encoding order must be stable (see `Fingerprint`).
public struct Mind: Codable, Equatable, Sendable {
    /// What it has come to know about one kind of thing it senses.
    public struct Percept: Codable, Equatable, Sendable {
        public var channel: Sense.Channel
        public var kind: String
        /// How used to it it is, in [0, 1]. Grows with exposure and slowly recovers, so a repeated
        /// stimulus gets a weaker response.
        public var familiarity: Double
        /// What it has learned this means, in [-1, 1], from how it was treated alongside it.
        public var liking: Double
        /// When it last sensed this.
        public var lastTick: Int64

        public init(channel: Sense.Channel, kind: String, familiarity: Double, liking: Double, lastTick: Int64) {
            self.channel = channel
            self.kind = kind
            self.familiarity = familiarity
            self.liking = liking
            self.lastTick = lastTick
        }
    }

    /// The latest signal on one channel. It stands until the channel reports something else.
    public struct Current: Codable, Equatable, Sendable {
        public var channel: Sense.Channel
        public var kind: String
        public var level: Double
        public var tick: Int64

        public init(channel: Sense.Channel, kind: String, level: Double, tick: Int64) {
            self.channel = channel
            self.kind = kind
            self.level = level
            self.tick = tick
        }
    }

    /// Known percepts, at most `RulesV2.perceptCapacity`.
    public var percepts: [Percept]
    /// The current signal per channel, at most one each.
    public var current: [Current]
    /// Sense keys (`channel:kind`) whose first time it has already remembered, at most
    /// `RulesV2.noticedCapacity`.
    public var noticed: [String]
    /// The last treatment (touch or praise) and how it felt, in [-1, 1], for association.
    public var lastTreatmentTick: Int64?
    public var lastTreatmentTone: Double
    /// When you tend to arrive: a decaying count of session starts per local hour, 24 bins.
    public var arrivals: [Double]
    /// The activities it began most recently, oldest first.
    public var recent: [Activity]
    /// Weariness of doing the same things in the same order, in [0, 1]. Feeds novelty-seeking.
    public var boredom: Double

    public init() {
        percepts = []
        current = []
        noticed = []
        lastTreatmentTick = nil
        lastTreatmentTone = 0
        arrivals = Array(repeating: 0, count: 24)
        recent = []
        boredom = 0
    }

    /// Whether every table has the shape the rules rely on. A snapshot whose mind isn't is ignored
    /// and the life rebuilt from its log.
    public var isWellFormed: Bool {
        arrivals.count == 24 && arrivals.allSatisfy { $0.isFinite && $0 >= 0 }
            && percepts.count <= RulesV2.perceptCapacity
            && percepts.allSatisfy { $0.familiarity.isFinite && $0.liking.isFinite }
            && current.count <= Sense.Channel.allCases.count
            && noticed.count <= RulesV2.noticedCapacity
            && recent.count <= RulesV2.recentCapacity
            && boredom.isFinite && lastTreatmentTone.isFinite
    }

    public func current(_ channel: Sense.Channel) -> Current? {
        current.first { $0.channel == channel }
    }

    public func percept(_ channel: Sense.Channel, _ kind: String) -> Percept? {
        percepts.first { $0.channel == channel && $0.kind == kind }
    }
}
