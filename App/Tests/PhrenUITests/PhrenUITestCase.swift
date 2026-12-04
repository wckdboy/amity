import XCTest

/// Shared helpers. Every launch passes `-PhrenTestMode`: the app uses `PhrenTest/`, never the
/// owner's creature, starts no senses and asks for no permissions.
@MainActor
class PhrenUITestCase: XCTestCase {
    private(set) var app = XCUIApplication()

    @discardableResult
    func launch(reset: Bool, hatch: Bool, extra: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-PhrenTestMode"] + (reset ? ["-PhrenTestReset"] : []) + (hatch ? ["-PhrenTestHatch"] : [])
            + extra
        app.launch()
        return app
    }

    var creature: XCUIElement { app.descendants(matching: .any)["phren.creature"] }

    func waitForCreature(_ file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(creature.waitForExistence(timeout: 20), "creature screen did not appear", file: file, line: line)
        _ = waitForProbe(timeout: 10) { $0["frames"].flatMap(Int.init).map { $0 > 0 } ?? false }
    }

    /// The test-mode probe: `key=value` pairs from the creature's accessibility value.
    func probe() -> [String: String] {
        guard creature.exists, let value = creature.value as? String else { return [:] }
        var out: [String: String] = [:]
        for pair in value.split(separator: ";") {
            let kv = pair.split(separator: "=", maxSplits: 1)
            if kv.count == 2 { out[String(kv[0])] = String(kv[1]) }
        }
        return out
    }

    func count(_ key: String, in p: [String: String]? = nil) -> Int { Int((p ?? probe())[key] ?? "") ?? -1 }

    /// Polls the probe until `condition` holds or the timeout passes.
    func waitForProbe(timeout: TimeInterval, _ condition: ([String: String]) -> Bool) -> [String: String] {
        let end = Date().addingTimeInterval(timeout)
        var p = probe()
        while !condition(p) && Date() < end {
            RunLoop.current.run(until: Date().addingTimeInterval(0.4))
            p = probe()
        }
        return p
    }

    func pause(_ seconds: TimeInterval) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }

    /// Where the bell is on screen now.
    func bodyPoint() -> (x: Double, y: Double)? {
        guard let s = probe()["body"] else { return nil }
        let xy = s.split(separator: ",").compactMap { Double($0) }
        guard xy.count == 2, (0.05...0.95).contains(xy[0]), (0.05...0.95).contains(xy[1]) else { return nil }
        return (xy[0], xy[1])
    }

    func point(_ x: Double, _ y: Double) -> XCUICoordinate {
        app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y))
    }

    /// A point well away from the body, for taps "beside it" and the inspector.
    func emptyPoint() -> XCUICoordinate {
        let b = bodyPoint() ?? (0.5, 0.5)
        return point(b.x < 0.5 ? 0.88 : 0.12, b.y < 0.5 ? 0.88 : 0.12)
    }

    /// Does `gesture` at the body until the probe's `key` count rises, a few tries at most (the
    /// body drifts, so a gesture can miss it).
    @discardableResult
    func touchBody(_ key: String, tries: Int = 5, _ gesture: (XCUICoordinate) -> Void) -> Bool {
        let before = count(key)
        for _ in 0..<tries {
            guard let b = bodyPoint() else { pause(1); continue }
            gesture(point(b.x, b.y))
            let p = waitForProbe(timeout: 3) { count(key, in: $0) > before }
            if count(key, in: p) > before { return true }
            pause(1)  // Keep misses apart, so two of them never read as a double tap.
        }
        return false
    }

    func poke() -> Bool { touchBody("pokes") { $0.tap() } }
    func hold() -> Bool { touchBody("holds") { $0.press(forDuration: 1.2) } }
    func stroke() -> Bool {
        touchBody("strokes") { start in
            let end = start.withOffset(CGVector(dx: 90, dy: 20))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.05)
        }
    }

    func openInspector() {
        for _ in 0..<3 {
            emptyPoint().press(forDuration: 2.0)
            if app.navigationBars["Inspector"].waitForExistence(timeout: 4) { return }
        }
        XCTFail("inspector did not open")
    }

    /// Scrolls the inspector until a section header (or any text) with this label is visible.
    func findInInspector(_ label: String) -> Bool {
        let query = app.staticTexts.matching(NSPredicate(format: "label ==[c] %@", label))
        for _ in 0..<20 {
            if query.firstMatch.exists && query.firstMatch.isHittable { return true }
            app.collectionViews.firstMatch.swipeUp(velocity: .slow)
        }
        return query.firstMatch.exists
    }

    func replayIsIdentical() -> Bool {
        let button = app.buttons["Replay from birth and compare"]
        for _ in 0..<20 where !(button.exists && button.isHittable) {
            app.collectionViews.firstMatch.swipeUp(velocity: .slow)
        }
        guard button.exists else { return false }
        button.tap()
        return app.staticTexts["Identical."].waitForExistence(timeout: 30)
    }

    func record(_ name: String, _ text: String) {
        print("PHREN-RESULT \(name): \(text)")
        let a = XCTAttachment(string: text)
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }
}
