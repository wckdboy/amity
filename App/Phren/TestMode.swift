import Foundation
import Observation
import PhrenCore
import os

/// On-device test mode, for the UI and performance tests in `App/Tests`.
///
/// Off unless the app is launched with `-PhrenTestMode` (or is hosting XCTest). In test mode the
/// creature lives in `Application Support/PhrenTest/`, never in `Application Support/Phren/`, so
/// the owner's creature is never read or written. No sense starts, so nothing asks for permission,
/// and nothing is written to the app's user defaults. Voice and haptics are off.
enum TestMode {
    static let argument = "-PhrenTestMode"
    /// Hatch at launch, from the time and a fixed palette, if no test creature exists yet.
    static let hatchArgument = "-PhrenTestHatch"
    /// Delete the test directory (and only it) at launch.
    static let resetArgument = "-PhrenTestReset"

    static let realDirectoryName = "Phren"
    static let testDirectoryName = "PhrenTest"
    static let fileName = "phren.creature.json"

    static let isOn = enabled(
        arguments: ProcessInfo.processInfo.arguments, environment: ProcessInfo.processInfo.environment)
    static let wantsHatch = isOn && ProcessInfo.processInfo.arguments.contains(hatchArgument)
    static let wantsReset = isOn && ProcessInfo.processInfo.arguments.contains(resetArgument)

    static let log = Logger(subsystem: "sh.amity.phren", category: "TestMode")

    /// Test mode needs the explicit argument. As a guard, the app also counts as under test when it
    /// hosts XCTest, so a hosted unit test can never touch the owner's creature.
    static func enabled(arguments: [String], environment: [String: String]) -> Bool {
        arguments.contains(argument) || environment["XCTestConfigurationFilePath"] != nil
    }

    /// The directory the creature file lives in, under `base` (Application Support).
    static func directory(testMode: Bool, base: URL) -> URL {
        base.appending(path: testMode ? testDirectoryName : realDirectoryName, directoryHint: .isDirectory)
    }

    /// The creature file. In test mode this can only ever be inside `PhrenTest/`.
    static func creatureFile(testMode: Bool, base: URL) -> URL {
        let url = directory(testMode: testMode, base: base).appending(path: fileName)
        if testMode {
            let real = directory(testMode: false, base: base).appending(path: fileName)
            precondition(
                url.deletingLastPathComponent().lastPathComponent == testDirectoryName
                    && url.standardizedFileURL.path != real.standardizedFileURL.path,
                "Test mode resolved to the real creature file")
        }
        return url
    }

    /// Deletes `PhrenTest/` under `base`, and nothing else.
    static func removeTestData(base: URL) throws {
        let dir = directory(testMode: true, base: base)
        precondition(dir.lastPathComponent == testDirectoryName)
        precondition(dir.standardizedFileURL.path != directory(testMode: false, base: base).standardizedFileURL.path)
        guard FileManager.default.fileExists(atPath: dir.path) else { return }
        try FileManager.default.removeItem(at: dir)
    }

    /// A hatching moment without the camera: now, with a fixed palette.
    static func fixedMoment(now: Date = Date()) -> Moment {
        Moment(
            unixTime: Int64(now.timeIntervalSince1970),
            utcOffsetSeconds: Int32(TimeZone.current.secondsFromGMT()),
            palette: [
                .init(hue: 0.52, saturation: 0.6, brightness: 0.7, weight: 0.6),
                .init(hue: 0.78, saturation: 0.5, brightness: 0.6, weight: 0.3),
            ],
            brightness: 0.5)
    }

    static func thermalName(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: "nominal"
        case .fair: "fair"
        case .serious: "serious"
        case .critical: "critical"
        @unknown default: "unknown"
        }
    }
}

/// What test mode shows the UI tests, as the creature's accessibility value: a list of
/// `key=value` pairs separated by `;`. Only written in test mode.
@MainActor
@Observable
final class TestProbe {
    static let shared = TestProbe()
    private(set) var text = ""
    /// Short taps beside the body that the touch reader saw (test diagnostics).
    @ObservationIgnored var backgroundTaps = 0

    func set(_ fields: [(String, String)]) {
        let joined = fields.map { "\($0.0)=\($0.1)" }.joined(separator: ";")
        if joined != text { text = joined }
    }
}

/// Frame-to-frame intervals, for frame rate and frame time on hardware. Thread-safe.
final class FrameClock: @unchecked Sendable {
    private let lock = NSLock()
    private var last: Double?
    private var intervals: [Double] = []
    private var write = 0
    private let capacity: Int

    init(capacity: Int = 1200) { self.capacity = capacity }

    func presented(at time: Double) {
        guard time > 0 else { return }
        lock.lock()
        defer { lock.unlock() }
        if let last, time > last {
            let ms = (time - last) * 1000
            if intervals.count < capacity { intervals.append(ms) } else { intervals[write] = ms }
            write = (write + 1) % capacity
        }
        last = time
    }

    func snapshot() -> [Double] {
        lock.lock()
        defer { lock.unlock() }
        return intervals
    }

    /// Frame-time statistics over intervals in milliseconds, against a refresh budget.
    struct Summary: Equatable {
        var frames: Int
        var fps: Double
        var median: Double
        var p95: Double
        var p99: Double
        /// Refreshes missed: an interval of k budgets missed k - 1 of them.
        var dropped: Int
    }

    static func summarize(_ intervals: [Double], budget: Double = 1000.0 / 120) -> Summary {
        guard !intervals.isEmpty else { return Summary(frames: 0, fps: 0, median: 0, p95: 0, p99: 0, dropped: 0) }
        let s = intervals.sorted()
        func pct(_ p: Double) -> Double { s[min(Int(Double(s.count) * p), s.count - 1)] }
        let total = intervals.reduce(0, +)
        let dropped = intervals.reduce(0) { $0 + max(Int(($1 / budget).rounded()) - 1, 0) }
        return Summary(
            frames: intervals.count, fps: total > 0 ? Double(intervals.count) * 1000 / total : 0,
            median: pct(0.5), p95: pct(0.95), p99: pct(0.99), dropped: dropped)
    }
}
