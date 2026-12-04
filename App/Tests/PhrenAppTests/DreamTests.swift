import Foundation
import PhrenCore
import Testing

/// Dreams: what may be recorded, when it dreams, and that watching the time away changes nothing.
@Suite("Dreams")
struct DreamTests {
    static func memory(_ id: Int64, _ kind: MemoryItem.Kind, salience: Double = 0.5, pinned: Bool = false) -> DreamMemory {
        DreamMemory(id: id, kind: kind, tick: 100, salience: salience, pinned: pinned)
    }

    let offered = [
        memory(1, .first(.hatching), salience: 1, pinned: true),
        memory(4, .first(.touch), salience: 1, pinned: true),
        memory(7, .touch(.hold), salience: 0.4),
        memory(9, .scare, salience: 0.6),
    ]
    var existing: Set<Int64> { [1, 4, 7, 9, 12] }

    func proposal(_ refs: [Int64], tone: Double = 0.5, glyph: String? = "✶") -> DreamProposal {
        DreamProposal(memoryRefs: refs, tone: tone, glyph: glyph, shape: .warmth, source: .model)
    }

    // MARK: Validation

    @Test func keepsOnlyMemoriesThatAreOfferedAndExist() throws {
        // 12 exists but was not offered; 99 exists nowhere; 9 was offered but is gone now.
        let dream = try #require(DreamCheck.validate(
            proposal([4, 12, 99, 9, 1]), offered: offered, existing: [1, 4, 7, 12]))
        #expect(dream.thought.memoryRefs == [4, 1])
    }

    @Test func dropsDuplicatesAndKeepsAtMostThree() throws {
        let dream = try #require(DreamCheck.validate(proposal([7, 7, 4, 1, 9]), offered: offered, existing: existing))
        #expect(dream.thought.memoryRefs == [7, 4, 1])
    }

    @Test func refusesADreamAboutNothingReal() {
        #expect(DreamCheck.validate(proposal([]), offered: offered, existing: existing) == nil)
        #expect(DreamCheck.validate(proposal([99, 100]), offered: offered, existing: existing) == nil)
        #expect(DreamCheck.validate(proposal([1, 4]), offered: offered, existing: []) == nil)
    }

    @Test func clampsTone() throws {
        for (raw, want) in [(3.0, 1.0), (-2.5, -1.0), (0.25, 0.25), (Double.nan, 0.0), (.infinity, 1.0)] {
            let dream = try #require(DreamCheck.validate(proposal([1], tone: raw), offered: offered, existing: existing))
            #expect(dream.thought.tone == want)
        }
    }

    @Test func keepsOnlyAllowedGlyphs() throws {
        for glyph in DreamGlyph.allowed {
            let dream = try #require(DreamCheck.validate(proposal([1], glyph: glyph), offered: offered, existing: existing))
            #expect(dream.thought.glyph == glyph)
        }
        for glyph in ["hello", "a", "", "✶✶", "🙂", "warm"] {
            let dream = try #require(DreamCheck.validate(proposal([1], glyph: glyph), offered: offered, existing: existing))
            #expect(dream.thought.glyph == nil)
        }
        #expect(DreamGlyph.allowed.allSatisfy { $0.count == 1 && !$0.unicodeScalars.contains { $0.properties.isAlphabetic } })
    }

    // MARK: The rule-based dreamer

    @Test func ruleDreamsAlwaysValidate() throws {
        var rng = SplitMix(state: 42)
        for _ in 0..<500 {
            let p = try #require(RuleDreamer.dream(from: offered, using: &rng))
            #expect((1...3).contains(p.memoryRefs.count))
            #expect(Set(p.memoryRefs).count == p.memoryRefs.count)
            #expect((-1...1).contains(p.tone))
            #expect(p.glyph.map(DreamGlyph.isAllowed) == true)
            let dream = try #require(DreamCheck.validate(p, offered: offered, existing: existing))
            #expect(dream.thought.memoryRefs == p.memoryRefs)
        }
        #expect(RuleDreamer.dream(from: [], using: &rng) == nil)
    }

    @Test func motifsFollowWhatHappened() {
        #expect(DreamMotif(.first(.touch)) == .hand)
        #expect(DreamMotif(.first(.hatching)) == .hatch)
        #expect(DreamMotif(.first(.held)) == .rocked)
        #expect(DreamMotif(.firstSensed(channel: .handling, kind: "rocked")) == .rocked)
        #expect(DreamMotif(.reunion(awaySeconds: 3600)) == .meeting)
        #expect(DreamMotif(.scare) == .scare)
        #expect(DreamMotif(.touch(.stroke)) == .caress)
    }

    // MARK: Scheduling

    @Test func dreamsOnlyAfterTwentyToThirtyMinutesOfSleep() {
        var s = DreamSchedule(interval: 1500)
        for _ in 0..<299 {
            let due = s.observe(asleep: true, seconds: 5)
            #expect(!due)
        }  // 1495 s
        let due = s.observe(asleep: true, seconds: 5)
        #expect(due)
        s.dreamt(nextInterval: 1200)
        #expect(!s.isDue)
        #expect(s.slept == 0)
    }

    @Test func awakeTimeDoesNotCount() {
        var s = DreamSchedule(interval: 1200)
        for _ in 0..<1000 {
            let due = s.observe(asleep: false, seconds: 5)
            #expect(!due)
        }
        #expect(s.slept == 0)
    }

    @Test func aStalledClockNeverCountsAsLongSleep() {
        var s = DreamSchedule(interval: 1200)
        let due = s.observe(asleep: true, seconds: 100_000)
        #expect(!due)
        #expect(s.slept == DreamSchedule.maxStep)
        _ = s.observe(asleep: true, seconds: -50)
        #expect(s.slept == DreamSchedule.maxStep)
    }

    @Test func intervalStaysWithinTwentyToThirtyMinutes() {
        #expect(DreamSchedule(interval: 5).interval == 1200)
        #expect(DreamSchedule(interval: 99_999).interval == 1800)
        #expect(DreamSchedule(interval: .nan).interval == 1200)
        var rng = SplitMix(state: 7)
        for _ in 0..<200 {
            let s = DreamSchedule(using: &rng)
            #expect((1200...1800).contains(s.interval))
        }
    }

    @Test func remembersOnceAfterSleepingWhileAway() {
        #expect(!DreamSchedule.remembers(sleptAway: 0, dreamtSinceReturn: false))
        #expect(!DreamSchedule.remembers(sleptAway: 1199, dreamtSinceReturn: false))
        #expect(DreamSchedule.remembers(sleptAway: 1200, dreamtSinceReturn: false))
        #expect(!DreamSchedule.remembers(sleptAway: 40_000, dreamtSinceReturn: true))
    }

    // MARK: The core accepts them

    @Test func theCoreRecordsAValidatedDreamAndRefusesAnInventedMemory() throws {
        var life = Life.hatch(from: TestMode.fixedMoment(now: Date(timeIntervalSince1970: 1_780_000_000)))
        try life.record(.touch(Touch(.poke)), at: 30)
        try life.record(.touch(Touch(.hold, strength: 0.8)), at: 60)
        let offered = DreamMemory.offered(from: life.state)
        #expect(!offered.isEmpty)
        var rng = SplitMix(state: 3)
        let p = try #require(RuleDreamer.dream(from: offered, using: &rng))
        let dream = try #require(DreamCheck.validate(
            p, offered: offered, existing: Set(life.state.memories.map(\.id))))
        let logged = try life.record(.imagined(dream.thought), at: 90)
        #expect(logged.event == .imagined(dream.thought))
        #expect(try life.verifyReplay())
        #expect(throws: LifeError.self) { try life.record(.imagined(Thought(memoryRefs: [9_999], tone: 0)), at: 120) }
    }

    /// Watching the time away pass (for a remembered dream) must not change where the life ends up.
    @Test func measuringSleepAwayChangesNothing() throws {
        var life = Life.hatch(from: TestMode.fixedMoment(now: Date(timeIntervalSince1970: 1_780_000_000)))
        try life.record(.sessionEnded, at: 60)
        for away: Int64 in [1_000, 40_000, 300_000] {  // the last crosses into hibernation
            var watched = life, plain = life
            let slept = AwaySleep.measure(&watched, until: 60 + away)
            try watched.record(.sessionBegan, at: 60 + away)
            try plain.record(.sessionBegan, at: 60 + away)
            #expect(watched.state == plain.state)
            #expect(watched.fingerprint == plain.fingerprint)
            #expect((0...away).contains(slept))
        }
    }

    // MARK: Watching

    @Test func aDreamFadesInPlaysEachMomentAndEnds() {
        var cue = DreamCue(motifs: [.hand, .rocked, .meeting], shape: .returning, tone: 0.5, clock: 0, seed: 9)
        #expect(cue.level == 0)
        #expect(cue.duration == 3 * 2 * 14 + DreamCue.fadeOut)
        cue.clock = 20
        #expect(cue.level == 1)
        #expect(cue.current == .rocked)
        cue.clock = 14 * 3 + 1
        #expect(cue.current == .hand)  // the second time round
        cue.clock = cue.duration
        #expect(cue.isOver && cue.level == 0)
        // Packed: three bits per motif, the count less one, the shape.
        #expect(cue.packed & 7 == DreamMotif.hand.rawValue)
        #expect((cue.packed >> 3) & 7 == DreamMotif.rocked.rawValue)
        #expect((cue.packed >> 6) & 7 == DreamMotif.meeting.rawValue)
        #expect((cue.packed >> 9) & 3 == 2)
        #expect((cue.packed >> 11) & 7 == DreamShape.returning.index)
        #expect(cue.packed < 1 << 24)  // carried exactly by a float
    }
}
