import Foundation
import Testing
@testable import PhrenCore

@Suite("Principles")
struct PrincipleTests {
    @Test(arguments: [Int64(3600), Int64(2 * 86_400), Int64(30 * 86_400)])
    func absenceNeverLowersTrust(away: Int64) throws {
        var life = Life.hatch(from: Scenario.dusk)
        for i in 0..<10 { try life.record(.touch(Touch(.stroke, strength: 0.8)), at: Int64(60 + i * 30)) }
        try life.record(.sessionEnded, at: 1000)
        let trustBefore = life.state.bond.trust
        try life.record(.sessionBegan, at: 1000 + away)
        #expect(life.state.bond.trust == trustBefore)
    }

    @Test func roughHandlingLowersTrustAndPatienceRepairsIt() throws {
        var life = Life.hatch(from: Scenario.dusk)
        for i in 0..<10 { try life.record(.touch(Touch(.stroke, strength: 0.8)), at: Int64(60 + i * 30)) }
        let before = life.state.bond.trust
        try life.record(.touch(Touch(.shake, strength: 1)), at: 600)
        let after = life.state.bond.trust
        #expect(after < before)
        #expect(life.state.activity == .hide)
        #expect(life.state.has(.scare))

        // Gentle strokes after roughness has faded win trust back.
        for i in 0..<40 { try life.record(.touch(Touch(.stroke, strength: 0.8)), at: Int64(1500 + i * 30)) }
        #expect(life.state.bond.trust > after)
    }

    @Test func thoughtsMayOnlyReferenceRealMemories() throws {
        var life = Life.hatch(from: Scenario.dusk)
        let logCount = life.log.count
        #expect(throws: LifeError.thoughtReferencesMissingMemories([9999])) {
            try life.record(.imagined(Thought(memoryRefs: [9999], tone: 0.5)), at: 10)
        }
        #expect(life.log.count == logCount)

        let real = life.state.memories[0].id
        try life.record(.imagined(Thought(memoryRefs: [real], tone: 0.5)), at: 20)
        #expect(life.log.count == logCount + 1)
    }

    @Test func hatchingIsAPinnedFirst() {
        let life = Life.hatch(from: Scenario.dusk)
        #expect(life.state.firsts.first == .hatching)
        #expect(life.state.memories.first?.pinned == true)
    }
}

@Suite("A life of its own")
struct AwayTests {
    @Test func leavesTracesWhileAway() throws {
        var life = Life.hatch(from: Scenario.dusk)
        try life.record(.sessionEnded, at: 60)
        life.advance(to: 2 * Scenario.day)
        #expect(life.state.traces.contains { $0.madeAlone })
        #expect(!life.state.hibernating)
    }

    @Test func hibernatesAfterLongAbsenceAndWakesGladly() throws {
        var life = Life.hatch(from: Scenario.dusk)
        try life.record(.sessionEnded, at: 60)
        life.advance(to: 10 * Scenario.day)
        #expect(life.state.hibernating)
        #expect(life.state.activity == .sleep)

        let valenceBefore = life.state.pressures.valence
        try life.record(.sessionBegan, at: 10 * Scenario.day)
        #expect(!life.state.hibernating)
        #expect(life.state.pressures.valence >= valenceBefore)
        #expect(life.state.memories.contains {
            if case .reunion = $0.kind { return true } else { return false }
        })
        // A slow waking: still asleep for a moment, then up within a few minutes.
        #expect(life.state.activity == .sleep)
        life.advance(to: life.state.tick + 300)
        #expect(life.state.activity != .sleep || life.state.isNight)
    }

    @Test func doesManyDifferentThingsInADay() throws {
        var life = Life.hatch(from: Scenario.dusk)
        var seen = Set<Activity>()
        for t in stride(from: Int64(1), through: Scenario.day, by: 30) {
            life.advance(to: t)
            seen.insert(life.state.activity)
        }
        #expect(seen.count >= 5, "only did \(seen)")
    }

    @Test func differentMomentsGrowIntoDifferentLives() throws {
        let a = try Scenario.live(Scenario.dusk)
        let b = try Scenario.live(Scenario.quietRoom)
        #expect(a.state.habits != b.state.habits)
        #expect(a.state.traces.map(\.kind) != b.state.traces.map(\.kind))
    }

    @Test func aWeekAwayCatchesUpQuickly() throws {
        var life = Life.hatch(from: Scenario.dusk)
        try life.record(.sessionEnded, at: 60)
        let clock = ContinuousClock()
        let elapsed = clock.measure { life.advance(to: 7 * Scenario.day) }
        // Generous for debug builds on CI; release builds are far faster.
        #expect(elapsed < .seconds(10), "catch-up took \(elapsed)")
    }
}
