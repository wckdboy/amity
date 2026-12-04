import Foundation
import Testing
@testable import PhrenCore

@Suite("RulesV2: migration")
struct RulesV2MigrationTests {
    @Test func newPhrensHatchUnderRulesV2WithAMind() {
        let life = Life.hatch(from: Scenario.dusk)
        #expect(Rules.current == 2)
        #expect(life.ruleVersion == 2)
        #expect(life.effectiveRuleVersion == 2)
        #expect(life.state.mind != nil)
    }

    @Test func migrationIsLoggedAndSwitchesRulesExactlyAtTheEvent() throws {
        var life = Life.hatch(from: Scenario.dusk, rules: RulesV1.self)
        try life.record(.sessionEnded, at: 600)
        var untouched = life
        untouched.advance(to: 5000)

        let logged = try life.migrate(toRules: 2, at: 5000)
        #expect(logged == LoggedEvent(tick: 5000, event: .migrated(toRules: 2)))
        #expect(life.log.last == logged)
        #expect(life.ruleVersion == 1)
        #expect(life.effectiveRuleVersion == 2)
        // Up to the event it lived under V1: nothing changed but what V2 adds.
        var withoutV2 = life.state
        withoutV2.mind = nil
        withoutV2.growth = nil
        withoutV2.world = nil
        #expect(withoutV2 == untouched.state)
        #expect(life.state.mind == Mind())
        #expect(life.state.growth?.phase == .cell)
        #expect(life.state.world?.patches.count == RulesV2.patchCount)
    }

    @Test func migratedLifeReplaysExactlyAndRoundTripsThroughItsFile() throws {
        let life = try Scenario.liveMigrated()
        #expect(try life.verifyReplay())
        let restored = try CreatureFile.decode(CreatureFile(life).encoded()).life()
        #expect(restored.effectiveRuleVersion == 2)
        #expect(restored.state == life.state)
        #expect(restored.log == life.log)
    }

    @Test func snapshotsOnEitherSideOfAMigrationRebuildTheSameLife() throws {
        var life = Life.hatch(from: Scenario.dusk, rules: RulesV1.self)
        try life.record(.touch(Touch(.stroke)), at: 60)
        let before = life.snapshot()
        try life.migrate(toRules: 2, at: 120)
        let after = life.snapshot()
        try life.record(.sensed(Sense(.light, "dim", level: 0.3)), at: 200)
        try life.record(.touch(Touch(.stroke)), at: 230)
        for snapshot in [before, after] {
            let rebuilt = try Life(
                genome: life.genome, moment: life.moment, derivationVersion: life.derivationVersion,
                ruleVersion: life.ruleVersion, log: life.log, snapshot: snapshot)
            #expect(rebuilt.state == life.state)
            #expect(rebuilt.effectiveRuleVersion == 2)
        }
    }

    @Test func aSnapshotWhoseMindDoesNotFitTheRulesIsIgnored() throws {
        var life = Life.hatch(from: Scenario.dusk, rules: RulesV1.self)
        try life.record(.touch(Touch(.stroke)), at: 60)
        var bad = life.snapshot()
        bad.state.mind = Mind()
        let rebuilt = try Life(
            genome: life.genome, moment: life.moment, derivationVersion: life.derivationVersion,
            ruleVersion: life.ruleVersion, log: life.log, snapshot: bad)
        #expect(rebuilt.state == life.state)
        #expect(rebuilt.state.mind == nil)
    }

    @Test func aSecondMigrationToTheSameVersionIsRefused() throws {
        var life = Life.hatch(from: Scenario.dusk, rules: RulesV1.self)
        try life.migrate(toRules: 2, at: 10)
        let count = life.log.count
        #expect(throws: LifeError.invalidMigration(from: 2, to: 2)) { try life.migrate(toRules: 2, at: 20) }
        #expect(throws: LifeError.invalidMigration(from: 2, to: 1)) { try life.record(.migrated(toRules: 1), at: 20) }
        #expect(life.log.count == count)
    }
}

