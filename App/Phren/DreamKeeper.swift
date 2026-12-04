import Foundation
import FoundationModels
import Observation
import os
import PhrenCore

// MARK: Imagination: Apple's on-device model

/// What the on-device model fills in, by guided generation. Never shown, never stored: only the
/// validated `Thought` it becomes is recorded.
@Generable
struct DreamDraft {
    @Guide(description: "The ids of the memories this dream returns to, taken only from the list given", .count(1...3))
    var memoryIDs: [Int]
    @Guide(description: "How the dream feels, from -10 (frightened, troubled) through 0 to 10 (warm, safe)", .range(-10...10))
    var tone: Int
    @Guide(description: "One symbol for the dream", .anyOf(DreamGlyph.allowed))
    var glyph: String
    @Guide(description: "How the dream moves")
    var shape: DreamDraftShape
}

@Generable
enum DreamDraftShape {
    case returning, falling, warmth, chase, drifting, rain

    var shape: DreamShape {
        switch self {
        case .returning: .returning
        case .falling: .falling
        case .warmth: .warmth
        case .chase: .chase
        case .drifting: .drifting
        case .rain: .rain
        }
    }
}

/// What the imagination is told: real memories and how it has been, as data. Built on the main
/// thread from the creature's state and log; never stored.
struct DreamContext: Sendable {
    var offered: [DreamMemory]
    var now: Int64
    var pressures: Pressures
    var trust: Double
    var familiarity: Double
    /// What happened in the last day, as short counts ("stroked 4", "shaken 2", "heard rain").
    var day: [String]
    /// The last few dreams: shape and tone.
    var recent: [(shape: DreamShape, tone: Double)]
    /// A lean for tonight, chosen by the app's own randomness among those that fit the day, so
    /// dreams don't settle into one.
    var lean: String
    /// What the day says the dream should feel like; the proposal is steered toward it.
    var mood: DreamMood
    /// The rough and gentle moments of the day, by kind, for the model.
    var felt: [String]

    @MainActor
    static func make(
        _ life: Life, records: [DreamRecord], trajectory: [Pressures],
        using rng: inout some RandomNumberGenerator
    ) -> DreamContext {
        let s = life.state
        let moments = DreamMoment.read(life.log, now: s.tick)
        let mood = DreamMood.make(
            moments: moments, pressures: s.pressures, roughness: s.bond.roughness, trajectory: trajectory,
            memories: s.memories.map(DreamMemory.init), now: s.tick)
        var felt: [String] = []
        for kind in DreamMoment.Kind.allCases {
            let n = moments.filter { $0.kind == kind }.count
            if n > 0 { felt.append("\(kind.rawValue) \(n)") }
        }
        var touches: [Touch.Kind: Int] = [:]
        var praise = 0
        var sensed: [String] = []
        for e in life.log.reversed() {
            if e.tick < s.tick - 86_400 { break }
            switch e.event {
            case .touch(let t): touches[t.kind, default: 0] += 1
            case .praise: praise += 1
            case .sensed(let x) where !sensed.contains("\(x.channel.rawValue) \(x.kind)") && sensed.count < 6:
                sensed.append("\(x.channel.rawValue) \(x.kind)")
            default: break
            }
        }
        var day: [String] = []
        let words: [Touch.Kind: String] = [.poke: "poked", .stroke: "stroked", .hold: "held", .shake: "shaken roughly"]
        for k in Touch.Kind.allCases { if let n = touches[k] { day.append("\(words[k] ?? "\(k)") \(n) times") } }
        if praise > 0 { day.append("praised \(praise) times") }
        day += sensed.map { "sensed \($0)" }
        let recent = records.suffix(3).compactMap { r -> (DreamShape, Double)? in
            guard let e = life.log.last(where: { $0.tick == r.tick }), case .imagined(let t) = e.event else { return nil }
            return (r.shape, t.tone)
        }
        return DreamContext(
            offered: DreamMemory.offered(from: s, mood: mood), now: s.tick, pressures: s.pressures,
            trust: s.bond.trust, familiarity: s.bond.familiarity, day: day,
            recent: recent.map { (shape: $0.0, tone: $0.1) },
            lean: mood.leans.randomElement(using: &rng) ?? "", mood: mood, felt: felt)
    }
}

