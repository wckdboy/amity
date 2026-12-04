import Foundation
import PhrenCore

/// Decides which readings of one channel become events.
///
/// A reading passes when it differs meaningfully from the last one sent (another kind, or a level
/// that moved by `levelStep` or more) and the channel has been quiet for `interval`. A meaningful
/// reading that arrives too soon is held and offered again when the interval is over, so a change
/// is never lost just because it came early. Pulses (being handled) pass every time, at most once
/// per `interval`.
struct SenseGate {
    enum Decision: Equatable {
        case send
        case hold(until: Date)
        case drop
    }

    let interval: TimeInterval
    let levelStep: Double
    let pulses: Bool

    private(set) var lastSent: Sense?
    private var lastDate: Date?
    private(set) var held: Sense?

    init(interval: TimeInterval, levelStep: Double = 0.15, pulses: Bool = false) {
        self.interval = interval
        self.levelStep = levelStep
        self.pulses = pulses
    }

    static func forChannel(_ channel: Sense.Channel) -> SenseGate {
        channel == .handling ? SenseGate(interval: 2, pulses: true) : SenseGate(interval: 20)
    }

    mutating func offer(_ sense: Sense, now: Date) -> Decision {
        guard pulses || isMeaningful(sense) else {
            // Back where it was: whatever was waiting is no longer news.
            held = nil
            return .drop
        }
        if let lastDate, now.timeIntervalSince(lastDate) < interval {
            if pulses { return .drop }
            held = sense
            return .hold(until: lastDate.addingTimeInterval(interval))
        }
        lastSent = sense
        lastDate = now
        held = nil
        return .send
    }

    /// Offers the held reading again once the interval is over.
    mutating func release(now: Date) -> Sense? {
        guard let held else { return nil }
        self.held = nil
        return offer(held, now: now) == .send ? held : nil
    }

    mutating func reset() {
        self = SenseGate(interval: interval, levelStep: levelStep, pulses: pulses)
    }

    private func isMeaningful(_ sense: Sense) -> Bool {
        guard let lastSent else { return true }
        return sense.kind != lastSent.kind || abs(sense.level - lastSent.level) >= levelStep - 1e-9
    }
}
