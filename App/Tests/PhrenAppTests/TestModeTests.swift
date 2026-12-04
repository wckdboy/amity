import Foundation
import Testing

/// Test mode must never resolve to, or delete, the owner's creature.
@Suite("Test mode isolation")
struct TestModeTests {
    let base = URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "phren-\(UUID().uuidString)")

    @Test func realFileIsWhereItAlwaysWas() {
        let real = TestMode.creatureFile(testMode: false, base: base)
        #expect(real.path == base.appending(path: "Phren/phren.creature.json").path)
    }

    @Test func testModeNeverResolvesToTheRealFile() {
        for b in [base, URL.applicationSupportDirectory, URL(fileURLWithPath: "/"), base.appending(path: "Phren")] {
            let test = TestMode.creatureFile(testMode: true, base: b)
            let real = TestMode.creatureFile(testMode: false, base: b)
            #expect(test.standardizedFileURL.path != real.standardizedFileURL.path)
            #expect(test.deletingLastPathComponent().lastPathComponent == "PhrenTest")
            #expect(!test.pathComponents.dropLast().contains("Phren") || b.pathComponents.contains("Phren"))
        }
    }

    @Test func resetDeletesOnlyTheTestDirectory() throws {
        let fm = FileManager.default
        let real = TestMode.creatureFile(testMode: false, base: base)
        let test = TestMode.creatureFile(testMode: true, base: base)
        for url in [real, test] {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("{}".utf8).write(to: url)
        }
        defer { try? fm.removeItem(at: base) }
        try TestMode.removeTestData(base: base)
        #expect(fm.fileExists(atPath: real.path))
        #expect(try Data(contentsOf: real) == Data("{}".utf8))
        #expect(!fm.fileExists(atPath: test.deletingLastPathComponent().path))
        try TestMode.removeTestData(base: base)  // Nothing left to delete: fine.
        #expect(fm.fileExists(atPath: real.path))
    }

    @Test func onlyTheExplicitArgumentTurnsItOn() {
        #expect(!TestMode.enabled(arguments: ["Phren"], environment: [:]))
        #expect(!TestMode.enabled(arguments: ["Phren", "-PhrenTestHatch", "-PhrenTestReset"], environment: [:]))
        #expect(TestMode.enabled(arguments: ["Phren", "-PhrenTestMode"], environment: [:]))
        // Hosting XCTest also counts, so a hosted unit test cannot reach the real creature.
        #expect(TestMode.enabled(arguments: ["Phren"], environment: ["XCTestConfigurationFilePath": "/x"]))
    }

    @Test func fixedMomentHasAPaletteAndIsValid() {
        let m = TestMode.fixedMoment(now: Date(timeIntervalSince1970: 1_800_000_000))
        #expect(m.unixTime == 1_800_000_000)
        #expect(m.palette.count == 2)
        #expect(m.palette.allSatisfy { (0...1).contains($0.hue) && (0...1).contains($0.weight) })
    }

    @Test func frameSummary() {
        let budget = 1000.0 / 120
        let s = FrameClock.summarize(Array(repeating: budget, count: 99) + [3 * budget])
        #expect(s.frames == 100)
        #expect(s.dropped == 2)
        #expect(abs(s.median - budget) < 1e-9)
        #expect(abs(s.p99 - 3 * budget) < 1e-9)
        #expect(abs(s.fps - 100 * 1000 / (102 * budget)) < 1e-6)
        #expect(FrameClock.summarize([]).frames == 0)
    }
}
