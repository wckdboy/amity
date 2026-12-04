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

    /// Where the bell's centre is now, even partly off screen; nil before the probe has a frame or
    /// while the bell is behind the camera (the probe reports `-1,-1` then).
    func bodyCentre() -> (x: Double, y: Double)? {
        guard let s = probe()["body"] else { return nil }
        let xy = s.split(separator: ",").compactMap { Double($0) }
        guard xy.count == 2, xy.allSatisfy({ $0.isFinite && $0 > -0.5 && $0 < 1.5 }) else { return nil }
        return (xy[0], xy[1])
    }

    /// Where "beside it" may be: clear of the pool's surface (the strip at 0.06...0.18 from the
    /// top, where a press goes into the room) and of the screen's edges.
    static let besideSpots: [(x: Double, y: Double)] = [0.15, 0.5, 0.85].flatMap { x in
        [0.3, 0.45, 0.6, 0.75, 0.85].map { y in (x: x, y: y) }
    }

    /// The spot beside it farthest from the body, in screen points (the screen is taller than it is
    /// wide). Looks twice, a moment apart, and also keeps clear of where the body is heading. The
    /// probe trails the body by up to a quarter of a second, so reads it fresh on every call.
    func emptySpot() -> (x: Double, y: Double) {
        let first = bodyCentre()
        pause(0.3)
        guard let now = bodyCentre() else { return (0.15, 0.75) }
        let was = first ?? now
        let ahead = (x: now.x + 2 * (now.x - was.x), y: now.y + 2 * (now.y - was.y))
        let size = app.frame.size
        let w = size.width > 0 ? Double(size.width) : 1, h = size.height > 0 ? Double(size.height) : 2
        func distance(_ a: (x: Double, y: Double), _ b: (x: Double, y: Double)) -> Double {
            let dx = (a.x - b.x) * w, dy = (a.y - b.y) * h
            return (dx * dx + dy * dy).squareRoot()
        }
        let clearance = { (s: (x: Double, y: Double)) in min(distance(s, now), distance(s, ahead)) }
        return Self.besideSpots.max { clearance($0) < clearance($1) } ?? (0.15, 0.75)
    }

    /// A point well away from the body, for taps "beside it" and the inspector.
    func emptyPoint() -> XCUICoordinate {
        let s = emptySpot()
        return point(s.x, s.y)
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

    /// A long, still press beside the body. Each try picks its spot again from where the body is
    /// then, so a body that drifted under the last spot is not pressed again.
    func openInspector() {
        var tries: [String] = []
        for _ in 0..<3 {
            let spot = emptySpot()
            let body = bodyCentre().map { String(format: "%.2f,%.2f", $0.x, $0.y) } ?? "unknown"
            let holds = count("holds")
            point(spot.x, spot.y).press(forDuration: 2.0)
            if app.navigationBars["Inspector"].waitForExistence(timeout: 4) { return }
            tries.append(String(format: "pressed %.2f,%.2f with the body at %@ (holds +%d)",
                                spot.x, spot.y, body, count("holds") - holds))
            pause(1)
        }
        XCTFail("inspector did not open: " + tries.joined(separator: "; "))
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
