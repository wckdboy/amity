public enum LifeError: Error, Equatable, Sendable {
    case unknownRuleVersion(Int)
    /// A thought referenced memories that don't exist. It was not recorded.
    case thoughtReferencesMissingMemories([Int64])
    case logOutOfOrder(index: Int)
    case unsupportedFormatVersion(Int)
}

/// A state at a known point in the log, so loading doesn't replay a whole life.
public struct Snapshot: Codable, Equatable, Sendable {
    /// Number of log events already applied to `state`.
    public var logCount: Int
    public var state: CreatureState
}

/// A Phren: its frozen origin, the rules it lives by, everything that happened to it, and the
/// state that follows from those. The log is the truth; `state` is derived from it.
public struct Life: Sendable {
    public let genome: Genome
    public let moment: Moment
    public let derivationVersion: Int
    public let ruleVersion: Int
    public private(set) var log: [LoggedEvent]
    public private(set) var state: CreatureState

    /// Validated when the life is created, so the lookup cannot fail afterwards.
    private var rules: any LifeRules.Type { try! Rules.forVersion(ruleVersion) }

    /// Hatches a new Phren from a moment. The person is there at birth.
    public static func hatch(from moment: Moment) -> Life {
        let genome = GenomeDerivation.derive(from: moment)
        let rules = RulesV1.self
        var life = Life(
            genome: genome, moment: moment, derivationVersion: GenomeDerivation.version,
            ruleVersion: rules.version, log: [],
            state: rules.initialState(genome: genome, moment: moment))
        // Cannot throw: a session event carries no memory references.
        try! life.record(.sessionBegan, at: 0)
        return life
    }

    private init(
        genome: Genome, moment: Moment, derivationVersion: Int, ruleVersion: Int,
        log: [LoggedEvent], state: CreatureState
    ) {
        self.genome = genome
        self.moment = moment
        self.derivationVersion = derivationVersion
        self.ruleVersion = ruleVersion
        self.log = log
        self.state = state
    }

    /// Rebuilds a life from its origin and log, starting from a snapshot when one is given.
    public init(
        genome: Genome, moment: Moment, derivationVersion: Int, ruleVersion: Int,
        log: [LoggedEvent], snapshot: Snapshot? = nil
    ) throws {
        let rules = try Rules.forVersion(ruleVersion)
        for i in log.indices.dropFirst() where log[i].tick < log[i - 1].tick {
            throw LifeError.logOutOfOrder(index: i)
        }
        // The log is the truth. A snapshot that doesn't fit it (edited, corrupt or stale) is
        // ignored and the life is rebuilt from birth instead.
        let usable = snapshot.flatMap { Self.isConsistent($0, with: log) ? $0 : nil }
        var state = usable?.state ?? rules.initialState(genome: genome, moment: moment)
        for e in log.dropFirst(usable?.logCount ?? 0) {
            Self.advanceExactly(&state, to: e.tick, genome: genome, rules: rules)
            rules.apply(e.event, to: &state, genome: genome)
        }
        self.init(
            genome: genome, moment: moment, derivationVersion: derivationVersion,
            ruleVersion: ruleVersion, log: log, state: state)
    }

    // MARK: Living

    /// Lets time pass up to `tick` (seconds since birth). Calling this in pieces gives exactly the
    /// same result as calling it once.
    ///
    /// While hibernating, time moves in whole hours aligned to the hour, so `state.tick` may stop
    /// up to an hour short of `tick`. That keeps the result independent of how often this is called.
    public mutating func advance(to tick: Int64) {
        Self.advance(&state, to: tick, genome: genome, rules: rules)
    }

    /// Records something that happened at `tick` (clamped so the log never goes backwards),
    /// letting time pass up to it first.
    @discardableResult
    public mutating func record(_ event: Event, at tick: Int64) throws -> LoggedEvent {
        let at = max(tick, state.tick, log.last?.tick ?? 0)
        Self.advanceExactly(&state, to: at, genome: genome, rules: rules)
        if case .imagined(let thought) = event {
            let missing = thought.memoryRefs.filter { state.memory(id: $0) == nil }
            if !missing.isEmpty { throw LifeError.thoughtReferencesMissingMemories(missing) }
        }
        rules.apply(event, to: &state, genome: genome)
        let logged = LoggedEvent(tick: at, event: event)
        log.append(logged)
        return logged
    }

    /// Like `advance`, but always lands exactly on `target`, finishing any partial hibernation hour
    /// in one-second steps. Used only where an event is applied, in recording and replay alike, so
    /// every event takes effect at the tick it was logged.
    private static func advanceExactly(
        _ s: inout CreatureState, to target: Int64, genome: Genome, rules: any LifeRules.Type
    ) {
        advance(&s, to: target, genome: genome, rules: rules)
        while s.tick < target {
            rules.step(&s, genome: genome, dt: 1)
        }
    }

    private static func isConsistent(_ snapshot: Snapshot, with log: [LoggedEvent]) -> Bool {
        let n = snapshot.logCount
        let s = snapshot.state
        guard n >= 0, n <= log.count, s.tick >= 0,
            s.habits.count == Activity.allCases.count
        else { return false }
        if n > 0 && s.tick < log[n - 1].tick { return false }
        if n < log.count && s.tick > log[n].tick { return false }
        return true
    }

    private static func advance(
        _ s: inout CreatureState, to target: Int64, genome: Genome, rules: any LifeRules.Type
    ) {
        while s.tick < target {
            if s.hibernating {
                if s.tick % Rules.hibernationStep == 0 {
                    guard target - s.tick >= Rules.hibernationStep else { return }
                    rules.step(&s, genome: genome, dt: Rules.hibernationStep)
                } else {
                    rules.step(&s, genome: genome, dt: 1)
                }
            } else {
                rules.step(&s, genome: genome, dt: 1)
            }
        }
    }

    // MARK: Checking

    public func snapshot() -> Snapshot {
        Snapshot(logCount: log.count, state: state)
    }

    /// A stable fingerprint of the current state.
    public var fingerprint: UInt64 { Fingerprint.of(state) }

    /// Replays the whole life from birth and checks it matches the current state exactly.
    public func verifyReplay() throws -> Bool {
        var replayed = try Life(
            genome: genome, moment: moment, derivationVersion: derivationVersion,
            ruleVersion: ruleVersion, log: log)
        replayed.advance(to: state.tick)
        return replayed.state == state && replayed.fingerprint == fingerprint
    }
}
