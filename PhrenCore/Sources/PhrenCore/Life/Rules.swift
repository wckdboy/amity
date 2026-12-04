/// One version of the laws a Phren lives by. A creature records the version it was born under
/// and keeps it, so improving the rules never silently changes who an existing Phren is.
///
/// Shipped versions are frozen: their golden tests pin a replayed life's fingerprint.
/// New behavior goes into a new version.
public protocol LifeRules {
    static var version: Int { get }

    static func initialState(genome: Genome, moment: Moment) -> CreatureState

    /// Advances the life by `dt` seconds. `dt` is 1, or 3600 while hibernating on an hour boundary.
    static func step(_ s: inout CreatureState, genome: Genome, dt: Int64)

    /// Applies an outside event at the current tick.
    static func apply(_ event: Event, to s: inout CreatureState, genome: Genome)

    /// Why these rules would refuse `event` in state `s`, already advanced to the event's tick, or
    /// nil to accept it. A refused event is never logged, and if one is found in a log it is
    /// skipped on replay exactly as if it had never been recorded.
    static func refusal(of event: Event, in s: CreatureState) -> LifeError?
}

extension LifeRules {
    /// Default for rule sets that don't say: refuse senses, accept everything else. RulesV1 and
    /// RulesV2 implement their own, so changing this changes neither.
    public static func refusal(of event: Event, in s: CreatureState) -> LifeError? {
        if case .sensed = event { return .sensesNotSupported(ruleVersion: version) }
        return nil
    }
}

public enum Rules {
    /// The version new Phrens are born under.
    public static let current = RulesV2.version

    public static func forVersion(_ version: Int) throws -> any LifeRules.Type {
        switch version {
        case RulesV1.version: return RulesV1.self
        case RulesV2.version: return RulesV2.self
        default: throw LifeError.unknownRuleVersion(version)
        }
    }

    /// Seconds of absence before it settles into hibernation.
    public static let hibernateAfter: Int64 = 3 * 86_400
    /// Step size while hibernating.
    public static let hibernationStep: Int64 = 3_600
}
