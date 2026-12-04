import Foundation
import Observation
import PhrenCore
import SwiftUI

/// Owns the one Phren: loads and saves its file, lets time pass while the app is open,
/// and turns what happens in the app into events.
@MainActor
@Observable
final class Store {
    private(set) var life: Life?
    private(set) var loaded = false
    private(set) var catchingUp = false
    private(set) var lastError: String?

    private var present = false
    private var clock: Task<Void, Never>?
    private var dirty = false
    private var lastSave = Date.distantPast

    let fileURL: URL = {
        let dir = URL.applicationSupportDirectory.appending(path: "Phren", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appending(path: "phren.creature.json")
    }()

    init() {
        load()
    }

    // MARK: Time

    private func now() -> Int64 {
        guard let life else { return 0 }
        return Int64(Date().timeIntervalSince1970) - life.moment.unixTime
    }

    func phaseChanged(_ phase: ScenePhase) {
        switch phase {
        case .active: begin()
        case .background: end()
        default: break
        }
    }

    private func begin() {
        guard let life, !present else { return }
        present = true
        catchingUp = true
        let tick = now()
        let offset = Int32(TimeZone.current.secondsFromGMT())
        // Catching up on days away can take a moment; do it off the main thread.
        Task {
            let result: Result<Life, any Error> = await Task.detached(priority: .userInitiated) {
                var copy = life
                do {
                    if offset != copy.state.utcOffsetSeconds {
                        try copy.record(.clock(utcOffsetSeconds: offset), at: tick)
                    }
                    try copy.record(.sessionBegan, at: tick)
                    return .success(copy)
                } catch {
                    return .failure(error)
                }
            }.value
            switch result {
            case .success(let caughtUp): self.life = caughtUp
            case .failure(let error): self.lastError = "\(error)"
            }
            self.catchingUp = false
            self.dirty = true
            self.startClock()
        }
    }

    private func end() {
        guard present else { return }
        present = false
        clock?.cancel()
        clock = nil
        record(.sessionEnded)
        save()
    }

    private func startClock() {
        clock?.cancel()
        clock = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, self.present, !self.catchingUp else { continue }
                let tick = self.now()
                self.life?.advance(to: tick)
                if self.dirty && Date().timeIntervalSince(self.lastSave) > 30 { self.save() }
            }
        }
    }

    // MARK: Events

    func hatch(from moment: Moment) {
        guard life == nil else { return }
        life = Life.hatch(from: moment)
        present = true
        dirty = true
        save()
        startClock()
    }

    func touch(_ kind: Touch.Kind, strength: Double) {
        record(.touch(Touch(kind, strength: strength)))
    }

    func praise() {
        record(.praise)
    }

    private func record(_ event: Event) {
        guard life != nil, !catchingUp else { return }
        do {
            try life?.record(event, at: now())
            dirty = true
        } catch {
            lastError = "\(error)"
        }
    }

    // MARK: Files

    private func load() {
        defer { loaded = true }
        guard let data = try? Data(contentsOf: fileURL) else { return }
        do {
            life = try CreatureFile.decode(data).life()
        } catch {
            // Never overwrite a creature we failed to read: set it aside and say so.
            lastError = "Could not read the creature file: \(error)"
            let keep = fileURL.deletingLastPathComponent()
                .appending(path: "unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: fileURL, to: keep)
        }
    }

    func save() {
        guard let life else { return }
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
