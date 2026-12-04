import Testing
@testable import PhrenCore

@Suite("Aliveness")
struct AlivenessTests {
    @Test func repetitionCountsRepeatedSequences() {
        #expect(Aliveness.repetition(of: [.drift, .explore]) == 0)
        #expect(Aliveness.repetition(of: [.drift, .explore, .play, .watch]) == 0)
        // drift-explore-drift, explore-drift-explore, drift-explore-drift (repeat), ...
        let loop: [Activity] = [.drift, .explore, .drift, .explore, .drift, .explore]
        #expect(Aliveness.repetition(of: loop) == 0.5)
    }

    @Test(arguments: [1, 2]) func observingNeverChangesTheLife(version: Int) throws {
        let rules = try Rules.forVersion(version)
        let life = try Scenario.live(end: 3 * Scenario.day, rules: rules)
        let before = life.fingerprint
        _ = Aliveness.observe(life, for: Scenario.hour)
        #expect(life.fingerprint == before)
    }

    @Test(arguments: [1, 2]) func divergenceIsZeroForTheSameStateAndGrowsApart(version: Int) throws {
        let rules = try Rules.forVersion(version)
        let a = try Scenario.live(Scenario.dusk, rules: rules)
        let b = try Scenario.live(Scenario.quietRoom, rules: rules)
        #expect(Aliveness.divergence(a.state, a.state) == 0)
        #expect(Aliveness.divergence(a.state, b.state) > 0.01)
    }

    @Test(arguments: [1, 2]) func aDayAloneIsVariedSmoothAndLeavesSomeTraces(version: Int) throws {
        // Under RulesV2 a newborn cell can't make traces yet (it starts as a larva), so the
        // V2 creature is raised to a juvenile first; `aCellLeavesNoTraces` covers the newborn.
        var life = version == 1 ? Life.hatch(from: Scenario.dusk, rules: RulesV1.self) : Scenario.juvenile
        try life.record(.sessionEnded, at: life.state.tick + 60)
        let report = Aliveness.observe(life, for: Scenario.day)
        #expect(report.distinctActivities >= 5, "\(report)")
        // Lower is better, to a point: a creature that never repeats has no habits.
        #expect(report.repetition < 0.8, "\(report)")
        // Coherence: inner states change smoothly, and activities rarely twitch.
        #expect(report.largestStep < 0.05, "\(report)")
        #expect(Double(report.flickers) <= 0.1 * Double(report.episodes), "\(report)")
        // Life while away: not zero, not a flood.
        let traces = report.tracesPerDayAlone ?? 0
        #expect(traces >= 2 && traces <= 20, "\(report)")
    }

    @Test(arguments: [1, 2]) func similarOriginsDriftApartUnderTheSameEvents(version: Int) throws {
        let rules = try Rules.forVersion(version)
        var nudged = Scenario.dusk
        nudged.palette[0].hue += 0.01
        let atBirth = Aliveness.divergence(
            Life.hatch(from: Scenario.dusk, rules: rules).state, Life.hatch(from: nudged, rules: rules).state)
        let a = try Scenario.live(Scenario.dusk, rules: rules)
        let b = try Scenario.live(nudged, rules: rules)
        #expect(Aliveness.divergence(a.state, b.state) > atBirth, "near-twins did not drift apart")
    }
}