@Suite("RulesV2: senses")
struct RulesV2SenseTests {
    /// RulesV1 predates senses: recording one is refused and leaves the life exactly as it was,
    /// whether awake, asleep or hibernating (see also `RecordValidationTests`).
    @Test func rulesV1RefusesSensesAndStaysUnchanged() throws {
        var plain = Life.hatch(from: Scenario.dusk, rules: RulesV1.self)
        var sensing = plain
        for (tick, event) in Scenario.sensedScript(firstMemoryID: 1) {
            if case .sensed = event {
                let log = sensing.log
                let state = sensing.state
                #expect(throws: LifeError.sensesNotSupported(ruleVersion: 1)) {
                    try sensing.record(event, at: tick)
                }
                #expect(sensing.log == log)
                #expect(sensing.state == state)
            } else {
                try plain.record(event, at: tick)
                try sensing.record(event, at: tick)
            }
        }
        plain.advance(to: 9 * Scenario.day)
        sensing.advance(to: 9 * Scenario.day)
        #expect(sensing.log == plain.log)
        #expect(sensing.state == plain.state)
        #expect(sensing.state.mind == nil)
    }

    @Test func malformedSensesAreRefusedBeforeAnythingHappens() throws {
        var life = Life.hatch(from: Scenario.dusk, rules: RulesV2.self)
        try life.record(.sessionEnded, at: 60)
        life.advance(to: 5 * Scenario.day + 1799)
        let before = life
        var nan = Sense(.sound, "music", level: 0.5)
        nan.level = .nan
        let bad = [
            nan, Sense(.sound, "Music"), Sense(.sound, ""), Sense(.sound, "caf\u{E9}"),
            Sense(.sound, "e\u{301}"), Sense(.sound, String(repeating: "a", count: 33)),
        ]
        for sense in bad {
            // (A NaN level never equals itself, so match the error's case rather than its value.)
            let error = #expect(throws: LifeError.self) { try life.record(.sensed(sense), at: life.state.tick) }
            guard case .invalidSense = error else {
                Issue.record("expected invalidSense, got \(String(describing: error))")
                continue
            }
            #expect(life.log == before.log)
            #expect(life.state == before.state)
        }
    }

    @Test func nonFiniteLevelsNeverReachState() throws {
        #expect(Sense(.sound, "music", level: .nan).level == 0)
        #expect(Sense(.sound, "music", level: .infinity).level == 1)
        #expect(Sense(.sound, "music", level: 0.123).level == 0.12)
        // Decoding clamps and quantizes too.
        let json = #"{"channel":"sound","kind":"music","level":7.5}"#
        let decoded = try JSONDecoder().decode(Sense.self, from: Data(json.utf8))
        #expect(decoded.level == 1)
        // Even if a malformed sense reached the rules directly, state stays finite and saveable.
        var life = Life.hatch(from: Scenario.dusk, rules: RulesV2.self)
        var nan = Sense(.sound, "music", level: 0.5)
        nan.level = .nan
        var state = life.state
        RulesV2.apply(.sensed(nan), to: &state, genome: life.genome)
        #expect(state.pressures.arousal.isFinite && state.wants.play.isFinite)
        life.advance(to: 100)
        _ = try CreatureFile(life).encoded()
    }

    @Test func theAppsExtraSoundKindsAreHeard() throws {
        for kind in ["crying", "wind", "water", "bird", "cat", "noise"] {
            var life = Scenario.juvenile
            let before = life.state.pressures
            try life.record(.sensed(Sense(.sound, kind, level: 0.3)), at: life.state.tick)
            #expect(life.state.pressures != before, "\(kind)")
        }
    }

    @Test func aSnapshotWithAMisshapenMindIsIgnored() throws {
        var life = Life.hatch(from: Scenario.dusk, rules: RulesV2.self)
        try life.record(.sessionEnded, at: 60)
        var bad = life.snapshot()
        bad.state.mind?.arrivals = [1, 2]
        try life.record(.sessionBegan, at: 4000)
        let rebuilt = try Life(
            genome: life.genome, moment: life.moment, derivationVersion: life.derivationVersion,
            ruleVersion: life.ruleVersion, log: life.log, snapshot: bad)
        #expect(rebuilt.state == life.state)
    }

    @Test func sensingLifeReplaysExactly() throws {
        #expect(try Scenario.liveSensing().verifyReplay())
    }

    @Test func aLoudSuddenSoundStartlesATimidOneMoreThanABoldOne() throws {
        // The same juvenile's moment, heard by two temperaments (the rule applied directly).
        func startle(boldness: Double) throws -> Double {
            var genome = Scenario.juvenile.genome
            genome.temperament.boldness = boldness
            var s = Scenario.juvenile.state
            RulesV2.apply(.sensed(Sense(.sound, "quiet", level: 0.05)), to: &s, genome: genome)
            let before = s.pressures.unease
            RulesV2.apply(.sensed(Sense(.sound, "dog", level: 0.95)), to: &s, genome: genome)
            return s.pressures.unease - before
        }
        let timid = try startle(boldness: 0.1)
        let bold = try startle(boldness: 0.9)
        #expect(timid > 0.1)
        #expect(timid > 2 * bold)
    }

    @Test func aFallIsAScareButNeverATreatment() throws {
        var life = Life.hatch(from: Scenario.dusk, rules: RulesV2.self)
        for i in 0..<5 { try life.record(.touch(Touch(.stroke, strength: 0.8)), at: Int64(60 + i * 20)) }
        life.advance(to: 300)
        let trust = life.state.bond.trust
        let familiarity = life.state.bond.familiarity
        let unease = life.state.pressures.unease
        try life.record(.sensed(Sense(.handling, "dropped", level: 1)), at: 300)
        #expect(life.state.pressures.unease > unease + 0.1)
        #expect(life.state.bond.trust == trust)
        #expect(life.state.bond.familiarity == familiarity)
        #expect(life.state.bond.roughness < 0.5)
        #expect(life.state.memories.contains { $0.kind == .scare })
    }

    @Test func newKindsAreRememberedAsFirstsOnce() throws {
        var life = Scenario.juvenile
        let t0 = life.state.tick
        let known = life.state.memories.count
        try life.record(.sensed(Sense(.weather, "snow", level: 0.2)), at: t0 + 100)
        try life.record(.sensed(Sense(.weather, "snow", level: 0.3)), at: t0 + 4000)
        try life.record(.sensed(Sense(.place, "new", level: 1)), at: t0 + 5000)
        let firsts = life.state.memories.dropFirst(known).filter {
            if case .firstSensed = $0.kind { return true } else { return false }
        }
        #expect(firsts.map(\.kind) == [
            .firstSensed(channel: .weather, kind: "snow"), .firstSensed(channel: .place, kind: "new"),
        ])
        #expect(firsts.allSatisfy { $0.pinned && $0.salience > 0.3 })
        // A new place moves it more than rain does, so it matters more.
        #expect(firsts.last!.salience > firsts.first!.salience)
    }

    @Test func beingInAPocketQuietsIt() throws {
        var open = Life.hatch(from: Scenario.dusk, rules: RulesV2.self)
        try open.record(.sessionEnded, at: 30)
        var pocket = open
        try pocket.record(.sensed(Sense(.proximity, "near")), at: 60)
        open.advance(to: 3 * Scenario.hour)
        pocket.advance(to: 3 * Scenario.hour)
        #expect(pocket.state.pressures.arousal < open.state.pressures.arousal)
    }

    @Test func thePerceptTableStaysBoundedAndEvictsDeterministically() throws {
        var a = Scenario.juvenile
        let t0 = a.state.tick
        for i in 0..<100 {
            try a.record(.sensed(Sense(.sound, "class\(i % 50)", level: 0.3)), at: t0 + Int64(100 + i * 10))
        }
        let mind = try #require(a.state.mind)
        #expect(mind.percepts.count == RulesV2.perceptCapacity)
        #expect(mind.noticed.count <= RulesV2.noticedCapacity)
        #expect(mind.current.filter { $0.channel == .sound }.count == 1)
        #expect(mind.current.count <= Sense.Channel.allCases.count)
        #expect(try a.verifyReplay())
    }
}

