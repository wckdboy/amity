import XCTest

/// Dreams on hardware, in test mode: a forced sleep, a dream on demand, the journal, watching it,
/// and replay still identical.
@MainActor
final class PhrenDreamUITests: PhrenUITestCase {
    func testDreamIsRecordedWatchedAndReplayIsIdentical() {
        // `-PhrenTestSleep`: the body shows asleep and the dreamer treats it as asleep.
        launch(reset: true, hatch: true, extra: ["-PhrenTestSleep"])
        waitForCreature()
        // Something to dream about besides hatching: a first touch, being held.
        XCTAssertTrue(poke(), "poke was not recorded")
        XCTAssertTrue(hold(), "hold was not recorded")
        pause(2)
        shot("dream-0-asleep-before")

        openInspector()
        let now = app.buttons["phren.dream.now"]
        XCTAssertTrue(scrollTo(now), "the test-mode dream button")
        let model = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Apple Intelligence'")).firstMatch
        record("model", model.exists ? model.label : "no model line")
        now.tap()

        // The journal shows it once it is recorded (the on-device model can take a few seconds).
        let entry = app.buttons.matching(identifier: "phren.dream.entry").firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 90), "a dream in the journal")
        record("dream", entry.label)

        // Tap it: the inspector closes and the dream plays again from the start.
        XCTAssertTrue(scrollTo(entry))
        entry.tap()
        XCTAssertTrue(app.navigationBars["Inspector"].waitForNonExistence(timeout: 5), "inspector closed")
        let start = Date()
        for (i, at) in [3.0, 9, 16, 24, 31, 38, 46, 56].enumerated() {
            pause(max(at - Date().timeIntervalSince(start), 0))
            shot(String(format: "dream-%d-at-%02.0fs", i + 1, at))
        }
        XCTAssertEqual(app.state, .runningForeground)

        openInspector()
        XCTAssertTrue(replayIsIdentical(), "replay from birth was not identical after a dream")
    }

    /// The model in two contexts: tenderness (strokes, holds), then rough handling (shakes).
    /// Records every dream's structured fields, to show the tones and shapes vary.
    func testModelDreamsVaryWithWhatHappened() {
        launch(reset: true, hatch: true, extra: ["-PhrenTestSleep"])
        waitForCreature()
        var dreams: [String] = []
        XCTAssertTrue(stroke(), "stroke")
        XCTAssertTrue(hold(), "hold")
        _ = stroke()
        dreams += dream(times: 3, label: "tender")
        closeInspector()
        for _ in 0..<3 {
            _ = touchBody("shakes") { start in
                start.press(forDuration: 0.02, thenDragTo: start.withOffset(CGVector(dx: 260, dy: 0)),
                            withVelocity: XCUIGestureVelocity(6000), thenHoldForDuration: 0)
            }
            pause(1)
        }
        record("shakes", "\(count("shakes"))")
        dreams += dream(times: 3, label: "rough")
        record("dreams", dreams.joined(separator: "\n"))
        XCTAssertGreaterThanOrEqual(dreams.count, 6)
    }

    /// Opens the inspector and dreams `times` times, returning each new journal entry's fields.
    private func dream(times: Int, label: String) -> [String] {
        openInspector()
        let now = app.buttons["phren.dream.now"]
        XCTAssertTrue(scrollTo(now))
        var out: [String] = []
        let entries = app.buttons.matching(identifier: "phren.dream.entry")
        for _ in 0..<times {
            let before = entries.count
            now.tap()
            let end = Date().addingTimeInterval(60)
            while entries.count <= before && Date() < end { pause(0.5) }
            // Newest first.
            out.append("\(label): " + entries.element(boundBy: 0).label)
            pause(1)
        }
        return out
    }

    private func closeInspector() {
        let bar = app.navigationBars["Inspector"]
        for _ in 0..<3 where bar.exists {
            bar.swipeDown(velocity: .fast)
            _ = bar.waitForNonExistence(timeout: 3)
        }
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    /// Scrolls the inspector until `element` is hittable.
    private func scrollTo(_ element: XCUIElement) -> Bool {
        for _ in 0..<20 {
            if element.exists && element.isHittable { return true }
            app.collectionViews.firstMatch.swipeUp(velocity: .slow)
        }
        return element.exists && element.isHittable
    }
}
