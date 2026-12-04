import Testing
@testable import PhrenCore

/// Pins RulesV2. If this fails, a change altered how existing Phrens live.
///
/// Do NOT update these values to make the test pass. Revert the change and put new behavior in
/// a new rule version (AGENTS.md, determinism contract rule 1). The values must be identical on
/// every platform CI runs on; a mismatch on one platform means non-portable arithmetic crept in.
///
/// RulesV2 is not frozen until the first creature hatches under it (or migrates to it) on a
/// device; until then these may change, explicitly, with old and new values in the commit.
/// History: b508905ed69a0495 / 987c48018eb1a8e2 (senses), then the values below (growing up and
/// its world; the sensing scenario now starts from a raised juvenile), then migrated life
/// 1b004e0998a7f68c -> 8c64cd816d738e4e (pocket-first: a larva perceives motion, place, activity).
@Suite("RulesV2 golden")
struct RulesV2GoldenTests {
    static let sensingLifeFingerprint = "571ce7e57c8d1c94"
    static let migratedLifeFingerprint = "8c64cd816d738e4e"

    @Test func scriptedSensingLifeIsFrozen() throws {
        let life = try Scenario.liveSensing()
        #expect(life.ruleVersion == 2)
        #expect(life.effectiveRuleVersion == 2)
        #expect(life.state.growth?.phase == .juvenile)
        #expect(life.state.world?.isWellFormed == true)
        #expect(Fingerprint.hex(life.fingerprint) == Self.sensingLifeFingerprint)
    }

    /// The path the owner's own creature takes: born under V1, migrated to V2.
    @Test func scriptedMigratedLifeIsFrozen() throws {
        let life = try Scenario.liveMigrated()
        #expect(life.ruleVersion == 1)
        #expect(life.effectiveRuleVersion == 2)
        #expect(life.state.growth.map { $0.phase >= .larva } == true)
        #expect(Fingerprint.hex(life.fingerprint) == Self.migratedLifeFingerprint)
    }
}
