import Foundation
import Testing
@testable import PhrenCore

@Suite("Determinism contract")
struct DeterminismTests {
    @Test func rngIsReproducibleAndInRange() {
        var a = Rng(seed: 42)
        var b = Rng(seed: 42)
        for _ in 0..<1000 {
            let x = a.unit()
            #expect(x == b.unit())
            #expect(x >= 0 && x < 1)
        }
    }

    @Test func sameMomentGivesSameGenome() {
        #expect(GenomeDerivation.derive(from: Scenario.dusk) == GenomeDerivation.derive(from: Scenario.dusk))
        #expect(GenomeDerivation.derive(from: Scenario.dusk) != GenomeDerivation.derive(from: Scenario.quietRoom))
    }

    @Test func paletteComesFromTheMoment() {
        let genome = GenomeDerivation.derive(from: Scenario.dusk)
        #expect(genome.body.hues[0] == 0.07)
        #expect(genome.body.hues[1] == 0.62)
    }

    @Test(arguments: [1, 2]) func replayReproducesLiveLifeExactly(version: Int) throws {
        let rules = try Rules.forVersion(version)
        let life = try Scenario.live(rules: rules)
        #expect(try life.verifyReplay())
    }

    @Test(arguments: [1, 2]) func advancingInPiecesEqualsAdvancingAtOnce(version: Int) throws {
        let rules = try Rules.forVersion(version)
        // Covers awake time, a long absence into hibernation, and hour-aligned hibernation steps.
        var once = Life.hatch(from: Scenario.dusk, rules: rules)
        try once.record(.sessionEnded, at: 100)
        once.advance(to: 5 * Scenario.day + 1234)

        var pieces = Life.hatch(from: Scenario.dusk, rules: rules)
        try pieces.record(.sessionEnded, at: 100)
        var t: Int64 = 100
        var stride: Int64 = 1
        while t < 5 * Scenario.day + 1234 {
            t = min(t + stride, 5 * Scenario.day + 1234)
            pieces.advance(to: t)
            stride = stride * 3 % 7919 + 1
        }
        #expect(once.state.hibernating)
        #expect(once.state == pieces.state)
    }

    @Test(arguments: [1, 2]) func snapshotRebuildEqualsFullReplay(version: Int) throws {
        let rules = try Rules.forVersion(version)
        var life = Life.hatch(from: Scenario.dusk, rules: rules)
        try life.record(.touch(Touch(.stroke)), at: 60)
        try life.record(.sessionEnded, at: 600)
        let snapshot = life.snapshot()
        try life.record(.sessionBegan, at: Scenario.day)
        try life.record(.touch(Touch(.poke)), at: Scenario.day + 10)

        let fromSnapshot = try Life(
            genome: life.genome, moment: life.moment, derivationVersion: life.derivationVersion,
            ruleVersion: life.ruleVersion, log: life.log, snapshot: snapshot)
        let fromBirth = try Life(
            genome: life.genome, moment: life.moment, derivationVersion: life.derivationVersion,
            ruleVersion: life.ruleVersion, log: life.log)
        #expect(fromSnapshot.state == life.state)
        #expect(fromBirth.state == life.state)
    }

    @Test(arguments: [1, 2]) func eventsDuringHibernationTakeEffectAtTheirTick(version: Int) throws {
        let rules = try Rules.forVersion(version)
        var life = Life.hatch(from: Scenario.dusk, rules: rules)
        try life.record(.sessionEnded, at: 60)
        let together = life.state.bond.secondsTogether
        let returnTick = 5 * Scenario.day + 1799  // mid-hour, while hibernating
        life.advance(to: returnTick)
        #expect(life.state.hibernating)
        try life.record(.sessionBegan, at: returnTick)
        #expect(life.state.tick == returnTick)
        life.advance(to: returnTick + 10)
        #expect(life.state.bond.secondsTogether == together + 10)
        #expect(try life.verifyReplay())
    }

    @Test(arguments: [1, 2], [-1, 99])
    func inconsistentSnapshotsAreIgnoredAndRebuiltFromTheLog(version: Int, logCount: Int) throws {
        let rules = try Rules.forVersion(version)
        let life = try Scenario.live(end: 3 * Scenario.day, rules: rules)
        var bad = life.snapshot()
        bad.logCount = logCount
        let rebuilt = try Life(
            genome: life.genome, moment: life.moment, derivationVersion: life.derivationVersion,
            ruleVersion: life.ruleVersion, log: life.log, snapshot: bad)
        var expected = try Life(
            genome: life.genome, moment: life.moment, derivationVersion: life.derivationVersion,
            ruleVersion: life.ruleVersion, log: life.log)
        expected.advance(to: rebuilt.state.tick)
        #expect(rebuilt.state == expected.state)
    }

    @Test(arguments: [1, 2]) func snapshotWithMissingHabitsIsIgnored(version: Int) throws {
        let rules = try Rules.forVersion(version)
        let life = try Scenario.live(end: 3 * Scenario.day, rules: rules)
        var bad = life.snapshot()
        bad.state.habits = []
        let rebuilt = try Life(
            genome: life.genome, moment: life.moment, derivationVersion: life.derivationVersion,
            ruleVersion: life.ruleVersion, log: life.log, snapshot: bad)
        #expect(rebuilt.state.habits.count == Activity.allCases.count)
    }

    @Test(arguments: [1, 2]) func creatureFileRoundTripsExactly(version: Int) throws {
        let rules = try Rules.forVersion(version)
        let life = try Scenario.live(rules: rules)
        let data = try CreatureFile(life).encoded()
        let restored = try CreatureFile.decode(data).life()
        #expect(restored.state == life.state)
        #expect(restored.fingerprint == life.fingerprint)
        #expect(restored.log == life.log)
    }

    @Test func unknownRuleVersionIsRefused() {
        #expect(throws: LifeError.unknownRuleVersion(99)) {
            try Life(
                genome: GenomeDerivation.derive(from: Scenario.dusk), moment: Scenario.dusk,
                derivationVersion: 1, ruleVersion: 99, log: [])
        }
    }

    @Test func outOfOrderLogIsRefused() {
        let log = [LoggedEvent(tick: 10, event: .sessionBegan), LoggedEvent(tick: 5, event: .sessionEnded)]
        #expect(throws: LifeError.logOutOfOrder(index: 1)) {
            try Life(
                genome: GenomeDerivation.derive(from: Scenario.dusk), moment: Scenario.dusk,
                derivationVersion: 1, ruleVersion: 1, log: log)
        }
    }

    @Test(arguments: [1, 2]) func eventsNeverGoBackInTime(version: Int) throws {
        let rules = try Rules.forVersion(version)
        var life = Life.hatch(from: Scenario.dusk, rules: rules)
        life.advance(to: 500)
        let logged = try life.record(.touch(Touch(.stroke)), at: 200)
        #expect(logged.tick == 500)
    }
}
