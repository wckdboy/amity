import CoreLocation
import CryptoKit
import Foundation
import PhrenCore

/// Where the phone is, as `home`, `familiar` or `new`. Level is novelty.
///
/// The coarse location is cut to a cell of about a kilometre, and the cell is hashed with a salt
/// made on this phone. Only salted hashes and visit counts are kept, in the app's own file (never
/// in the creature's file or log). The coordinate itself is dropped at once.
@MainActor
final class PlaceSource: SenseSource {
    let channels: [Sense.Channel] = [.place]
    private var active = false

    func start(_ channels: Set<Sense.Channel>, hub: SensorHub) async {
        active = true
        guard await hub.location.authorize() else {
            if active { hub.report(.place, .notAllowed) }
            return
        }
        guard active else { return }
        hub.report(.place, .on)
        guard let coordinate = await hub.location.current(), active else { return }
        var book = PlaceBook.load()
        let sense = book.visit(PlaceBook.cell(coordinate), at: Date())
        book.save()
        hub.receive(sense)
    }

    func stop() { active = false }
}

/// Visit counts per salted cell hash. Lives in Application Support, protected, apart from the creature.
struct PlaceBook: Codable {
    struct Visits: Codable {
        var count: Int
        var last: Date
    }

    var salt: Data
    var places: [String: Visits]

    /// A new visit only counts after this long away from the same cell.
    static let revisit: TimeInterval = 3 * 3600

    static let fileURL: URL = {
        let dir = URL.applicationSupportDirectory.appending(path: "Phren", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appending(path: "senses-places.json")
    }()

    static func load() -> PlaceBook {
        if let data = try? Data(contentsOf: fileURL), let book = try? JSONDecoder().decode(PlaceBook.self, from: data) {
            return book
        }
        // 32 bytes from the system's secure random source, made once per install.
        let salt = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        return PlaceBook(salt: salt, places: [:])
    }

    func save() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        try? data.write(to: Self.fileURL, options: [.atomic, .completeFileProtection])
    }

    /// A cell of about 1 km: latitude in steps of 0.009°, longitude in steps that keep about the
    /// same width at this latitude.
    static func cell(_ c: CLLocationCoordinate2D) -> String {
        let step = 0.009
        let row = Int((c.latitude / step).rounded(.down))
        let width = step / max(cos(c.latitude * .pi / 180), 0.01)
        let column = Int((c.longitude / width).rounded(.down))
        return "\(row):\(column)"
    }

    func hash(_ cell: String) -> String {
        let digest = SHA256.hash(data: salt + Data(cell.utf8))
        return digest.prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    /// Records being in `cell` now and says what kind of place it is.
    mutating func visit(_ cell: String, at now: Date) -> Sense {
        let key = hash(cell)
        var visits = places[key] ?? Visits(count: 0, last: .distantPast)
        if now.timeIntervalSince(visits.last) >= Self.revisit { visits.count += 1 }
        visits.last = now
        places[key] = visits
        let most = places.values.map(\.count).max() ?? 0
        let kind =
            visits.count >= 3 && visits.count == most ? "home"
            : visits.count >= 3 ? "familiar"
            : "new"
        return Sense(.place, kind, level: 1 / Double(visits.count))
    }
}
