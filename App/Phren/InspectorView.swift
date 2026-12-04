import PhrenCore
import SwiftUI

/// For the builder: see its inner life, check the determinism contract, export its file.
struct InspectorView: View {
    @Environment(Store.self) private var store
    @Environment(SensorHub.self) private var senses
    @Environment(Expressive.self) private var expressive
    @State private var replay: String?
    @State private var confirmingMigration = false
    @State private var forecast: Aliveness.Report?
    @State private var forecasting = false

    var body: some View {
        NavigationStack {
            if let life = store.life {
                List {
                    let s = life.state
                    Section("Now") {
                        row("Age", age(s.tick))
                        row("Doing", s.activity.rawValue + (s.hibernating ? " (hibernating)" : ""))
                        row("You are here", s.userPresent ? "yes" : "no")
                        row("Local night", s.isNight ? "yes" : "no")
                    }
                    Section("Inner weather") {
                        bar("arousal", s.pressures.arousal)
                        bar("valence", s.pressures.valence)
                        bar("curiosity", s.pressures.curiosity)
                        bar("fatigue", s.pressures.fatigue)
                        bar("unease", s.pressures.unease)
                        bar("warmth", s.pressures.warmth)
                    }
                    Section("Wants") {
                        bar("rest", s.wants.rest)
                        bar("closeness", s.wants.closeness)
                        bar("novelty", s.wants.novelty)
                        bar("play", s.wants.play)
                        bar("solitude", s.wants.solitude)
                        bar("making", s.wants.making)
                    }
                    Section("Bond") {
                        bar("trust", s.bond.trust)
                        bar("familiarity", s.bond.familiarity)
                        row("Time together", age(s.bond.secondsTogether))
                    }
                    Section("Habits") {
                        ForEach(Array(Activity.allCases.enumerated()), id: \.offset) { i, a in
                            row(a.rawValue, String(format: "%+.2f", s.habits[i]))
                        }
                    }
                    Section("Firsts") {
                        ForEach(s.firsts, id: \.self) { first in Text(first.rawValue) }
                    }
                    Section("Memories (\(s.memories.count))") {
                        ForEach(s.memories.sorted { $0.salience > $1.salience }.prefix(25)) { m in
                            row("\(m.kind)", String(format: "%.2f%@", m.salience, m.pinned ? " pinned" : ""))
                        }
                    }
                    DreamSection(life: life)
                    expressionSection
                    Section {
                        ForEach(Sense.Channel.allCases, id: \.self) { channel in
                            senseRow(channel)
                        }
                    } header: {
                        Text("Senses")
                    } footer: {
                        Text(
                            "Only while Phren is open and in front. Each sense is reduced on this phone "
                                + "to a word and a level; no sound, picture or location is kept.")
                    }
                    Section("Aliveness: a day alone, from now") {
                        if let f = forecast {
                            row("Activities", "\(f.distinctActivities) kinds, \(f.episodes) episodes")
                            row("Repetition", String(format: "%.2f", f.repetition))
                            row("Flickers", "\(f.flickers)")
                            row("Largest step", String(format: "%.3f", f.largestStep))
                            row("Traces made", f.tracesPerDayAlone.map { String(format: "%.0f", $0) } ?? "–")
                        }
                        Button(forecasting ? "Living it on a copy…" : "Forecast") {
                            forecasting = true
                            Task {
                                forecast = await Self.forecastDayAlone(life)
                                forecasting = false
                            }
                        }
                        .disabled(forecasting)
                    }
                    if let growth = life.state.growth {
                        Section("Growing up") {
                            row("Phase", "\(growth.phase)")
                            row("Maturity", String(format: "%.2f", growth.maturity))
                            bar("energy", growth.energy)
                        }
                    }
                    if let world = life.state.world {
                        Section("Its world") {
                            bar("light", world.light)
                            bar("water clarity", world.water.clarity)
                            bar("nutrients", world.water.nutrients)
                            bar("season", world.season)
                            if world.winter > 0.01 { bar("winter", world.winter) }
                            row("Flora", String(format: "%.2f", world.patches.reduce(0) { $0 + $1.biomass }))
                        }
                    }
                    Section("Identity") {
                        row(
                            "Rules",
                            life.effectiveRuleVersion == life.ruleVersion
                                ? "v\(life.ruleVersion)"
                                : "v\(life.effectiveRuleVersion) (born under v\(life.ruleVersion))")
                        if life.effectiveRuleVersion < Rules.current {
                            Button("Move to rules v\(Rules.current): senses, growth, its world") {
                                confirmingMigration = true
                            }
                            .confirmationDialog(
                                "This changes its nature from now on, and the change is kept in its history. It can't be undone.",
                                isPresented: $confirmingMigration, titleVisibility: .visible
                            ) {
                                Button("Move to v\(Rules.current)") { store.migrate(toRules: Rules.current) }
                            }
                        }
                        row("Genome derivation", "v\(life.derivationVersion)")
                        row("Events", "\(life.log.count)")
                        row("Fingerprint", Fingerprint.hex(life.fingerprint))
                        Button("Replay from birth and compare") {
                            replay = switch store.verifyReplay() {
                            case .some(true): "Identical."
                            case .some(false): "MISMATCH: the determinism contract is broken."
                            case .none: "Replay failed."
                            }
                        }
                        if let replay { Text(replay).font(.footnote) }
                        ShareLink("Export creature file", item: store.fileURL)
                    }
                    if let error = store.lastError {
                        Section("Last error") { Text(error).font(.footnote) }
                    }
                }
                .navigationTitle("Inspector")
                .navigationBarTitleDisplayMode(.inline)
            }
        }
        .onAppear {
            store.save()
            // The front camera rests while you look in here.
            senses.setCameraPaused(true)
        }
        .onDisappear { senses.setCameraPaused(false) }
    }

