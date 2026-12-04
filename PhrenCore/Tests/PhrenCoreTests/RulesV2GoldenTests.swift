import Testing
@testable import PhrenCore

/// Pins RulesV2. If this fails, a change altered how existing Phrens live.
///
/// Do NOT update these values to make the test pass. Revert the change and put new behavior in
/// a new rule version (AGENTS.md, determinism contract rule 1). The values must be identical on
/// every platform CI runs on; a mismatch on one platform means non-portable arithmetic crept in.
@Suite("RulesV2 golden")
struct RulesV2GoldenTests {
    static let sensingLifeFingerprint = "b508905ed69a0495"
    static let migratedLifeFingerprint = "987c48018eb1a8e2"

    @Test func scriptedSensingLifeIsFrozen() throws {
        let life = try Scenario.liveSensing()
        #expect(life.ruleVersion == 2)
        #expect(life.effectiveRuleVersion == 2)
        #expect(Fingerprint.hex(life.fingerprint) == Self.sensingLifeFingerprint)
    }

    /// The path the owner's own creature takes: born under V1, migrated to V2.
    @Test func scriptedMigratedLifeIsFrozen() throws {
        let life = try Scenario.liveMigrated()
        #expect(life.ruleVersion == 1)
        #expect(life.effectiveRuleVersion == 2)
        #expect(Fingerprint.hex(life.fingerprint) == Self.migratedLifeFingerprint)
    }
}
