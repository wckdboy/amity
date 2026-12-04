import XCTest

/// The app on hardware, in test mode.
@MainActor
final class PhrenUITests: PhrenUITestCase {
    func testHatchWithoutCamera() {
        launch(reset: true, hatch: false)
        XCTAssertTrue(app.staticTexts["phren.hatch.prompt"].waitForExistence(timeout: 20), "hatch screen")
        XCTAssertFalse(app.buttons["Open the camera"].exists, "test mode must not offer the camera")
        app.buttons["phren.hatch.now"].tap()
        waitForCreature()
        XCTAssertFalse(app.staticTexts["phren.hatch.prompt"].exists)
        record("hatch", probe().description)
    }

    func testPokeStrokeHold() {
        launch(reset: true, hatch: true)
        waitForCreature()
        XCTAssertTrue(poke(), "poke was not recorded")
        XCTAssertTrue(stroke(), "stroke was not recorded")
        XCTAssertTrue(hold(), "hold was not recorded")
        record("touches", probe().description)
    }

    /// Two quick taps beside it are praise. Asserts on XCTest's `doubleTap()`; also records two
    /// separate taps, which XCTest can only deliver about half a second apart (outside the 0.4 s
    /// praise window), to show whether each tap reaches the touch reader.
    func testDoubleTapBesideItIsPraise() {
        launch(reset: true, hatch: true)
        waitForCreature()
        var notes: [String] = []
        var praised = false
        for _ in 0..<3 where !praised {
            let taps = count("bgtaps"), before = count("praise")
            emptyPoint().doubleTap()
            let p = waitForProbe(timeout: 3) { count("praise", in: $0) > before }
            praised = count("praise", in: p) > before
            notes.append("doubleTap(): bgtaps +\(count("bgtaps", in: p) - taps), praise +\(count("praise", in: p) - before)")
            pause(1.5)
        }
        let taps = count("bgtaps"), before = count("praise")
        let point = emptyPoint()
        let t0 = Date()
        point.tap()
        let gap = Date().timeIntervalSince(t0)
        point.tap()
        let p = waitForProbe(timeout: 3) { count("praise", in: $0) > before }
        notes.append(String(format: "two taps %.0f ms apart: bgtaps +%d, praise +%d",
                            gap * 1000, count("bgtaps", in: p) - taps, count("praise", in: p) - before))
        record("praise", notes.joined(separator: "; "))
        XCTAssertTrue(praised, "a double tap beside it was not recorded as praise")
        XCTAssertEqual(count("pokes"), 0, "a tap beside it must not poke it")
    }

    func testInspectorSectionsAndReplay() {
        launch(reset: true, hatch: true)
        waitForCreature()
        _ = poke()
        openInspector()
        // In the order the inspector lists them; the search only scrolls down.
        for section in ["Now", "Inner weather", "Senses", "Growing up", "Its world", "Identity"] {
            XCTAssertTrue(findInInspector(section), "inspector section \(section)")
        }
        XCTAssertTrue(replayIsIdentical(), "replay from birth was not identical")
    }

    func testBackgroundAndForeground() {
        launch(reset: true, hatch: true)
        waitForCreature()
        let before = probe()
        XCUIDevice.shared.press(.home)
        pause(4)
        XCTAssertNotEqual(app.state, .runningForeground)
        app.activate()
        waitForCreature()
        let after = waitForProbe(timeout: 10) { count("began", in: $0) > count("began", in: before) }
        XCTAssertGreaterThan(count("ended", in: after), count("ended", in: before), "session end logged")
        XCTAssertGreaterThan(count("began", in: after), count("began", in: before), "session begin logged")
        XCTAssertGreaterThan(count("events", in: after), count("events", in: before), "log grew")
        record("background", "before=\(before["events"] ?? "?") after=\(after["events"] ?? "?")")
    }

    func testSoakSixtySeconds() {
        launch(reset: true, hatch: true)
        waitForCreature()
        let start = probe()
        let end = Date().addingTimeInterval(60)
        var i = 0
        while Date() < end {
            switch i % 4 {
            case 0: _ = poke()
            case 1: _ = stroke()
            case 2: _ = hold()
            default: emptyPoint().tap()
            }
            i += 1
            pause(3)
        }
        XCTAssertEqual(app.state, .runningForeground, "app is still running")
        XCTAssertTrue(creature.exists)
        let p = probe()
        XCTAssertGreaterThan(count("events", in: p), count("events", in: start))
        record("soak", "gestures=\(i) \(p.description)")
    }

    func testRelaunchLoadsTheTestCreature() {
        launch(reset: true, hatch: true)
        waitForCreature()
        XCTAssertTrue(poke())
        let before = count("events")
        // Leaving saves at once.
        XCUIDevice.shared.press(.home)
        pause(4)
        app.terminate()
        launch(reset: false, hatch: false)
        waitForCreature()
        XCTAssertFalse(app.staticTexts["phren.hatch.prompt"].exists, "the test creature should load, not hatch")
        let p = waitForProbe(timeout: 10) { count("events", in: $0) >= before + 2 }
        XCTAssertGreaterThanOrEqual(count("events", in: p), before + 2, "saved log plus leaving and coming back")
        XCTAssertGreaterThanOrEqual(count("pokes", in: p), 1)
        openInspector()
        XCTAssertTrue(replayIsIdentical(), "replay after relaunch was not identical")
        record("relaunch", "before=\(before) after=\(p["events"] ?? "?")")
    }
}
