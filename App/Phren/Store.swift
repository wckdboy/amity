import Foundation
import Observation
import PhrenCore
import SwiftUI
import UIKit

/// Owns the one Phren: loads and saves its file, lets time pass while the app is open,
/// and turns what happens in the app into events.
///
/// Every event goes through one serial queue. While a catch-up (or any batch) runs off the main
/// thread, new events wait in the queue and are applied to its result, so nothing recorded is
/// ever lost or overwritten, and `life` is only ever replaced by a state that contains it.
@MainActor
@Observable
final class Store {
    private(set) var life: Life?
    private(set) var loaded = false
    private(set) var catchingUp = false
    private(set) var lastError: String?
    /// Set when a creature file exists but could not be read and could not be set aside.
    /// While set, hatching and saving are blocked so the original file is never replaced.
    private(set) var recoveryProblem: String?
    /// How long it slept while you were away, measured during the last catch-up. `serial` goes
    /// up with each catch-up, so the dreamer sees each return once.
    private(set) var awaySleep: (seconds: Int64, serial: Int)?
    /// Its dreams (DreamKeeper.swift).
    let dreams: DreamKeeper

    private var present = false
    private var clock: Task<Void, Never>?
    private var pending: [(Event, Int64)] = []
    private var draining = false
    /// The UTC offset the creature will have once queued events are applied.
    private var knownOffset: Int32?
    private var dirty = false
    private var lastSave = Date.distantPast
    /// Keeps the app running briefly after it is backgrounded, until leaving is recorded and saved.
    private var leavingTask: UIBackgroundTaskIdentifier = .invalid

    /// `Application Support/Phren/phren.creature.json`; in test mode, `PhrenTest/` instead.
    let fileURL: URL

    init() {
        let base = URL.applicationSupportDirectory
        if TestMode.wantsReset {
            do { try TestMode.removeTestData(base: base) } catch { TestMode.log.error("reset failed: \(error)") }
        }
        fileURL = TestMode.creatureFile(testMode: TestMode.isOn, base: base)
        try? FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        dreams = DreamKeeper(directory: fileURL.deletingLastPathComponent())
        load()
        dreams.start(self)
    }

    /// The person is here: a session is open.
    var isPresent: Bool { present }
    /// Events are being applied off the main thread (a catch-up).
    var isBusy: Bool { draining }

    var canHatch: Bool { loaded && life == nil && recoveryProblem == nil }

    // MARK: Time

    private func now() -> Int64 {
        guard let life else { return 0 }
        return Int64(Date().timeIntervalSince1970) - life.moment.unixTime
    }

    func phaseChanged(_ phase: ScenePhase) {
        switch phase {
        case .active:
            // Test mode hatches once the scene is in front, as a hatch from the screen would.
            if TestMode.wantsHatch && canHatch { hatch(from: TestMode.fixedMoment()) }
            begin()
        case .background: end()
        default: break
        }
    }

    private func begin() {
        guard life != nil, !present else { return }
        present = true
        let offset = Int32(TimeZone.current.secondsFromGMT())
        if offset != knownOffset {
            enqueue(.clock(utcOffsetSeconds: offset))
            knownOffset = offset
        }
        enqueue(.sessionBegan)
        startClock()
    }

    private func end() {
        guard present else { return }
        present = false
        clock?.cancel()
        clock = nil
        if leavingTask == .invalid {
            leavingTask = UIApplication.shared.beginBackgroundTask(withName: "Phren leaving") { [weak self] in
                self?.finishLeaving()
            }
        }
        enqueue(.sessionEnded)
    }

    private func finishLeaving() {
        guard leavingTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(leavingTask)
        leavingTask = .invalid
    }

