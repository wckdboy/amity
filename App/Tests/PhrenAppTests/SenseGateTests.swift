import Foundation
import PhrenCore
import Testing

@Suite("SenseGate")
struct SenseGateTests {
    let t0 = Date(timeIntervalSince1970: 1_000_000)

    @Test func firstReadingPasses() {
        var gate = SenseGate(interval: 20)
        #expect(gate.offer(Sense(.sound, "rain", level: 0.5), now: t0) == .send)
    }

    @Test func sameReadingIsDropped() {
        var gate = SenseGate(interval: 20)
        _ = gate.offer(Sense(.sound, "rain", level: 0.5), now: t0)
        #expect(gate.offer(Sense(.sound, "rain", level: 0.55), now: t0.addingTimeInterval(60)) == .drop)
    }

    @Test func earlyChangeIsHeldThenReleased() {
        var gate = SenseGate(interval: 20)
        _ = gate.offer(Sense(.sound, "rain", level: 0.5), now: t0)
        let music = Sense(.sound, "music", level: 0.5)
        #expect(gate.offer(music, now: t0.addingTimeInterval(5)) == .hold(until: t0.addingTimeInterval(20)))
        #expect(gate.release(now: t0.addingTimeInterval(21)) == music)
        #expect(gate.lastSent == music)
        #expect(gate.release(now: t0.addingTimeInterval(22)) == nil)
    }

    @Test func returningToTheLastSentClearsWhatWasHeld() {
        var gate = SenseGate(interval: 20)
        _ = gate.offer(Sense(.sound, "rain", level: 0.5), now: t0)
        _ = gate.offer(Sense(.sound, "music", level: 0.5), now: t0.addingTimeInterval(5))
        #expect(gate.offer(Sense(.sound, "rain", level: 0.5), now: t0.addingTimeInterval(6)) == .drop)
        #expect(gate.held == nil)
    }

    @Test func levelStepIsInclusive() {
        var gate = SenseGate(interval: 20, levelStep: 0.15)
        _ = gate.offer(Sense(.light, "dim", level: 0.5), now: t0)
        #expect(gate.offer(Sense(.light, "dim", level: 0.65), now: t0.addingTimeInterval(30)) == .send)
    }

    @Test func pulsesPassAtMostOncePerInterval() {
        var gate = SenseGate.forChannel(.handling)
        let shake = Sense(.handling, "shaken", level: 0.8)
        #expect(gate.offer(shake, now: t0) == .send)
        #expect(gate.offer(shake, now: t0.addingTimeInterval(1)) == .drop)
        #expect(gate.offer(shake, now: t0.addingTimeInterval(2.1)) == .send)
        #expect(gate.held == nil)
    }

    @Test func resetForgetsEverything() {
        var gate = SenseGate(interval: 20)
        _ = gate.offer(Sense(.sound, "rain", level: 0.5), now: t0)
        gate.reset()
        #expect(gate.lastSent == nil)
        #expect(gate.offer(Sense(.sound, "rain", level: 0.5), now: t0.addingTimeInterval(1)) == .send)
    }
}
