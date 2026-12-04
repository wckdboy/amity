import PhrenCore
import SwiftUI

/// The inspector's dreams: the switch, whether Apple Intelligence is here, and a nearly invisible
/// journal. Each dream shows as its glyph, when, and the memories it touched by kind; tapping one
/// closes the inspector and plays it again on the body.
struct DreamSection: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let life: Life

    private var keeper: DreamKeeper { store.dreams }

    var body: some View {
        let entries: [DreamEntry] = keeper.entries(life, limit: 40)
        Section {
            controls(keeper)
            ForEach(entries) { entry in journalRow(entry, keeper: keeper) }
            if let problem = keeper.lastProblem {
                Text(problem).font(.caption2).foregroundStyle(.secondary)
            }
        } header: {
            Text("Dreams (\(entries.count))")
        } footer: {
            Text("While it sleeps it dreams of what it remembers, on this phone only. Tap one to watch it again.")
        }
        .onAppear { keeper.refreshStatus() }
    }

    @ViewBuilder
    private func controls(_ keeper: DreamKeeper) -> some View {
        Toggle("Dreams", isOn: Binding(get: { keeper.enabled }, set: { keeper.enabled = $0 }))
        Text(keeper.modelLine)
            .font(.caption)
            .foregroundStyle(.secondary)
        if TestMode.isOn {
            Button(keeper.imagining ? "Dreaming…" : "Dream now (test)") { keeper.dreamNow() }
                .disabled(keeper.imagining)
                .accessibilityIdentifier("phren.dream.now")
        }
    }

    private func journalRow(_ entry: DreamEntry, keeper: DreamKeeper) -> some View {
        Button {
            keeper.play(entry)
            dismiss()
        } label: {
            row(entry)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("phren.dream.entry")
        .accessibilityLabel(Self.describe(entry))
    }

    private func row(_ entry: DreamEntry) -> some View {
        HStack(spacing: 12) {
            Text(entry.thought.glyph ?? "·")
                .font(.title3)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.kinds.joined(separator: " · "))
                    .font(.footnote)
                Text(when(entry.tick) + (entry.source == .model ? " · imagined" : ""))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }

    private func when(_ tick: Int64) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(life.moment.unixTime + tick))
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    /// The structured fields, for VoiceOver and the UI tests.
    static func describe(_ e: DreamEntry) -> String {
        let refs = e.thought.memoryRefs.map(String.init).joined(separator: ",")
        let tone = String(format: "%.2f", e.thought.tone)
        return "dream tick=\(e.tick) source=\(e.source?.rawValue ?? "unknown") refs=\(refs) tone=\(tone) "
            + "glyph=\(e.thought.glyph ?? "-") shape=\(e.shape.rawValue) kinds=\(e.kinds.joined(separator: ","))"
    }
}
