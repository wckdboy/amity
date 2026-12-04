import XCTest

/// Into the room, on the phone: the app in test mode (`-PhrenTestRoom` enters the room three
/// seconds after launch), the back camera looking at whatever room the phone is in. Records frame
/// statistics in the room and screenshots of what the camera saw with Phren in it.
@MainActor
final class PhrenRoomTests: PhrenUITestCase {
    func testIntoTheRoom() throws {
        continueAfterFailure = true
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        addUIInterruptionMonitor(withDescription: "camera permission") { alert in
            for label in ["Allow", "OK", "Erlauben", "Zulassen"] where alert.buttons[label].exists {
                alert.buttons[label].tap()
                return true
            }
            return false
        }
        launch(reset: true, hatch: true, extra: ["-PhrenTestRoom", "-PhrenTestAdult"])
        continueAfterFailure = true
        waitForCreature()
        // A camera prompt, if this install has never been allowed the camera.
        pause(4)
        for label in ["Allow", "OK", "Erlauben", "Zulassen"] where springboard.buttons[label].exists {
            springboard.buttons[label].tap()
        }

        let entered = waitForProbe(timeout: 30) { $0["room"] == "inside" }
        attach("entered", entered)
        shot("1-entered")
        XCTAssertEqual(entered["room"], "inside", "did not get into the room")
        guard entered["room"] == "inside" else { return }

        // Out in the room: let it settle, then look at it a few times.
        pause(5)
        shot("2-room-5s")
        if let b = bodyPoint() { point(b.x, b.y).tap() }
        pause(1.2)
        shot("3-poked")
        pause(9)
        shot("4-room-15s")
        // Frame statistics over the last ~10 s, all in the room.
        let stats = probe()
        attach("room-stats", stats)
        let fps = Double(stats["fps"] ?? "") ?? 0
        XCTAssertGreaterThanOrEqual(fps, 50, "AR frame rate below 50 fps")

        // Home: a long press on the pool's surface; it swims back and the water refills.
        point(0.5, 0.12).press(forDuration: 1.3)
        let home = waitForProbe(timeout: 15) { $0["room"] == "off" }
        attach("home", home)
        shot("5-home")
        XCTAssertEqual(home["room"], "off", "did not come home")
    }

    private func shot(_ name: String) {
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private func attach(_ name: String, _ probe: [String: String]) {
        let text = probe.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "\n")
        let a = XCTAttachment(string: text)
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }
}
