import Foundation
import Testing
@testable import PhrenCore

@Suite("RulesV2: growing up")
struct GrowthTests {
    @Test func aNewPhrenIsACellAndBecomesALarvaAfterItsFirstDay() throws {
        var life = Life.hatch(from: Scenario.dusk)
        #expect(life.state.growth?.phase == .cell)
        #expect(life.state.growth?.maturity == 0)
        try life.record(.sessionEnded, at: 60)
        life.advance(to: 17 * Scenario.hour)
        #expect(life.state.growth?.phase == .cell, "the time floor holds")
        life.advance(to: 2 * Scenario.day)
        #expect(life.state.growth?.phase == .larva)
        #expect(life.state.memories.contains { $0.kind == .grew(.larva) && $0.pinned })
    }

    @Test func aRaisedPhrenIsAJuvenile() throws {
        let life = Scenario.juvenile
        #expect(life.state.growth?.phase == .juvenile)
        #expect(life.state.memories.contains { $0.kind == .grew(.juvenile) })
        #expect(try life.verifyReplay())
    }

    /// Care speeds growth, but neither creature is rushed past a time floor.
    @Test func nourishmentSpeedsGrowthWithinTheTimeFloors() throws {
        let raised = Scenario.juvenile
        var waited = Life.hatch(from: Scenario.dusk)
        try waited.record(.sessionEnded, at: 60)

        var raisedEarly = raised
        raisedEarly = try Life(
            genome: raised.genome, moment: raised.moment, derivationVersion: raised.derivationVersion,
            ruleVersion: raised.ruleVersion, log: raised.log.filter { $0.tick <= 4 * Scenario.day })
        raisedEarly.advance(to: 5 * Scenario.day - 60)
        waited.advance(to: 5 * Scenario.day - 60)
        #expect(raisedEarly.state.growth!.phase == .larva, "the juvenile floor is five days")
        #expect(raisedEarly.state.growth!.maturity > waited.state.growth!.maturity)

        waited.advance(to: raised.state.tick)
        #expect(raised.state.growth!.maturity > waited.state.growth!.maturity)
    }

    @Test func maturityNeverDecreasesEvenAloneForAMonth() throws {
        var life = Scenario.juvenile
        try life.record(.sessionEnded, at: life.state.tick + 60)
        let trust = life.state.bond.trust
        var last = life.state.growth!.maturity
        let start = life.state.tick
        var t = start
        while t < start + 30 * Scenario.day {
            t += 6 * Scenario.hour
            life.advance(to: t)
            let m = life.state.growth!.maturity
            #expect(m >= last)
            last = m
        }
        #expect(life.state.hibernating)
        #expect(life.state.bond.trust == trust)
        try life.record(.sessionBegan, at: t)
        #expect(life.state.growth!.maturity >= last)
        #expect(life.state.bond.trust == trust)
    }

    @Test func whatItCanSenseWidensAsItGrows() throws {
        var cell = Life.hatch(from: Scenario.dusk)
        #expect(cell.perceives(.light) && cell.perceives(.handling) && cell.perceives(.weather))
        #expect(!cell.perceives(.sound) && !cell.perceives(.presence) && !cell.perceives(.activity))
        let before = cell
        #expect(throws: LifeError.senseNotYetPerceived(.sound, phase: .cell)) {
            try cell.record(.sensed(Sense(.sound, "music", level: 0.5)), at: 100)
        }
        #expect(cell.log == before.log && cell.state == before.state)