@Suite("RulesV2: learning")
struct RulesV2LearningTests {
    /// Exposure to the same loud sound, a few minutes apart.
    @Test func repeatedStimuliGetWeakerResponsesAndSensitivityRecovers() throws {
        var life = Scenario.juvenile
        var jumps: [Double] = []
        var tick: Int64 = life.state.tick + 100
        func expose() throws {
            try life.record(.sensed(Sense(.sound, "quiet", level: 0.05)), at: tick)
            let before = life.state.pressures.arousal
            try life.record(.sensed(Sense(.sound, "traffic", level: 0.9)), at: tick + 1)
            jumps.append(life.state.pressures.arousal - before)
            tick += 300
        }
        for _ in 0..<6 { try expose() }
        #expect(jumps[5] < 0.6 * jumps[0], "\(jumps)")
        let familiar = try #require(life.state.mind?.percept(.sound, "traffic")?.familiarity)
        #expect(familiar > 0.6)
        tick += 3 * Scenario.day
        life.advance(to: tick)
        let recovered = try #require(life.state.mind?.percept(.sound, "traffic")?.familiarity)
        #expect(recovered < 0.25 * familiar)
        try expose()
        #expect(jumps[6] > jumps[5])
    }

    /// It learns to love a sound heard while being stroked, and to dread one heard while shaken.
    /// (Birdsong: the raised juvenile already has feelings about music from being raised.)
    @Test func aSenseTakesOnTheFeelingOfHowItWasTreated() throws {
        let t0 = Scenario.juvenile.state.tick
        let bird = Sense(.sound, "bird", level: 0.5)
        var loved = Scenario.juvenile
        try loved.record(.sensed(bird), at: t0 + 60)
        for i in 0..<8 { try loved.record(.touch(Touch(.stroke, strength: 0.8)), at: t0 + Int64(90 + i * 20)) }
        let liking = try #require(loved.state.mind?.percept(.sound, "bird")?.liking)
        #expect(liking > 0.3)

        var dreaded = Scenario.juvenile
        try dreaded.record(.sensed(bird), at: t0 + 60)
        try dreaded.record(.touch(Touch(.shake, strength: 1)), at: t0 + 90)
        let dread = try #require(dreaded.state.mind?.percept(.sound, "bird")?.liking)
        #expect(dread < -0.1)

        // Later, heard alone, the loved sound lifts it and the dreaded one unsettles it.
        var naive = Scenario.juvenile
        try naive.record(.sensed(bird), at: t0 + 60)
        func response(_ life: Life) throws -> (valence: Double, unease: Double) {
            var life = life
            let later = t0 + 2 * Scenario.day
            life.advance(to: later)
            try life.record(.sensed(Sense(.sound, "quiet", level: 0.05)), at: later)
            let p = life.state.pressures
            try life.record(.sensed(bird), at: later + 10)
            return (life.state.pressures.valence - p.valence, life.state.pressures.unease - p.unease)
        }
        let l = try response(loved)
        let d = try response(dreaded)
        let n = try response(naive)
        #expect(l.valence > n.valence)
        #expect(d.unease > n.unease)
    }

