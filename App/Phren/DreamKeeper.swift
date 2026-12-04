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
    @Guide(description: "How the dream feels, from -1 (troubled) to 1 (warm)", .range(-1.0...1.0))
    var tone: Double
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
        symbol for it and how it moves. Use only memory ids from the list. Strong memories and firsts \
        come back more often, but a quiet one can surface too. Scares can make troubled dreams; \
        closeness makes warm ones.
        """

    /// The context the model sees: real memories as data, and how it fell asleep.
    static func prompt(_ offered: [DreamMemory], now: Int64, pressures p: Pressures) -> String {
        var lines = ["Memories (id: kind, how long ago, strength):"]
        for m in offered {
            let kept = m.pinned ? ", kept" : ""
            lines.append(String(format: "%lld: %@, %@ ago, %.2f%@", m.id, DreamWords.kind(m.kind),
                                DreamWords.ago(now - m.tick), m.salience, kept))
        }
        lines.append(String(format: "Asleep feeling: valence %.2f, unease %.2f, warmth %.2f.",
                            p.valence, p.unease, p.warmth))
        return lines.joined(separator: "\n")
    }

    /// Asks the on-device model for a dream. Nil when the model isn't available or fails; the
    /// caller falls back to the rule-based dreamer. Runs wherever it is called; call it off main.
    static func propose(_ offered: [DreamMemory], now: Int64, pressures: Pressures) async -> DreamProposal? {
        guard !offered.isEmpty, SystemLanguageModel.default.availability == .available else { return nil }
        do {
            let session = LanguageModelSession(model: .default, instructions: instructions)
            let response = try await session.respond(
                to: prompt(offered, now: now, pressures: pressures), generating: DreamDraft.self,
                options: GenerationOptions(temperature: 0.9, maximumResponseTokens: 160))
            let d = response.content
            return DreamProposal(
                memoryRefs: d.memoryIDs.map(Int64.init), tone: d.tone, glyph: d.glyph, shape: d.shape.shape,
                source: .model)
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
        guard enabled, let store, let life = store.life, store.isPresent, !store.isBusy, !imagining else { return }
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

    /// Test mode only: dream now, whatever the schedule says.
    func dreamNow() {
        guard TestMode.isOn else { return }
        imagine(requireSleep: false)
    }

    /// Asks the model (off the main thread), falls back to the rules, validates, records.
    private func imagine(requireSleep: Bool) {
        guard let store, let life = store.life, !imagining else { return }
        let offered = DreamMemory.offered(from: life.state)
        guard !offered.isEmpty else { return }
        imagining = true
        let tick = life.state.tick, pressures = life.state.pressures
        Task {
            let proposed = await Task.detached(priority: .utility) {
                await Imagination.propose(offered, now: tick, pressures: pressures)
            }.value
            self.finish(proposed, offered: offered, requireSleep: requireSleep)
        }
    }

    private func finish(_ proposed: DreamProposal?, offered: [DreamMemory], requireSleep: Bool) {
        defer { imagining = false }
        guard let store, let life = store.life else { return }
        if requireSleep && !(life.state.activity == .sleep || Self.testSleep) { return }
        let existing = Set(life.state.memories.map(\.id))
        var dream = proposed.flatMap { DreamCheck.validate($0, offered: offered, existing: existing) }
        if proposed != nil && dream == nil { lastProblem = "The model's dream named no real memory; dreamt by rules." }
        if dream == nil, let ruled = RuleDreamer.dream(from: offered, using: &rng) {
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