    private func startClock() {
        clock?.cancel()
        clock = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, self.present, !self.draining else { continue }
                // Read the time before mutating `life`: `now()` reads `life`, and reading it inside
                // the mutating call is an overlapping access that aborts at runtime.
                let tick = self.now()
                self.life?.advance(to: tick)
                if self.dirty && Date().timeIntervalSince(self.lastSave) > 30 { self.save() }
            }
        }
    }

    // MARK: Events

    func hatch(from moment: Moment) {
        guard canHatch else { return }
        life = Life.hatch(from: moment)
        knownOffset = moment.utcOffsetSeconds
        present = true
        dirty = true
        save()
        startClock()
    }

    func touch(_ kind: Touch.Kind, strength: Double) {
        enqueue(.touch(Touch(kind, strength: strength)))
    }

    func praise() {
        enqueue(.praise)
    }

    /// Something the phone sensed, already reduced to a derived signal. Only recorded while the
    /// person is here: senses run only while the app is open.
    func sense(_ sense: Sense) {
        // Only what it can perceive now: a cell feels little, and creatures under RulesV1 sense
        // nothing. Refused senses would only be dropped by the core anyway.
        guard present, sense.isValid, let life, life.perceives(sense.channel, at: now()) else { return }
        enqueue(.sensed(sense))
    }

    /// Records a dream (already validated by `DreamCheck`) through the serial event queue, now.
    /// Returns the logged event, or nil if it was refused or a catch-up is running; then nothing
    /// was recorded and the dreamer can try again later.
    func imagine(_ thought: Thought) -> LoggedEvent? {
        guard let before = life, !draining, pending.isEmpty else { return nil }
        let count = before.log.count
        enqueue(.imagined(thought))
        guard let after = life, after.log.count == count + 1, let last = after.log.last,
            case .imagined(let recorded) = last.event, recorded == thought
        else { return nil }
        return last
    }

    /// Moves the creature to a newer rule version. The owner's choice (spec, contract rule 9);
    /// the migration is logged, so its history shows when its nature changed.
    func migrate(toRules version: Int) {
        guard let life, version > life.effectiveRuleVersion else { return }
        enqueue(.migrated(toRules: version))
    }

    private func enqueue(_ event: Event) {
        guard life != nil else { return }
        pending.append((event, now()))
        drain()
    }

    /// Applies queued events in order. Small batches apply right away; a batch that may need a
    /// long catch-up (a session beginning) runs off the main thread, and anything queued meanwhile
    /// is applied to its result afterwards.
    private func drain() {
        guard !draining, var current = life, !pending.isEmpty else { return }
        let batch = pending
        pending.removeAll()

        let needsCatchUp = batch.contains {
            if case .sessionBegan = $0.0 { return true } else { return false }
        }
        guard needsCatchUp else {
            apply(batch, to: &current)
            commit(current)
            return
        }

        draining = true
        catchingUp = true
        let start = current
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                var copy = start
                // Watch the time away pass, for a dream remembered from it; where the life ends
                // up is the same (`AwaySleep.measure`).
                let slept = AwaySleep.measure(&copy, until: batch[0].1)
                let errors = Self.apply(batch, to: &copy)
                return (copy, errors, slept)
            }.value
            self.draining = false
            self.catchingUp = false
            if let error = result.1.first { self.lastError = error }
            self.awaySleep = (result.2, (self.awaySleep?.serial ?? 0) + 1)
            self.commit(result.0)
            // Events that arrived during the catch-up.
            self.drain()
        }
    }

    private func apply(_ batch: [(Event, Int64)], to life: inout Life) {
        if let error = Self.apply(batch, to: &life).first { lastError = error }
    }

    nonisolated private static func apply(_ batch: [(Event, Int64)], to life: inout Life) -> [String] {
        var errors: [String] = []
        for (event, tick) in batch {
            do {
                try life.record(event, at: tick)
            } catch {
                errors.append("\(error)")
            }
        }
        return errors
    }

    private func commit(_ updated: Life) {
        life = updated
        dirty = true
        // While open, saves are throttled; leaving is saved at once.
        save(ifIdle: present)
        if !present && !draining && pending.isEmpty { finishLeaving() }
    }

    // MARK: Files

    private func load() {
        defer { loaded = true }
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path) else { return }  // A first launch: hatch.
        do {
            let data = try Data(contentsOf: fileURL)
            let loadedLife = try CreatureFile.decode(data).life()
            life = loadedLife
            knownOffset = loadedLife.state.utcOffsetSeconds
        } catch {
            // Never replace a creature we failed to read. Set it aside; if even that fails,
            // block hatching and saving until it is dealt with.
            lastError = "Could not read the creature file: \(error)"
            let keep = fileURL.deletingLastPathComponent()
                .appending(path: "unreadable-\(Int(Date().timeIntervalSince1970)).json")
            do {
                try fm.moveItem(at: fileURL, to: keep)
                lastError! += " It was kept as \(keep.lastPathComponent)."
            } catch {
                recoveryProblem =
                    "Your Phren's file exists but could not be read, and could not be set aside: \(error). "
                    + "Nothing will be written until it is recovered."
            }
        }
    }

    /// Saves now. With `ifIdle`, only saves when nothing changed for 30 seconds or more since
    /// the last save, to keep live writes light.
    func save(ifIdle: Bool = false) {
        guard let life, recoveryProblem == nil else { return }
        if ifIdle && Date().timeIntervalSince(lastSave) < 30 { return }
        do {
            let data = try CreatureFile(life).encoded()
            try data.write(to: fileURL, options: [.atomic, .completeFileProtection])
            dirty = false
            lastSave = Date()
        } catch {
            lastError = "Could not save: \(error)"
        }
    }

    // MARK: Inspector

    func verifyReplay() -> Bool? {
        try? life?.verifyReplay()
    }
}