/// Phren's imagination, on this phone only: `SystemLanguageModel` (never Private Cloud Compute).
enum Imagination {
    static let log = Logger(subsystem: "sh.amity.phren", category: "Dreams")

    /// Whether the on-device model can be used, and a line for the inspector.
    static func status() -> (available: Bool, line: String) {
        switch SystemLanguageModel.default.availability {
        case .available:
            return (true, "Apple Intelligence: available. It dreams with the on-device model.")
        case .unavailable(let reason):
            let why: String = switch reason {
            case .deviceNotEligible: "not on this device"
            case .appleIntelligenceNotEnabled: "turned off in Settings"
            case .modelNotReady: "not ready yet"
            @unknown default: "unavailable"
            }
            return (false, "Apple Intelligence: \(why). It dreams by its own simple rules.")
        }
    }

    static let instructions = """
        You are the dreaming imagination of Phren, a small jellyfish-like creature with no words. \
        While it sleeps, choose which of its real memories it dreams about, how the dream feels, one \
        symbol for it, and how it moves. Use only memory ids from the list.
        Strong memories and firsts come back more often, but a quiet one can surface too.
        Tone: let it follow what really happened today and how it has been. A rough day (shaken, dropped, \
        startled, scared) makes a troubled dream (below 0) that goes back to those scares; a gentle day \
        (held, stroked, praised, reunions, warmth) makes a warm one (above 0). You are given tonight's \
        tone from what happened: stay close to it. A dream is rarely exactly 0.
        Shapes: returning (going back to a moment again), falling (sinking, losing hold), warmth \
        (being close, glowing), chase (something quick, pursuing or fleeing), drifting (slow, floating), \
        rain (many small things falling softly). Vary the shape from night to night: avoid the shapes \
        of its last dreams unless they truly fit better.
        """

    /// The context the model sees, as plain data.
    static func prompt(_ c: DreamContext) -> String {
        var lines = ["Memories (id: kind, how it felt, how long ago, strength):"]
        for m in c.offered {
            let kept = m.pinned ? ", kept" : ""
            let affect = m.motif.affect
            let felt = affect < 0 ? "frightening" : affect >= 0.6 ? "warm" : "calm"
            lines.append(String(format: "%lld: %@, %@, %@ ago, %.2f%@", m.id, DreamWords.kind(m.kind), felt,
                                DreamWords.ago(c.now - m.tick), m.salience, kept))
        }
        let p = c.pressures
        lines.append(String(format: "How it has been (0 to 1): valence %.2f, unease %.2f, warmth %.2f, arousal %.2f, "
                            + "fatigue %.2f, curiosity %.2f. Trust %.2f, familiarity %.2f.",
                            p.valence, p.unease, p.warmth, p.arousal, p.fatigue, p.curiosity, c.trust, c.familiarity))
        lines.append("The last day: " + (c.day.isEmpty ? "quiet." : c.day.joined(separator: ", ") + "."))
        if !c.felt.isEmpty { lines.append("Moments that moved it: " + c.felt.joined(separator: ", ") + ".") }
        // A band and a few fitting memories, not one value and one memory: the model copies exact
        // answers, and dreams would stop varying.
        let band = c.mood.band
        lines.append("Today felt \(c.mood.word). Tonight's tone: anywhere from \(band.low) to \(band.high).")
        let fitting = c.mood.fitting(in: c.offered).map { "\($0.id) (\(DreamWords.kind($0.kind)))" }
        if !fitting.isEmpty {
            lines.append("Memories that fit today; use at least one: " + fitting.joined(separator: ", ") + ".")
        }
        if !c.recent.isEmpty {
            let r = c.recent.map { String(format: "%@ (tone %+.0f)", $0.shape.rawValue, $0.tone * 10) }
            lines.append("Its last dreams: " + r.joined(separator: ", ") + ".")
        }
        lines.append("Tonight it leans \(c.lean).")
        return lines.joined(separator: "\n")
    }

