/// Measures how alive a Phren seems, for the inspector and for tests (spec, *Aliveness metrics*).
///
/// Everything here only observes. It works on copies of a life and never records events or feeds
/// anything back into creature state, so it is outside the determinism contract and may change
/// freely.
public enum Aliveness {
    /// What a stretch of life looked like from outside.
    public struct Report: Equatable, Sendable {
        /// Seconds observed.
        public var span: Int64
        /// Times it started a new activity.
        public var episodes: Int
        /// Different activities it did.
        public var distinctActivities: Int
        /// Share of three-activity sequences that had already happened earlier in the span.
        /// Zero means it never repeated itself; one means it did the same thing over and over.
        public var repetition: Double
        /// Episodes shorter than `minEpisode` seconds: twitching between activities.
        public var flickers: Int
        /// The largest change of any inner pressure in one second. Small means smooth.
        public var largestStep: Double
        /// Traces it made while nobody was there, per day of absence. Nil if it was never alone.
        public var tracesPerDayAlone: Double?
    }

    /// Lets `life` (a copy) live on for `seconds` with nothing happening, and reports what it did.
    public static func observe(_ life: Life, for seconds: Int64, minEpisode: Int64 = 10) -> Report {
        var life = life
        let end = life.state.tick + seconds
        let start = life.state.tick

        var sequence: [Activity] = [life.state.activity]
        var episodeStart = life.state.tick
        var flickers = 0
        var largestStep = 0.0
        var aloneSeconds: Int64 = 0
        var seenTraces = Set(life.state.traces.map(\.id))
        var tracesAlone = 0

        while life.state.tick < end {
            let before = life.state
            // Mirrors `Life.advance`: hour steps while hibernating on an hour boundary, otherwise
            // seconds. Keep in step with it, or `largestStep` silently measures something else.
            let step: Int64 =
                before.hibernating && before.tick % Rules.hibernationStep == 0
                    && end - before.tick >= Rules.hibernationStep
                ? Rules.hibernationStep : 1
            life.advance(to: before.tick + step)
            guard life.state.tick > before.tick else { break }
            let after = life.state
            let dt = after.tick - before.tick

            if !before.userPresent { aloneSeconds += dt }
            if dt == 1 { largestStep = max(largestStep, change(before.pressures, after.pressures)) }
            for trace in after.traces where !seenTraces.contains(trace.id) {
                seenTraces.insert(trace.id)
                if trace.madeAlone { tracesAlone += 1 }
            }
            if after.activity != before.activity {
                if after.tick - episodeStart < minEpisode { flickers += 1 }
                episodeStart = after.tick
                sequence.append(after.activity)
            }
        }

        return Report(
            span: life.state.tick - start,
            episodes: sequence.count,
            distinctActivities: Set(sequence).count,
            repetition: repetition(of: sequence),
            flickers: flickers,
            largestStep: largestStep,
            tracesPerDayAlone: aloneSeconds > 0
                ? Double(tracesAlone) * 86_400 / Double(aloneSeconds) : nil)
    }

    /// How far apart two creatures are in who they have become: habits, bond and inner weather.
    /// Zero for identical states; roughly one for very different ones.
    public static func divergence(_ a: CreatureState, _ b: CreatureState) -> Double {
        precondition(a.habits.count == b.habits.count, "states from different rule versions")
        var parts: [Double] = []
        for (x, y) in zip(a.habits, b.habits) { parts.append(x - y) }
        parts.append(a.bond.trust - b.bond.trust)
        parts.append(a.bond.familiarity - b.bond.familiarity)
        for (x, y) in zip(values(a.pressures), values(b.pressures)) { parts.append(x - y) }
        let sumSquares = parts.reduce(0) { $0 + $1 * $1 }
        return (sumSquares / Double(parts.count)).squareRoot()
    }

    // MARK: Pieces

    static func repetition(of sequence: [Activity]) -> Double {
        guard sequence.count >= 3 else { return 0 }
        var seen = Set<[Activity]>()
        var repeats = 0
        for i in 0...(sequence.count - 3) {
            let gram = Array(sequence[i..<(i + 3)])
            if !seen.insert(gram).inserted { repeats += 1 }
        }
        return Double(repeats) / Double(sequence.count - 2)
    }

    private static func values(_ p: Pressures) -> [Double] {
        [p.arousal, p.valence, p.curiosity, p.fatigue, p.unease, p.warmth]
    }

    private static func change(_ a: Pressures, _ b: Pressures) -> Double {
        zip(values(a), values(b)).map { abs($0 - $1) }.max() ?? 0
    }
}
