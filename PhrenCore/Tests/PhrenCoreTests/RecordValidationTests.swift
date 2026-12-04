import Testing
@testable import PhrenCore

/// `record` must check everything it can refuse before letting any time pass, so a refused event
/// leaves no trace in the life (not in the log, and not in how time was stepped).
@Suite("Recording refuses before it advances")
struct RecordValidationTests {
    /// Regression (determinism review of eng/senses-core, finding 1): recording a sense on a V1
    /// creature mid-hibernation, off the hour, used to finish the partial hour in one-second
    /// steps. RulesV1 ignored the sense, but the life still changed.
    @Test func aSenseOnARulesV1CreatureMidHibernationChangesNothing() throws {
        var life = Life.hatch(from: Scenario.dusk, rules: RulesV1.self)
        try life.record(.sessionEnded, at: 60)
        let mid = 5 * Scenario.day + 1799
        life.advance(to: mid)
        // The bug needs exactly this: hibernating, asked for a tick off the hour, and stopped short
        // of it on the last whole hour, so landing an event on `mid` would split that hour.
        #expect(life.state.hibernating)
        #expect(mid % Rules.hibernationStep != 0)
        #expect(life.state.tick == mid - mid % Rules.hibernationStep)
        var untouched = life

        #expect(throws: (any Error).self) {
            try life.record(.sensed(Sense(.light, "dark", level: 0)), at: mid)
        }
        #expect(life.log == untouched.log)
        #expect(life.state == untouched.state)

        life.advance(to: 7 * Scenario.day)
        untouched.advance(to: 7 * Scenario.day)
        #expect(Fingerprint.hex(life.fingerprint) == Fingerprint.hex(untouched.fingerprint))
        #expect(try life.verifyReplay())
    }
}