    /// Asks the on-device model for a dream. Nil when the model isn't available or fails; the
    /// caller falls back to the rule-based dreamer. Runs wherever it is called; call it off main.
    static func propose(_ c: DreamContext) async -> DreamProposal? {
        guard !c.offered.isEmpty, SystemLanguageModel.default.availability == .available else { return nil }
        do {
            let session = LanguageModelSession(model: .default, instructions: instructions)
            let response = try await session.respond(
                to: prompt(c), generating: DreamDraft.self,
                // Temperature only: the sampling argument is named differently across SDKs
                // (`sampling:` on CI's iOS 26 SDK, `samplingMode:` on iOS 27); default sampling is random.
                options: GenerationOptions(temperature: 1.0, maximumResponseTokens: 160))
            let d = response.content
            return DreamProposal(
                memoryRefs: d.memoryIDs.map(Int64.init), tone: Double(d.tone) / 10, glyph: d.glyph,
                shape: d.shape.shape, source: .model)
        } catch {
            // The kind of failure only; never what was asked or answered.
            log.error("dream generation failed: \(String(describing: type(of: error)), privacy: .public)")
            return nil
        }
    }
}

// MARK: The journal

/// What the app keeps about a dream beyond its `Thought`: the shape and where it came from. Kept
/// next to the creature file; the `Thought` in the log stays the truth.
struct DreamRecord: Codable, Equatable, Sendable {
    var tick: Int64
    var refs: [Int64]
    var shape: DreamShape
    var source: DreamSource
}

/// One dream in the inspector's journal.
struct DreamEntry: Identifiable, Equatable, Sendable {
    var id: Int64 { tick }
    var tick: Int64
    var thought: Thought
    var shape: DreamShape
    var source: DreamSource?
    /// The memories it touched, by kind; "faded" when a memory has since been let go.
    var kinds: [String]
    var motifs: [DreamMotif]
}

// MARK: The keeper

/// Decides when Phren dreams, asks its imagination, records the dream through the store and plays
/// it on the body. Lives with the store; nothing here writes creature state except through
/// `Store.imagine`.
@MainActor
@Observable
final class DreamKeeper {
    /// Test mode only: the body is shown asleep and the dreamer treats it as asleep.
    static let testSleepArgument = "-PhrenTestSleep"
    static let testSleep = TestMode.isOn && ProcessInfo.processInfo.arguments.contains(testSleepArgument)

    /// The owner's switch.
    var enabled: Bool {
        didSet { if !TestMode.isOn { UserDefaults.standard.set(enabled, forKey: "dreams.on") } }
    }
    private(set) var modelLine = ""
    private(set) var modelAvailable = false
    /// A dream is being imagined.
    private(set) var imagining = false
    private(set) var records: [DreamRecord] = []
    /// The last thing that went wrong, for the inspector.
    private(set) var lastProblem: String?

    @ObservationIgnored weak var store: Store?
    @ObservationIgnored private let recordsURL: URL
    @ObservationIgnored private var schedule: DreamSchedule
    @ObservationIgnored private var rng = SystemRandomNumberGenerator()
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var lastObserved: Date?
    @ObservationIgnored private var awaySeen = 0
    @ObservationIgnored private var playing: (cue: DreamCue, start: Date)?
    @ObservationIgnored private var wasPlaying = false
    /// How its pressures ran while the app was open (and dreams on), a sample a minute, for the
    /// mood. In memory only.
    @ObservationIgnored private var trajectory: [Pressures] = []
    @ObservationIgnored private var sampledAt: Date?