    @Test func aTasteCanFlip() throws {
        var life = Scenario.juvenile
        let t0 = life.state.tick
        let bird = Sense(.sound, "bird", level: 0.5)
        try life.record(.sensed(bird), at: t0 + 60)
        for i in 0..<8 { try life.record(.touch(Touch(.stroke, strength: 0.8)), at: t0 + Int64(90 + i * 20)) }
        #expect((life.state.mind?.percept(.sound, "bird")?.liking ?? 0) > 0)
        for i in 0..<6 {
            let t = t0 + Int64(2000 + i * 400)
            try life.record(.sensed(bird), at: t)
            try life.record(.touch(Touch(.shake, strength: 1)), at: t + 5)
        }
        #expect((life.state.mind?.percept(.sound, "bird")?.liking ?? 0) < 0)
    }

    /// Learning likes comes with being a juvenile: a larva hears, but takes on no feelings yet.
    @Test func aLarvaDoesNotYetLearnLikes() throws {
        var life = Life.hatch(from: Scenario.dusk, rules: RulesV2.self)
        try life.record(.sessionEnded, at: 60)
        life.advance(to: 2 * Scenario.day)
        #expect(life.state.growth?.phase == .larva)
        try life.record(.sessionBegan, at: 2 * Scenario.day)
        try life.record(.sensed(Sense(.sound, "bird", level: 0.5)), at: 2 * Scenario.day + 10)
        for i in 0..<8 { try life.record(.touch(Touch(.stroke, strength: 0.8)), at: 2 * Scenario.day + Int64(30 + i * 20)) }
        #expect(life.state.mind?.percept(.sound, "bird")?.liking == 0)
    }
}

@Suite("RulesV2: anticipation")
struct RulesV2AnticipationTests {
    /// The raised juvenile, then a visit at 19:00 local each day.
    static func visitedDailyAt7pm(days: Int) throws -> (Life, Int64) {
        var life = Scenario.juvenile
        try life.record(.sessionEnded, at: life.state.tick + 60)
        let now = life.state.tick
        let firstVisit = now + (19 * Scenario.hour - life.state.localSecondOfDay + Scenario.day) % Scenario.day
        for d in 0..<days {
            let t = firstVisit + Int64(d) * Scenario.day
            try life.record(.sessionBegan, at: t)
            try life.record(.sessionEnded, at: t + 1200)
        }
        return (life, firstVisit + Int64(days) * Scenario.day)
    }