    /// Its body language now, and the switches for what it does with it.
    private var expressionSection: some View {
        Section {
            row("Feeling", expressive.feelings.isEmpty ? "–" : expressive.feelings)
            row("Beat", expressive.beat)
            row("Face", expressive.face)
            row("The phone", expressive.phone)
            if !expressive.reaction.isEmpty { row("Last reaction", expressive.reaction) }
            Toggle("Haptics", isOn: Binding(get: { expressive.hapticsOn }, set: { expressive.hapticsOn = $0 }))
            Toggle("Voice", isOn: Binding(get: { expressive.voiceOn }, set: { expressive.voiceOn = $0 }))
            Toggle("Face tracking", isOn: Binding(get: { senses.faceTracking }, set: { senses.setFaceTracking($0) }))
        } header: {
            Text("Expression")
        } footer: {
            Text(
                "Live while it is on screen, never kept. Face tracking uses the TrueDepth camera "
                    + "for where you look and your expression; off, the front camera only notices "
                    + "whether someone is there. The voice is very quiet and follows the silent switch.")
        }
    }

    private func senseRow(_ channel: Sense.Channel) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Toggle(
                channel.rawValue,
                isOn: Binding(get: { senses.isEnabled(channel) }, set: { senses.setEnabled(channel, $0) }))
            Text(senseLine(channel))
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
            if let leaves = SensorHub.leavesDevice(channel) {
                Text("Leaves this phone: \(leaves).")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
    }

    private func senseLine(_ channel: Sense.Channel) -> String {
        let heard = senses.last[channel].map { "\($0.kind) \(String(format: "%.2f", $0.level))" } ?? "nothing yet"
        let state: String = switch senses.status[channel] ?? .off {
        case .off: "off"
        case .starting: "starting"
        case .on: "on"
        case .unavailable: "not on this phone"
        case .notAllowed: "not allowed"
        case .paused: "resting"
        }
        return "\(heard) · \(state)"
    }

    /// Lives one day alone on a copy. The copy is thrown away; nothing reaches the real creature.
    nonisolated private static func forecastDayAlone(_ life: Life) async -> Aliveness.Report {
        await Task.detached(priority: .userInitiated) {
            var copy = life
            if copy.state.userPresent { _ = try? copy.record(.sessionEnded, at: copy.state.tick) }
            return Aliveness.observe(copy, for: 86_400)
        }.value
    }

    private func row(_ label: String, _ value: String) -> some View {
        LabeledContent(label) { Text(value).monospacedDigit() }
    }

    private func bar(_ label: String, _ value: Double) -> some View {
        LabeledContent(label) {
            ProgressView(value: min(max(value, 0), 1)).frame(width: 140)
        }
    }

    private func age(_ seconds: Int64) -> String {
        let d = seconds / 86_400
        let h = (seconds % 86_400) / 3600
        let m = (seconds % 3600) / 60
        return d > 0 ? "\(d)d \(h)h" : h > 0 ? "\(h)h \(m)m" : "\(m)m \(seconds % 60)s"
    }
}
