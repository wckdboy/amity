import Testing
@testable import PhrenCore

/// Pins RulesV1. If this fails, a change altered how existing Phrens live.
///
/// Do NOT update these values to make the test pass. Revert the change and put new behavior in
/// a new rule version (AGENTS.md, determinism contract rule 1). The values must be identical on
/// every platform CI runs on; a mismatch on one platform means non-portable arithmetic crept in.
@Suite("RulesV1 golden")
struct RulesV1GoldenTests {
    static let genomeFingerprint = "9ba578c350804ce2"
    // Re-pinned once, before any creature hatched and before RulesV1 merged: events during
    // hibernation now take effect at their logged tick (PR #1 review). Frozen from here on.
    static let lifeFingerprint = "0fb300754371ac97"

    /// Genomes are stored, so derivation may change for future Phrens, but only together with a
    /// `GenomeDerivation.version` bump and a new golden value for the new version.
    @Test func genomeDerivationV1IsFrozen() {
        #expect(GenomeDerivation.version == 1)
        let genome = GenomeDerivation.derive(from: Scenario.dusk)
        #expect(Fingerprint.hex(Fingerprint.of(genome)) == Self.genomeFingerprint)
    }

    @Test func scriptedLifeIsFrozen() throws {
        let life = try Scenario.live()
        #expect(life.ruleVersion == 1)
        #expect(Fingerprint.hex(life.fingerprint) == Self.lifeFingerprint)
    }
}
