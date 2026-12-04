public enum LifeError: Error, Equatable, Sendable {
    case unknownRuleVersion(Int)
    /// A thought referenced memories that don't exist. It was not recorded.
    case thoughtReferencesMissingMemories([Int64])
    case logOutOfOrder(index: Int)
    case unsupportedFormatVersion(Int)
    /// A migration that doesn't move forward to a known rule version. It was not recorded.
    case invalidMigration(from: Int, to: Int)
    /// A sense recorded for a creature whose rules predate senses (version 1). It was not recorded.
    case sensesNotSupported(ruleVersion: Int)
    /// A sense with an invalid kind or level (see `Sense.isValid`). It was not recorded.
    case invalidSense(Sense)
    /// A sense it can't perceive yet at this phase of its growth. It was not recorded.
    case senseNotYetPerceived(Sense.Channel, phase: Phase)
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
    /// The rule version it was born under. Stored in the creature file; never changes.
    public let ruleVersion: Int
    /// The rule version it lives under now: `ruleVersion`, or the target of the last
    /// `.migrated` event in its log.
    public private(set) var effectiveRuleVersion: Int
    public private(set) var log: [LoggedEvent]
    public private(set) var state: CreatureState

    /// Validated whenever the version is set, so the lookup cannot fail afterwards.
    private var rules: any LifeRules.Type { try! Rules.forVersion(effectiveRuleVersion) }

    /// Hatches a new Phren from a moment, under the current rules. The person is there at birth.
    public static func hatch(from moment: Moment) -> Life {
        // Cannot throw: `Rules.current` is always registered.
        hatch(from: moment, rules: try! Rules.forVersion(Rules.current))
    }

    /// Hatches a new Phren under a specific rule version (tests and tools).
    public static func hatch(from moment: Moment, rules: any LifeRules.Type) -> Life {
        let genome = GenomeDerivation.derive(from: moment)
        var life = Life(
            genome: genome, moment: moment, derivationVersion: GenomeDerivation.version,
            ruleVersion: rules.version, effectiveRuleVersion: rules.version, log: [],
            state: rules.initialState(genome: genome, moment: moment))
        // Cannot throw: a session event carries no memory references.
        try! life.record(.sessionBegan, at: 0)
        return life
    }

    private init(
        genome: Genome, moment: Moment, derivationVersion: Int, ruleVersion: Int,
        effectiveRuleVersion: Int, log: [LoggedEvent], state: CreatureState
    ) {
        self.genome = genome
        self.moment = moment
        self.derivationVersion = derivationVersion
        self.ruleVersion = ruleVersion
        self.effectiveRuleVersion = effectiveRuleVersion
        self.log = log
        self.state = state
    }

    /// Rebuilds a life from its origin and log, starting from a snapshot when one is given.
    public init(
        genome: Genome, moment: Moment, derivationVersion: Int, ruleVersion: Int,
        log: [LoggedEvent], snapshot: Snapshot? = nil
    ) throws {
        let born = try Rules.forVersion(ruleVersion)
        for i in log.indices.dropFirst() where log[i].tick < log[i - 1].tick {
            throw LifeError.logOutOfOrder(index: i)
        }
        // The rule version in effect before each event, checking every migration on the way.
        // (A log with an impossible migration is refused outright: it is not a life.)
        var versions: [Int] = []
        versions.reserveCapacity(log.count + 1)
        var version = ruleVersion
        for e in log {
            versions.append(version)
            if case .migrated(let target) = e.event {
                try Self.checkMigration(from: version, to: target)
                version = target
            }
        }
        versions.append(version)

        // The log is the truth. A snapshot that doesn't fit it (edited, corrupt or stale) is
        // ignored and the life is rebuilt from birth instead.
        let usable = snapshot.flatMap { Self.isConsistent($0, with: log, versions: versions) ? $0 : nil }
        var state = usable?.state ?? born.initialState(genome: genome, moment: moment)
        let start = usable?.logCount ?? 0
        var current = versions[start]
        for e in log.dropFirst(start) {
            // Exactly what `record` does. An event it would have refused (only possible in a
            // hand-edited log) changes nothing, as if it had never been recorded.
            if case .success(let (next, version)) = Self.attempt(
                e.event, at: e.tick, state: state, version: current, genome: genome)
            {
                state = next
                current = version
            }
        }
        self.init(
            genome: genome, moment: moment, derivationVersion: derivationVersion,
            ruleVersion: ruleVersion, effectiveRuleVersion: version, log: log, state: state)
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
    ///
    /// A refused event changes nothing at all: not the log, not the state, and not how time was
    /// stepped (an event lands exactly on its tick, which splits a hibernation hour). So:
    /// - `.migrated` that doesn't move forward to a known version throws `invalidMigration` or
    ///   `unknownRuleVersion`. Otherwise time up to `tick` passes under the old rules and the new
    ///   ones take over at the event.
    /// - `.sensed` throws `sensesNotSupported` while the creature lives under RulesV1, and
    ///   `invalidSense` for a malformed sense.
    /// - `.imagined` referencing memories that don't exist at `tick` throws
    ///   `thoughtReferencesMissingMemories`.
    @discardableResult
    public mutating func record(_ event: Event, at tick: Int64) throws -> LoggedEvent {
        let at = max(tick, state.tick, log.last?.tick ?? 0)
        let (next, version) = try Self.attempt(
            event, at: at, state: state, version: effectiveRuleVersion, genome: genome
        ).get()
        effectiveRuleVersion = version
        state = next
        let logged = LoggedEvent(tick: at, event: event)
        log.append(logged)
        return logged
    }

    /// Moves this Phren to a newer rule version at `tick`, as a logged event (spec, determinism
    /// contract rule 9). Opt-in and forward only.
    @discardableResult
    public mutating func migrate(toRules version: Int, at tick: Int64) throws -> LoggedEvent {
        try record(.migrated(toRules: version), at: tick)
    }

    /// Whether a sense on `channel`, recorded at `tick`, would be taken in (rule version and phase
    /// of growth at that tick). Exactly what `record(.sensed(...), at: tick)` will decide: it lets
    /// time pass on a copy first, as `record` does, so the answer is never stale. Changes nothing.
    public func perceives(_ channel: Sense.Channel, at tick: Int64) -> Bool {
        let at = max(tick, state.tick, log.last?.tick ?? 0)
        var probe = state
        Self.advanceExactly(&probe, to: at, genome: genome, rules: rules)
        return rules.refusal(of: .sensed(Sense(channel, "probe")), in: probe) == nil
    }

    /// Whether a sense on `channel` would be taken in at the current state's tick. Cheap, but can
    /// be stale: if time has passed since `state.tick` it may say false for a channel the creature
    /// has just grown into. Before recording, prefer `perceives(_:at:)` with the event's tick.
    public func perceives(_ channel: Sense.Channel) -> Bool {
        rules.refusal(of: .sensed(Sense(channel, "probe")), in: state) == nil
    }

    /// Lands `event` at `tick` on a copy of `state`, or says why it is refused. Shared by `record`
    /// and replay so they can't disagree. Nothing is changed on refusal: time only passes on the
    /// copy (an event lands exactly on its tick, which can split a hibernation hour).
    private static func attempt(
        _ event: Event, at tick: Int64, state: CreatureState, version: Int, genome: Genome
    ) -> Result<(CreatureState, Int), LifeError> {
        do {
            var rules = try Rules.forVersion(version)
            var newVersion = version
            if case .migrated(let target) = event {
                try checkMigration(from: version, to: target)
                newVersion = target
            }
            // Static checks first: they don't need time to pass.
            if case .sensed(let sense) = event {
                if let refused = rules.refusal(of: event, in: state), case .sensesNotSupported = refused {
                    throw refused
                }
                guard sense.isValid else { throw LifeError.invalidSense(sense) }
            }
            var next = state
            advanceExactly(&next, to: tick, genome: genome, rules: rules)
            if let refused = rules.refusal(of: event, in: next) { throw refused }
            if case .imagined(let thought) = event {
                let missing = thought.memoryRefs.filter { next.memory(id: $0) == nil }
                if !missing.isEmpty { throw LifeError.thoughtReferencesMissingMemories(missing) }
            }
            if newVersion != version { rules = try Rules.forVersion(newVersion) }
            rules.apply(event, to: &next, genome: genome)
            return .success((next, newVersion))
        } catch let error as LifeError {
            return .failure(error)
        } catch {
            preconditionFailure("only LifeError is thrown here: \(error)")
        }
    }

    private static func checkMigration(from current: Int, to target: Int) throws {
        guard target > current else { throw LifeError.invalidMigration(from: current, to: target) }
        _ = try Rules.forVersion(target)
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

    /// `versions[i]` is the rule version in effect before `log[i]`; it has one more entry than `log`.
    private static func isConsistent(_ snapshot: Snapshot, with log: [LoggedEvent], versions: [Int]) -> Bool {
        let n = snapshot.logCount
        let s = snapshot.state
        guard n >= 0, n <= log.count, s.tick >= 0,
            s.habits.count == Activity.allCases.count,
            // Rule versions from 2 on keep a mind; version 1 never has one.
            (s.mind != nil) == (versions[n] >= 2),
            (s.growth != nil) == (versions[n] >= 2),
            (s.world != nil) == (versions[n] >= 2),
            s.mind?.isWellFormed ?? true,
            s.growth?.isWellFormed ?? true,
            s.world?.isWellFormed ?? true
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
