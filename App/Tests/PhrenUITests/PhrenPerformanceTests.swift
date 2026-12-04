import XCTest

/// Frame rate, CPU, memory and heat on hardware, in test mode (no senses, no voice, no haptics).
@MainActor
final class PhrenPerformanceTests: PhrenUITestCase {
    /// 20 s of the creature screen per iteration.
    func testCreatureScreenTwentySeconds() {
        launch(reset: true, hatch: true)
        waitForCreature()
        pause(3)
        let options = XCTMeasureOptions()
        options.iterationCount = 3
        let metrics: [any XCTMetric] = [
            XCTOSSignpostMetric(subsystem: "sh.amity.phren", category: "Frame", name: "Frame"),
            XCTCPUMetric(application: app),
            XCTMemoryMetric(application: app),
            XCTClockMetric(),
        ]
        var lines: [String] = []
        measure(metrics: metrics, options: options) {
            pause(20)
            lines.append(probe().description)
        }
        record("frames", lines.joined(separator: "\n"))
    }

    /// Three minutes with a touch every 10 s; thermal state before and after.
    func testThreeMinuteThermal() {
        launch(reset: true, hatch: true)
        waitForCreature()
        let start = probe()
        let end = Date().addingTimeInterval(180)
        var samples: [String] = []
        while Date() < end {
            pause(10)
            _ = poke()
            let p = probe()
            samples.append("\(p["thermal"] ?? "?") fps=\(p["fps"] ?? "?") p95=\(p["p95"] ?? "?") gpu50=\(p["gpu50"] ?? "?")")
        }
        let finish = probe()
        XCTAssertEqual(app.state, .runningForeground)
        record("thermal", "start=\(start["thermal"] ?? "?") end=\(finish["thermal"] ?? "?")\n" + samples.joined(separator: "\n"))
    }
}
