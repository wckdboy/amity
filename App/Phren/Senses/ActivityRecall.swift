import CoreMotion
import Foundation
import PhrenCore

/// What the person did while Phren was closed, from the motion history iOS keeps (about a week).
/// Sent once per session, after it began: walked, ran, travelled or rested.
@MainActor
final class ActivityRecall: SenseSource {
    let channels: [Sense.Channel] = [.activity]
    private let activity = CMMotionActivityManager()
    private let pedometer = CMPedometer()
    private var active = false

    /// Gaps shorter than this are not "away".
    private static let minimumAway: TimeInterval = 10 * 60
    private static let history: TimeInterval = 7 * 86_400

    func start(_ channels: Set<Sense.Channel>, hub: SensorHub) async {
        active = true
        guard MotionPermission.available else {
            hub.report(.activity, .unavailable)
            return
        }
        guard await MotionPermission.request() else {
            if active { hub.report(.activity, .notAllowed) }
            return
        }
        guard active else { return }
        hub.report(.activity, .on)

        // The first session has nothing to recall.
        let now = hub.sessionStart
        guard let stop = hub.previousStop, now.timeIntervalSince(stop) >= Self.minimumAway else { return }
        let from = max(stop, now.addingTimeInterval(-Self.history))

        let spans = await activitySpans(from: from, to: now)
        let steps = await stepCount(from: from, to: now)
        guard active else { return }
        let summary = Self.summarize(spans, steps: steps, away: now.timeIntervalSince(from))
        hub.receive(summary)
    }

    func stop() {
        active = false
        activity.stopActivityUpdates()
        pedometer.stopUpdates()
    }

    struct Spans: Sendable {
        var walking: TimeInterval = 0
        var running: TimeInterval = 0
        var cycling: TimeInterval = 0
        var automotive: TimeInterval = 0
    }

    /// Time spent in each kind of movement. Each record lasts until the next one starts.
    private func activitySpans(from: Date, to: Date) async -> Spans {
        await withCheckedContinuation { (done: CheckedContinuation<Spans, Never>) in
            activity.queryActivityStarting(from: from, to: to, to: .main, withHandler: Self.spansHandler(from, to, done))
        }
    }

    private func stepCount(from: Date, to: Date) async -> Int? {
        guard CMPedometer.isStepCountingAvailable() else { return nil }
        return await withCheckedContinuation { (done: CheckedContinuation<Int?, Never>) in
            pedometer.queryPedometerData(from: from, to: to, withHandler: Self.stepsHandler(done))
        }
    }

    // Handlers are made outside the main actor: Core Motion may call them on any queue, and a
    // closure formed in a main-actor method would trap there.

    nonisolated private static func spansHandler(
        _ from: Date, _ to: Date, _ done: CheckedContinuation<Spans, Never>
    ) -> CMMotionActivityQueryHandler {
        { records, _ in
            var spans = Spans()
            let records = records ?? []
            for (i, r) in records.enumerated() where r.confidence != .low {
                let end = i + 1 < records.count ? records[i + 1].startDate : to
                let span = max(0, end.timeIntervalSince(max(r.startDate, from)))
                if r.automotive {
                    spans.automotive += span
                } else if r.cycling {
                    spans.cycling += span
                } else if r.running {
                    spans.running += span
                } else if r.walking {
                    spans.walking += span
                }
            }
            done.resume(returning: spans)
        }
    }

    nonisolated private static func stepsHandler(_ done: CheckedContinuation<Int?, Never>) -> CMPedometerHandler {
        { data, _ in done.resume(returning: data?.numberOfSteps.intValue) }
    }

    /// Reduces the history to one word and an amount relative to a full day.
    static func summarize(_ s: Spans, steps: Int?, away: TimeInterval) -> Sense {
        let minute = 60.0
        let walkedSteps = Double(steps ?? Int((s.walking + s.running) / minute * 100))
        if s.automotive + s.cycling >= 20 * minute && s.automotive + s.cycling > s.walking + s.running {
            return Sense(.activity, "travelled", level: (s.automotive + s.cycling) / (3 * 3600))
        }
        if s.running >= 10 * minute {
            return Sense(.activity, "ran", level: s.running / 3600)
        }
        if walkedSteps >= 1500 || s.walking >= 15 * minute {
            return Sense(.activity, "walked", level: walkedSteps / 10_000)
        }
        return Sense(.activity, "rested", level: away / 86_400)
    }
}
