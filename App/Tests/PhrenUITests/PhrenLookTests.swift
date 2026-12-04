import XCTest

/// The pool on the phone, in test mode with the adult form: screenshots for checking the look
/// against the harness renders (the owner's reference look).
@MainActor
final class PhrenLookTests: PhrenUITestCase {
    func testLookScreenshots() {
        launch(reset: true, hatch: true, extra: ["-PhrenTestAdult"])
        waitForCreature()
        for (i, wait) in [6.0, 6.0, 6.0].enumerated() {
            pause(wait)
            let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            a.name = "look-\(i + 1)"
            a.lifetime = .keepAlways
            add(a)
        }
        let p = probe()
        let text = p.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: "\n")
        let a = XCTAttachment(string: text)
        a.name = "look-stats"
        a.lifetime = .keepAlways
        add(a)
        XCTAssertGreaterThanOrEqual(Double(p["fps"] ?? "") ?? 0, 100, "pool frame rate below 100 fps")
    }
}