    init(directory: URL) {
        recordsURL = directory.appending(path: "dreams.json")
        enabled = UserDefaults.standard.object(forKey: "dreams.on") as? Bool ?? true
        var system = SystemRandomNumberGenerator()
        schedule = DreamSchedule(using: &system)
        if let data = try? Data(contentsOf: recordsURL),
            let decoded = try? JSONDecoder().decode([DreamRecord].self, from: data)
        {
            records = decoded
        }
        refreshStatus()
    }

    func refreshStatus() {
        let s = Imagination.status()
        modelAvailable = s.available
        modelLine = s.line
    }

    /// Starts watching for sleep. The loop holds the keeper weakly.
    func start(_ store: Store) {
        self.store = store
        loop?.cancel()
        loop = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                self?.watch()
            }
        }
    }

    /// Every few seconds: count sleep, and dream when it is due.
    private func watch() {
        let now = Date()
        let seconds = lastObserved.map { now.timeIntervalSince($0) } ?? 0
        lastObserved = now
        guard enabled, !imagining, let store, store.isPresent, !store.isBusy else { return }
        guard let life: Life = store.life else { return }
        sample(life.state.pressures, at: now)
        // Once on opening, after a sleep while you were away: a dream remembered from last night,
        // recorded now (the log never goes back in time).
        if let away = store.awaySleep, away.serial != awaySeen {
            awaySeen = away.serial
            if DreamSchedule.remembers(sleptAway: away.seconds, dreamtSinceReturn: false) {
                imagine(requireSleep: false)
                return
            }
        }
        let asleep = life.state.activity == .sleep || Self.testSleep
        if schedule.observe(asleep: asleep, seconds: seconds) { imagine(requireSleep: true) }
    }

    /// Keeps a sample a minute of how it has been, the last four hours of it.
    private func sample(_ pressures: Pressures, at now: Date) {
        if let last = sampledAt, now.timeIntervalSince(last) < 60 { return }
        sampledAt = now
        trajectory.append(pressures)
        if trajectory.count > 240 { trajectory.removeFirst(trajectory.count - 240) }
    }

    /// Test mode only: dream now, whatever the schedule says.
    func dreamNow() {
        guard TestMode.isOn else { return }
        imagine(requireSleep: false)
    }

    /// Asks the model (off the main thread), falls back to the rules, validates, records.
    private func imagine(requireSleep: Bool) {
        guard let store, let life = store.life, !imagining else { return }
        let context = DreamContext.make(life, records: records, trajectory: trajectory, using: &rng)
        let offered = context.offered
        guard !offered.isEmpty else { return }
        imagining = true
        Task {
            let proposed = await Task.detached(priority: .utility) {
                await Imagination.propose(context)
            }.value
            self.finish(proposed, offered: offered, mood: context.mood, requireSleep: requireSleep)
        }
    }

    private func finish(_ proposed: DreamProposal?, offered: [DreamMemory], mood: DreamMood, requireSleep: Bool) {
        defer { imagining = false }
        guard let store, let life = store.life else { return }
        if requireSleep && !(life.state.activity == .sleep || Self.testSleep) { return }
        let existing = Set(life.state.memories.map(\.id))
        // The model's dream, bent toward what happened today (tone, a fitting memory), then checked.
        let steered = proposed.map { mood.steer($0, offered: offered, using: &rng) }
        var dream = steered.flatMap { DreamCheck.validate($0, offered: offered, existing: existing) }
        if proposed != nil && dream == nil { lastProblem = "The model's dream named no real memory; dreamt by rules." }
        if dream == nil, let ruled = RuleDreamer.dream(from: offered, mood: mood, using: &rng) {
            dream = DreamCheck.validate(ruled, offered: offered, existing: existing)
        }
        guard let dream else { return }
        guard let logged = store.imagine(dream.thought) else {
            lastProblem = "A dream could not be recorded: \(store.lastError ?? "busy")."
            return
        }
        schedule.dreamt(nextInterval: Double.random(in: DreamSchedule.minInterval...DreamSchedule.maxInterval, using: &rng))
        let t = dream.thought
        Imagination.log.log(
            "dream recorded tick=\(logged.tick, privacy: .public) source=\(dream.source.rawValue, privacy: .public) refs=\(t.memoryRefs.map(String.init).joined(separator: ","), privacy: .public) tone=\(t.tone, privacy: .public) glyph=\(t.glyph ?? "-", privacy: .public) shape=\(dream.shape.rawValue, privacy: .public)")
        records.append(DreamRecord(tick: logged.tick, refs: t.memoryRefs, shape: dream.shape, source: dream.source))
        if records.count > 500 { records.removeFirst(records.count - 500) }
        saveRecords()
        play(DreamEntry.make(tick: logged.tick, thought: t, record: records.last, state: life.state))
    }

    private func saveRecords() {
        do {
            let data = try JSONEncoder().encode(records)
            try data.write(to: recordsURL, options: [.atomic, .completeFileProtection])
        } catch {
            lastProblem = "Could not keep the dream journal: \(error)"
        }
    }

    // MARK: Journal

    /// Every dream in the log, newest first, with its shape where the journal kept it.
    func entries(_ life: Life, limit: Int = 40) -> [DreamEntry] {
        var out: [DreamEntry] = []
        for e in life.log.reversed() {
            guard case .imagined(let t) = e.event else { continue }
            let record = records.last { $0.tick == e.tick && $0.refs == t.memoryRefs }
            out.append(DreamEntry.make(tick: e.tick, thought: t, record: record, state: life.state))
            if out.count >= limit { break }
        }
        return out
    }

    // MARK: Watching a dream

    /// Plays a dream on the body from the start.
    func play(_ entry: DreamEntry) {
        var h = Fnv1a()
        h.add(UInt64(bitPattern: entry.tick))
        for id in entry.thought.memoryRefs { h.add(UInt64(bitPattern: id)) }
        let cue = DreamCue(motifs: entry.motifs.isEmpty ? [.cluster] : entry.motifs, shape: entry.shape,
                           tone: entry.thought.tone, clock: 0, seed: UInt32(truncatingIfNeeded: h.value))
        playing = (cue, Date())
    }

    var isPlaying: Bool { playing != nil }

    /// Each frame, from the creature view: lays the dream playing now over the body's latest
    /// thought, pushes the camera in while it plays, and returns the state the body should show
    /// (in test mode, asleep). View only.
    func show(at now: Date, life: Life, on body: BodyModel) -> CreatureState {
        if let p = playing {
            var cue = p.cue
            cue.clock = now.timeIntervalSince(p.start)
            if cue.isOver {
                playing = nil
            } else {
                var thought = body.thought ?? ThoughtCue(memoryRefs: [], tone: cue.tone, tick: life.state.tick)
                thought.dream = cue
                body.thought = thought
                body.framing = Float(0.5 * cue.level)
                wasPlaying = true
            }
        }
        if playing == nil && wasPlaying {
            wasPlaying = false
            body.thought?.dream = nil
            body.framing = 0
        }
        guard Self.testSleep else { return life.state }
        var s = life.state
        s.activity = .sleep
        return s
    }
}

extension DreamEntry {
    static func make(tick: Int64, thought: Thought, record: DreamRecord?, state: CreatureState) -> DreamEntry {
        let memories = thought.memoryRefs.map { state.memory(id: $0) }
        let motifs = memories.map { $0.map { DreamMotif($0.kind) } ?? .cluster }
        let kinds = memories.map { $0.map { DreamWords.kind($0.kind) } ?? "faded" }
        // Without a kept shape (an exported file, say), one that suits what it dreamt.
        var shape = record?.shape
        if shape == nil {
            let lead = motifs.first ?? .cluster
            var g = SplitMix(state: UInt64(bitPattern: tick))
            shape = RuleDreamer.shape(for: lead, tone: thought.tone, using: &g)
        }
        return DreamEntry(tick: tick, thought: thought, shape: shape ?? .drifting, source: record?.source,
                          kinds: kinds, motifs: motifs)
    }
}
