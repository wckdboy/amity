import PhrenCore
import SwiftUI

/// For the builder: see its inner life, check the determinism contract, export its file.
struct InspectorView: View {
    @Environment(Store.self) private var store
    @State private var replay: String?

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
                    Section("Identity") {
                        row("Rules", "v\(life.ruleVersion)")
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
        .onAppear { store.save() }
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
