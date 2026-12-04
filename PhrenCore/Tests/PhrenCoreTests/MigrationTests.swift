import Testing
@testable import PhrenCore

@Suite("Migration")
struct MigrationTests {
    @Test(arguments: [0, 1, 99])
    func migrationsThatDontMoveForwardToAKnownVersionAreRefusedAndNotLogged(target: Int) throws {
        var life = Life.hatch(from: Scenario.dusk, rules: RulesV1.self)
        let before = life.log
        #expect(throws: (any Error).self) { try life.migrate(toRules: target, at: 100) }
        #expect(life.log == before)
        #expect(life.effectiveRuleVersion == 1)
        #expect(life.state.mind == nil)
    }

    @Test func aLogWithABackwardMigrationIsRefused() {
        let log = [
            LoggedEvent(tick: 0, event: .sessionBegan),
            LoggedEvent(tick: 10, event: .migrated(toRules: 1)),
        ]
        #expect(throws: LifeError.invalidMigration(from: 1, to: 1)) {
            try Life(
                genome: GenomeDerivation.derive(from: Scenario.dusk), moment: Scenario.dusk,
                derivationVersion: 1, ruleVersion: 1, log: log)
        }
    }
}
