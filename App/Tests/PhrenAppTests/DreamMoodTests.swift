import Foundation
import PhrenCore
import Testing

/// Dreams follow what happened: a rough day makes troubled dreams that go back to its scares, a
/// gentle day makes warm ones. Built from real lives (the core's own rules), not hand-made state.
@Suite("Dream mood")
struct DreamMoodTests {
    static let birth = Date(timeIntervalSince1970: 1_780_000_000)

    /// A life with a gentle start (firsts: hatching, touch, held), so warm pinned memories exist
    /// whatever the day did next.
    static func start() throws -> Life {
        var life = Life.hatch(from: TestMode.fixedMoment(now: birth))
        try life.record(.sessionBegan, at: 10)
        try life.record(.touch(Touch(.poke, strength: 0.4)), at: 30)
        try life.record(.touch(Touch(.hold, strength: 0.6)), at: 60)
        try life.record(.touch(Touch(.stroke, strength: 0.6)), at: 90)
        return life
    }

    /// Hours later, a rough spell: shaken hard, again and again, then left to sleep it off.
    static func roughDay() throws -> Life {
        var life = try start()
        var t: Int64 = 6 * 3600
        for _ in 0..<4 {
            try life.record(.touch(Touch(.shake, strength: 0.9)), at: t)
            try life.record(.touch(Touch(.poke, strength: 0.9)), at: t + 20)
            t += 300
        }
        life.advance(to: t + 1800)  // half an hour later, when it dreams
        return life
    }

    /// The same start, then a gentle spell: stroked, held and praised.
    static func gentleDay() throws -> Life {
        var life = try start()
        var t: Int64 = 6 * 3600
        for _ in 0..<4 {
            try life.record(.touch(Touch(.stroke, strength: 0.6)), at: t)
            try life.record(.touch(Touch(.hold, strength: 0.6)), at: t + 30)
            try life.record(.praise, at: t + 60)
            t += 300
        }
        life.advance(to: t + 1800)
        return life
    }

    static func mood(_ life: Life, trajectory: [Pressures] = []) -> DreamMood {
        let s = life.state
        return DreamMood.make(
            moments: DreamMoment.read(life.log, now: s.tick), pressures: s.pressures,
            roughness: s.bond.roughness, trajectory: trajectory, memories: s.memories.map(DreamMemory.init),
            now: s.tick)
    }

    static func scares(_ life: Life) -> Set<Int64> {
        Set(life.state.memories.filter { DreamMotif($0.kind) == .scare }.map(\.id))
    }

    /// A model that ignored the day: warm, about the hatching.
    static func cheerful(_ offered: [DreamMemory]) -> DreamProposal {
        let warm = offered.filter { $0.motif.affect > 0 }.prefix(2).map(\.id)
        return DreamProposal(memoryRefs: warm, tone: 0.9, glyph: "✶", shape: .warmth, source: .model)
    }

    /// A model that ignored the day the other way: troubled, about whatever scare there is.
    static func troubled(_ offered: [DreamMemory]) -> DreamProposal {
        let dark = offered.filter { $0.motif == .scare }.prefix(1).map(\.id)
        return DreamProposal(memoryRefs: dark.isEmpty ? [offered[0].id] : dark, tone: -0.9, glyph: "◌",
                             shape: .falling, source: .model)
    }

    // MARK: Reading the day

    @Test func readsRoughAndGentleMomentsFromTheLog() {
        let log: [LoggedEvent] = [
            LoggedEvent(tick: 10, event: .touch(Touch(.shake, strength: 0.9))),  // too old
            LoggedEvent(tick: 100_000, event: .touch(Touch(.shake, strength: 0.8))),
            LoggedEvent(tick: 100_010, event: .sensed(Sense(.sound, "quiet", level: 0.1))),
            LoggedEvent(tick: 100_020, event: .sensed(Sense(.sound, "noise", level: 0.95))),  // out of quiet
            LoggedEvent(tick: 100_030, event: .sensed(Sense(.sound, "noise", level: 0.95))),  // no jump
            LoggedEvent(tick: 100_040, event: .sensed(Sense(.handling, "dropped", level: 0.7))),
            LoggedEvent(tick: 100_050, event: .praise),
            LoggedEvent(tick: 100_060, event: .touch(Touch(.stroke, strength: 0.5))),
        ]
        let moments = DreamMoment.read(log, now: 100_100)
        let kinds: [DreamMoment.Kind] = moments.map(\.kind)
        let expected: [DreamMoment.Kind] = [.shaken, .startled, .dropped, .praised, .stroked]
        #expect(kinds == expected)
        #expect(moments.first?.age == 100)
        let rough: Int = moments.filter { $0.feeling < 0 }.count
        #expect(rough == 3)
    }

    // MARK: A rough day

    @Test func aRoughDayAimsForATroubledDream() throws {
        let life = try Self.roughDay()
        let mood = Self.mood(life)
        #expect(mood.target <= -0.4, "target \(mood.target)")
        #expect(mood.isClear)
        #expect(mood.rough > mood.gentle)
        let dark: Set<String> = ["uneasy", "restless", "strange", "longing"]
        let leansDark: Bool = mood.leans.allSatisfy { dark.contains($0) }
        #expect(leansDark)
    }

    @Test func aRoughDayOffersItsScaresAndLeadsWithOne() throws {
        let life = try Self.roughDay()
        let mood = Self.mood(life)
        let scares = Self.scares(life)
        #expect(scares.count >= 4)
        let offered = DreamMemory.offered(from: life.state, mood: mood)
        // The day's scares come before the old warm firsts.
        let firstThree: Bool = offered.prefix(3).allSatisfy { scares.contains($0.id) }
        #expect(firstThree)
        let lead = try #require(mood.lead(in: offered))
        #expect(scares.contains(lead.id))
        // What the model is told: scares to choose from, and a band below zero.
        let fitting = mood.fitting(in: offered)
        let allScares: Bool = fitting.allSatisfy { scares.contains($0.id) }
        #expect(fitting.count > 1)
        #expect(allScares)
        #expect(mood.band.high < 0)
    }