    @Test func itComesToExpectYouAroundYourUsualTime() throws {
        let (life, nextVisit) = try Self.visitedDailyAt7pm(days: 6)
        var waiting = life
        waiting.advance(to: nextVisit - 15 * 60)
        var morning = life
        morning.advance(to: nextVisit - 12 * Scenario.hour)
        #expect(RulesV2.anticipation(waiting.state) > 0.6)
        #expect(RulesV2.anticipation(morning.state) == 0)

        // Near the time, it spends some of it watching the glass.
        var watched = 0
        var t = nextVisit - 50 * 60
        while t < nextVisit {
            waiting.advance(to: t)
            if waiting.state.activity == .watch { watched += 1 }
            t += 30
        }
        var early = life
        var watchedEarly = 0
        t = nextVisit - 6 * Scenario.hour
        while t < nextVisit - 5 * Scenario.hour - 10 * 60 {
            early.advance(to: t)
            if early.state.activity == .watch { watchedEarly += 1 }
            t += 30
        }
        #expect(watched > 0)
        #expect(watchedEarly == 0)
    }

    @Test func notComingNeverCostsAnything() throws {
        let (life, nextVisit) = try Self.visitedDailyAt7pm(days: 6)
        let trust = life.state.bond.trust
        var skipped = life
        skipped.advance(to: nextVisit + 2 * Scenario.day)
        #expect(skipped.state.bond.trust == trust)
        try skipped.record(.sessionBegan, at: nextVisit + 2 * Scenario.day)
        #expect(skipped.state.bond.trust == trust)
    }
}

@Suite("RulesV2: principles")
struct RulesV2PrincipleTests {
    /// Absence never lowers trust, even with the world going on while you are gone.
    @Test(arguments: [Int64(3600), Int64(2 * 86_400), Int64(30 * 86_400)])
    func absenceWithSensesNeverLowersTrust(away: Int64) throws {
        var life = Scenario.juvenile
        let t0 = life.state.tick
        for i in 0..<10 { try life.record(.touch(Touch(.stroke, strength: 0.8)), at: t0 + Int64(60 + i * 30)) }
        try life.record(.sessionEnded, at: t0 + 1000)
        let maturity = life.state.growth!.maturity
        let trust = life.state.bond.trust
        let senses: [Sense] = [
            Sense(.weather, "storm", level: 0.5), Sense(.handling, "dropped", level: 1),
            Sense(.sound, "dog", level: 1), Sense(.place, "new", level: 1), Sense(.proximity, "near"),
            Sense(.light, "dark", level: 0), Sense(.activity, "travelled", level: 1),
            Sense(.motion, "vehicle", level: 1),
        ]
        for (i, sense) in senses.enumerated() {
            try life.record(.sensed(sense), at: t0 + 1000 + away * Int64(i + 1) / Int64(senses.count + 1))
            #expect(life.state.bond.trust == trust)
        }
        try life.record(.sessionBegan, at: t0 + 1000 + away)
        #expect(life.state.bond.trust == trust)
        #expect(life.state.growth!.maturity >= maturity)
    }
}

@Suite("RulesV2: aliveness")
struct RulesV2AlivenessTests {
    /// A day of a raised creature (nine days of the same visits under each rule version).
    static func day(_ moment: Moment, _ rules: any LifeRules.Type, alone: Bool) throws -> Aliveness.Report {
        var life = Scenario.raised(moment, rules)
        if alone { try life.record(.sessionEnded, at: life.state.tick + 60) }
        return Aliveness.observe(life, for: Scenario.day)
    }

    /// Repetition, V1 -> V2, measured at this commit: see the commit message.
    @Test(arguments: [(Scenario.dusk, true), (Scenario.dusk, false), (Scenario.quietRoom, true), (Scenario.quietRoom, false)])
    func lessRepetitiveThanRulesV1AndStillCoherent(moment: Moment, alone: Bool) throws {
        let v1 = try Self.day(moment, RulesV1.self, alone: alone)
        let v2 = try Self.day(moment, RulesV2.self, alone: alone)
        #expect(v2.repetition < v1.repetition - 0.05, "v1 \(v1) v2 \(v2)")
        // Lower is better, to a point: a creature that never repeats has no habits.
        #expect(v2.repetition > 0.2, "\(v2)")
        #expect(v2.distinctActivities >= (alone ? 5 : 7), "\(v2)")
        #expect(v2.largestStep < 0.05, "\(v2)")
        #expect(Double(v2.flickers) <= 0.1 * Double(v2.episodes), "\(v2)")
        if alone {
            let traces = v2.tracesPerDayAlone ?? 0
            #expect(traces >= 2 && traces <= 20, "\(v2)")
        }
    }

    @Test func aSensedLifeStaysSmooth() throws {
        let life = try Scenario.liveSensing(end: 2 * Scenario.day)
        let report = Aliveness.observe(life, for: Scenario.day)
        #expect(report.largestStep < 0.05, "\(report)")
        #expect(Double(report.flickers) <= 0.1 * Double(report.episodes), "\(report)")
    }
}