        var larva = cell
        try larva.record(.sessionEnded, at: 60)
        larva.advance(to: 2 * Scenario.day)
        #expect(larva.state.growth?.phase == .larva)
        // Pocket-first: from the larva on it perceives everything.
        for channel in Sense.Channel.allCases { #expect(larva.perceives(channel), "\(channel)") }

        let juvenile = Scenario.juvenile
        for channel in Sense.Channel.allCases { #expect(juvenile.perceives(channel)) }

        // Under RulesV1, nothing.
        let v1 = Life.hatch(from: Scenario.dusk, rules: RulesV1.self)
        for channel in Sense.Channel.allCases { #expect(!v1.perceives(channel)) }
    }

    /// A cell drifts, explores, sleeps and turns toward you, but makes nothing yet.
    @Test func aCellLeavesNoTraces() throws {
        var life = Life.hatch(from: Scenario.dusk)
        try life.record(.sessionEnded, at: 60)
        var seen = Set<Activity>()
        for t in stride(from: Int64(61), to: 17 * Scenario.hour, by: 20) {
            life.advance(to: t)
            seen.insert(life.state.activity)
        }
        #expect(seen.isDisjoint(with: [.play, .gather, .build]), "\(seen)")
        #expect(life.state.traces.isEmpty)
    }

    /// Music and touch give vivid combs and long soft tentacles; being carried gives a long body.
    @Test func twoPhrensFromOneMomentGrowApartInForm() throws {
        var serenaded = Scenario.juvenile
        var carried = Scenario.juvenile
        let t0 = serenaded.state.tick
        for d in 0..<Int64(20) {
            for i in 0..<Int64(6) {
                let t = t0 + d * Scenario.day + 2 * Scenario.hour + i * 600
                try serenaded.record(.sensed(Sense(.sound, i % 2 == 0 ? "music" : "quiet", level: 0.6)), at: t)
                try serenaded.record(.touch(Touch(.stroke, strength: 0.7)), at: t + 30)
                try carried.record(.sensed(Sense(.motion, i % 2 == 0 ? "walking" : "vehicle", level: 0.7)), at: t)
            }
        }
        serenaded.advance(to: t0 + 21 * Scenario.day)
        carried.advance(to: t0 + 21 * Scenario.day)
        let a = serenaded.state.growth!.form
        let b = carried.state.growth!.form
        #expect(a.combVividness > b.combVividness + 0.03, "\(a) \(b)")
        #expect(a.tentacleLength > b.tentacleLength + 0.03, "\(a) \(b)")
        #expect(a.softness > b.softness, "\(a) \(b)")
        #expect(b.elongation > a.elongation + 0.03, "\(a) \(b)")
        for f in [a, b] {
            let unit = [f.elongation, f.pigment, f.combVividness, f.tentacleLength, f.softness, f.size, f.patina]
            #expect(unit.allSatisfy { $0 >= 0 && $0 <= 1 })
            #expect((0...6).contains(f.organs))
        }
        #expect(serenaded.state.growth!.isWellFormed && carried.state.growth!.isWellFormed)
    }

    @Test func aWeekAwayCatchesUpQuicklyForAGrownPhren() throws {
        var life = Scenario.juvenile
        try life.record(.sessionEnded, at: life.state.tick + 60)
        let end = life.state.tick + 7 * Scenario.day
        let elapsed = ContinuousClock().measure { life.advance(to: end) }
        // Generous for debug builds on CI; measured about 0.4 s on an M-series Mac in debug.
        #expect(elapsed < .seconds(10), "catch-up took \(elapsed)")
    }
}

@Suite("RulesV2: migration grows from age")
struct MigrationGrowthTests {
    @Test func aYoungCreatureMigratesAsACell() throws {
        var life = Life.hatch(from: Scenario.dusk, rules: RulesV1.self)
        try life.migrate(toRules: 2, at: 10 * Scenario.hour)
        let g = try #require(life.state.growth)
        #expect(g.phase == .cell)
        #expect(g.maturity > 0)
        #expect(life.state.world?.isWellFormed == true)
    }

    /// The owner's creature: older than a day, so it never drops back to being a cell.
    @Test(arguments: [2, 4, 9])
    func anOlderCreatureMigratesAsAtLeastALarva(days: Int) throws {
        var life = try Scenario.raise(rules: RulesV1.self, days: days)
        try life.migrate(toRules: 2, at: life.state.tick)
        let g = try #require(life.state.growth)
        #expect(g.phase >= .larva, "\(g)")
        #expect(g.phase <= .juvenile, "\(g)")
        #expect(g.isWellFormed)
        #expect(life.state.world?.isWellFormed == true)
        #expect(try life.verifyReplay())
        // And it keeps growing from there, never back.
        let m = g.maturity
        life.advance(to: life.state.tick + 3 * Scenario.day)
        #expect(life.state.growth!.maturity >= m)
    }

    /// Migrating never takes away what it could do under RulesV1 (play, gather, build), however
    /// little care it had: past the juvenile time floor it starts as at least a juvenile.
    @Test func aNeglectedOldCreatureKeepsEveryAbilityWhenItMigrates() throws {
        var life = Life.hatch(from: Scenario.dusk, rules: RulesV1.self)
        try life.record(.sessionEnded, at: 60)
        life.advance(to: 400 * Scenario.day)
        try life.migrate(toRules: 2, at: life.state.tick)
        let g = try #require(life.state.growth)
        #expect(g.phase >= .juvenile, "\(g)")
        for a in [Activity.play, .gather, .build] { #expect(RulesV2.can(a, at: g.phase)) }
        // And it does them: a few days back with the person, it builds, plays and gathers.
        try life.record(.sessionBegan, at: life.state.tick)
        var seen = Set<Activity>()
        var t = life.state.tick
        for _ in 0..<(4 * 24 * 60) {
            t += 60
            life.advance(to: t)
            seen.insert(life.state.activity)
        }
        #expect(seen.isSuperset(of: [.play, .gather, .build]), "\(seen)")
    }

    @Test func aCreatureOlderThanEighteenHoursMigratesAsALarva() throws {
        var life = Life.hatch(from: Scenario.dusk, rules: RulesV1.self)
        try life.record(.sessionEnded, at: 60)
        life.advance(to: 20 * Scenario.hour)
        try life.migrate(toRules: 2, at: life.state.tick)
        #expect(life.state.growth?.phase == .larva)
    }

    @Test func perceivesAtATickLooksAheadWithoutChangingAnything() throws {
        var cell = Life.hatch(from: Scenario.dusk)
        try cell.record(.sessionEnded, at: 60)
        let before = cell
        // Two days on it will be a larva and hear; right now it is a cell and doesn't.
        #expect(!cell.perceives(.sound))
        #expect(cell.perceives(.sound, at: 2 * Scenario.day))
        #expect(cell.state == before.state && cell.log == before.log)
        try cell.record(.sensed(Sense(.sound, "music", level: 0.5)), at: 2 * Scenario.day)
    }

    @Test func moreLifeSoFarSeedsFurtherGrowth() throws {
        var lived = try Scenario.raise(rules: RulesV1.self, days: 3)
        var idle = Life.hatch(from: Scenario.dusk, rules: RulesV1.self)
        try idle.record(.sessionEnded, at: 60)
        idle.advance(to: lived.state.tick)
        try lived.migrate(toRules: 2, at: lived.state.tick)
        try idle.migrate(toRules: 2, at: idle.state.tick)
        #expect(lived.state.growth!.maturity > idle.state.growth!.maturity)
    }
}

@Suite("RulesV2: its world")
struct WorldTests {
    /// The raised juvenile with its world, about to do `activity` at patch `target`.
    static func juvenileState(doing activity: Activity, target: Int?) -> (CreatureState, Genome) {
        var s = Scenario.juvenile.state
        s.activity = activity
        s.activityEndTick = Int64.max / 4
        s.world!.target = target
        return (s, Scenario.juvenile.genome)
    }

    @Test func grazingDepletesAPatchAndItRecovers() throws {
        var (s, genome) = Self.juvenileState(doing: .gather, target: 0)
        s.world!.patches[0].biomass = 0.4
        s.world!.patches[0].substrate = 0.6
        s.world!.water.nutrients = 0.5
        let energy = s.growth!.energy
        for _ in 0..<20 { RulesV2.stepWorld(&s, genome: genome, seconds: 60) }
        let grazed = s.world!.patches[0].biomass
        #expect(grazed < 0.4 - 0.05)
        #expect(s.world!.patches[0].pressure > 0)
        #expect(s.growth!.energy > energy - 0.01, "grazing feeds it")

        s.activity = .drift
        for _ in 0..<48 { RulesV2.stepWorld(&s, genome: genome, seconds: 3600) }
        #expect(s.world!.patches[0].biomass > grazed + 0.03)
        #expect(s.world!.patches[0].pressure < 0.01)
    }

    @Test func overgrazingPushesItToRoam() throws {
        var (s, genome) = Self.juvenileState(doing: .gather, target: 2)
        for i in s.world!.patches.indices { s.world!.patches[i].biomass = 0.3 }
        s.world!.patches[2].biomass = 0.4
        var minutes = 0
        while s.activityEndTick > s.tick && minutes < 600 {
            RulesV2.stepWorld(&s, genome: genome, seconds: 60)
            minutes += 1
        }
        // Grazed out, it stops grazing there...
        #expect(s.activityEndTick == s.tick, "it leaves a grazed-out patch")
        #expect(s.world!.patches[2].biomass <= RulesV2.grazeFloor + 0.02)
        #expect(s.world!.patches[2].biomass >= RulesV2.grazeFloor, "young growth is left to recover")
        // ...and the next time it goes to graze, it goes elsewhere.
        for _ in 0..<5 {
            RulesV2.pickPatch(for: .gather, in: &s)
            #expect(s.world!.target != 2)
        }
    }

    @Test func aLongAbsenceBringsWinterAndReturnBringsSpring() throws {
        var life = Scenario.juvenile
        try life.record(.sessionEnded, at: life.state.tick + 60)
        let left = life.state.tick
        life.advance(to: left + 7 * Scenario.day)
        let winter = life.state.world!
        #expect(winter.winter > 0.8)
        #expect(winter.patches.allSatisfy { $0.biomass < 0.08 && $0.biomass >= RulesV2.sporeLevel })
        #expect(winter.water.clarity > 0.85)

        try life.record(.sessionBegan, at: left + 7 * Scenario.day)
        life.advance(to: left + 11 * Scenario.day)
        let spring = life.state.world!
        #expect(spring.winter < 0.05)
        let before = winter.patches.map(\.biomass).reduce(0, +)
        let after = spring.patches.map(\.biomass).reduce(0, +)
        #expect(after > 2 * before, "flora regrow: \(before) -> \(after)")
    }

    @Test func theRealWorldReachesIn() throws {
        var life = Scenario.juvenile
        let t0 = life.state.tick
        var w = life.state.world!
        try life.record(.sensed(Sense(.weather, "rain", level: 0.8)), at: t0 + 10)
        #expect(life.state.world!.water.nutrients > w.water.nutrients)
        w = life.state.world!
        try life.record(.sensed(Sense(.sound, "dog", level: 0.9)), at: t0 + 20)
        #expect(life.state.world!.water.ripple > w.water.ripple + 0.2)
        w = life.state.world!
        try life.record(.touch(Touch(.stroke, strength: 0.8)), at: t0 + 21)
        #expect(life.state.world!.water.oxygen > w.water.oxygen)
        // A new place brings drift life it has never had.
        let kinds = Set(life.state.world!.patches.map(\.kind))
        try life.record(.sensed(Sense(.place, "new", level: 1)), at: t0 + 30)
        let newKinds = Set(life.state.world!.patches.map(\.kind)).subtracting(kinds)
        #expect(newKinds.count == 1)
    }

    @Test func itHeadsForAPatchWhileGrazingOrBuildingOnly() throws {
        var life = Scenario.juvenile
        try life.record(.sessionEnded, at: life.state.tick + 60)
        var headed = 0
        var t = life.state.tick
        for _ in 0..<2000 {
            t += 30
            life.advance(to: t)
            let w = life.state.world!
            if let target = w.target {
                #expect([.gather, .build].contains(life.state.activity))
                #expect(w.patches.indices.contains(target))
                #expect(w.targetPatch != nil)
                headed += 1
            }
        }
        #expect(headed > 0)
    }

    @Test func theSeasonFollowsTheNorthernCalendar() {
        var s = Scenario.juvenile.state
        // 2026-12-04 at birth: early winter.
        s.tick = 0
        #expect(RulesV2.season(s) < 0.15)
        // About seven months later: high summer.
        s.tick = 225 * Scenario.day
        #expect(RulesV2.season(s) > 0.9)
        // Short days in winter, long in summer.
        s.tick = 225 * Scenario.day + (12 * Scenario.hour - Int64(s.localSecondOfDay))
        s.tick += 6 * Scenario.hour  // 18:00 local in summer: still light
        #expect(RulesV2.daylight(s, season: RulesV2.season(s)) > 0.5)
    }
}

@Suite("RulesV2: pocket-first")
struct PocketFirstTests {
    /// Walks, places and the person's day feed a larva, so it grows sooner than one that waits.
    @Test func aLarvaIsNourishedByLifeOutside() throws {
        var waited = Life.hatch(from: Scenario.dusk)
        try waited.record(.sessionEnded, at: 60)
        waited.advance(to: 2 * Scenario.day)
        #expect(waited.state.growth?.phase == .larva)
        var walked = waited
        let t0 = waited.state.tick
        for d in 0..<Int64(3) {
            let t = t0 + d * Scenario.day + 3 * Scenario.hour
            try walked.record(.sensed(Sense(.motion, "walking", level: 0.6)), at: t)
            try walked.record(.sensed(Sense(.place, "familiar", level: 0.3)), at: t + 600)
            try walked.record(.sensed(Sense(.activity, "walked", level: 0.7)), at: t + 1200)
            try walked.record(.sensed(Sense(.motion, "still", level: 0.1)), at: t + 1800)
        }
        waited.advance(to: t0 + 3 * Scenario.day)
        walked.advance(to: t0 + 3 * Scenario.day)
        #expect(walked.state.growth!.maturity > waited.state.growth!.maturity)
        #expect(walked.state.growth!.exposure.carried > waited.state.growth!.exposure.carried)
    }
}