    @Test func aRoughDayBendsACheerfulModelDream() throws {
        let life = try Self.roughDay()
        let mood = Self.mood(life)
        let offered = DreamMemory.offered(from: life.state, mood: mood)
        let existing = Set(life.state.memories.map(\.id))
        var rng = SplitMix(state: 11)
        let steered = mood.steer(Self.cheerful(offered), offered: offered, using: &rng)
        #expect(steered.tone < -0.2, "tone \(steered.tone)")
        #expect(steered.shape != .warmth)
        #expect(Self.scares(life).contains(steered.memoryRefs[0]))
        let dream = try #require(DreamCheck.validate(steered, offered: offered, existing: existing))
        #expect(dream.thought.memoryRefs == steered.memoryRefs)
        #expect(dream.thought.tone < 0)
        // A model that already agreed keeps its own darker tone.
        let agreed = mood.steer(Self.troubled(offered), offered: offered, using: &rng)
        #expect(abs(agreed.tone - -0.9) < 1e-9)
    }

    @Test func aRoughDayMakesTroubledRuleDreamsAboutScares() throws {
        let life = try Self.roughDay()
        let mood = Self.mood(life)
        let offered = DreamMemory.offered(from: life.state, mood: mood)
        let existing = Set(life.state.memories.map(\.id))
        let scares = Self.scares(life)
        var rng = SplitMix(state: 5)
        for _ in 0..<300 {
            let p = try #require(RuleDreamer.dream(from: offered, mood: mood, using: &rng))
            #expect(p.tone < -0.15, "tone \(p.tone)")
            let aboutAScare: Bool = p.memoryRefs.contains { scares.contains($0) }
            #expect(aboutAScare)
            #expect(p.shape != .warmth)
            let dream = try #require(DreamCheck.validate(p, offered: offered, existing: existing))
            #expect(dream.thought.memoryRefs == p.memoryRefs)
        }
    }

    /// The whole way: the steered dream is recorded by the core and replays identically.
    @Test func aRoughDreamIsRecordedOnceAndReplays() throws {
        var life = try Self.roughDay()
        let mood = Self.mood(life)
        let offered = DreamMemory.offered(from: life.state, mood: mood)
        var rng = SplitMix(state: 2)
        let p = try #require(RuleDreamer.dream(from: offered, mood: mood, using: &rng))
        let dream = try #require(DreamCheck.validate(p, offered: offered, existing: Set(life.state.memories.map(\.id))))
        let logged = try life.record(.imagined(dream.thought), at: life.state.tick)
        #expect(logged.event == .imagined(dream.thought))
        #expect(try life.verifyReplay())
    }

    // MARK: A gentle day

    @Test func aGentleDayAimsForAWarmDream() throws {
        let life = try Self.gentleDay()
        let mood = Self.mood(life)
        #expect(mood.target >= 0.3, "target \(mood.target)")
        #expect(mood.isClear)
        #expect(mood.gentle > mood.rough)
        #expect(Self.scares(life).isEmpty)
        let offered = DreamMemory.offered(from: life.state, mood: mood)
        let lead = try #require(mood.lead(in: offered))
        #expect(lead.motif.affect > 0)
    }

    @Test func aGentleDayBendsATroubledModelDreamAndRuleDreamsStayWarm() throws {
        // A model that dreamt darkly anyway is brought back up; the rules dream warm.
        let life = try Self.gentleDay()
        let mood = Self.mood(life)
        let offered = DreamMemory.offered(from: life.state, mood: mood)
        var rng = SplitMix(state: 13)
        let steered = mood.steer(Self.troubled(offered), offered: offered, using: &rng)
        #expect(steered.tone > 0, "tone \(steered.tone)")
        #expect(steered.shape != .falling)
        let warmIDs: Set<Int64> = Set(offered.filter { $0.motif.affect > 0 }.map(\.id))
        let aboutSomethingWarm: Bool = steered.memoryRefs.contains { warmIDs.contains($0) }
        #expect(aboutSomethingWarm)
        for _ in 0..<300 {
            let p = try #require(RuleDreamer.dream(from: offered, mood: mood, using: &rng))
            #expect(p.tone > 0, "tone \(p.tone)")
        }
    }

    @Test func aGentleHourAfterARoughDayIsNotYetAWarmDream() throws {
        // How it ran while watched counts: unease all evening keeps the tone below the gentle one.
        let life = try Self.gentleDay()
        let calm = Self.mood(life)
        let uneasy = Pressures(arousal: 0.8, valence: 0.1, curiosity: 0.2, fatigue: 0.3, unease: 0.9, warmth: 0)
        let watched = Self.mood(life, trajectory: Array(repeating: uneasy, count: 60))
        #expect(watched.target < calm.target)
    }

    // MARK: A quiet day

    @Test func aQuietDayLeavesTheDreamFree() {
        let mood = DreamMood.neutral
        #expect(!mood.isClear)
        for tone in [-1.0, -0.4, 0, 0.7, 1] { #expect(mood.hold(tone) == tone) }
        let offered = [DreamMemory(id: 1, kind: .scare, tick: 0, salience: 0.5, pinned: false)]
        var rng = SplitMix(state: 1)
        let p = DreamProposal(memoryRefs: [1], tone: 0.8, glyph: nil, shape: .warmth, source: .model)
        #expect(mood.steer(p, offered: offered, using: &rng) == p)
    }
}
