@testable import PhrenCore

/// Shared fixtures: a fixed hatching moment and a scripted life that touches every mechanism.
enum Scenario {
    static let dusk = Moment(
        unixTime: 1_796_400_000,  // 2026-12-04, around dusk in Copenhagen
        utcOffsetSeconds: 3600,
        palette: [
            .init(hue: 0.07, saturation: 0.72, brightness: 0.81, weight: 0.46),
            .init(hue: 0.62, saturation: 0.40, brightness: 0.35, weight: 0.31),
            .init(hue: 0.95, saturation: 0.30, brightness: 0.55, weight: 0.12),
        ],
        brightness: 0.48,
        loudness: 0.22
    )

    static let quietRoom = Moment(
        unixTime: 1_796_440_000,
        utcOffsetSeconds: 3600,
        palette: [.init(hue: 0.0, saturation: 0.02, brightness: 0.1, weight: 0.9)],
        brightness: 0.08,
        loudness: 0.03
    )

    static let hour: Int64 = 3600
    static let day: Int64 = 86_400

    /// Events across about nine days: play, rough handling and repair, a short absence,
    /// a long absence with hibernation, travel, a thought.
    static func script(firstMemoryID: Int64) -> [(Int64, Event)] {
        [
            (30, .touch(Touch(.poke, strength: 0.4))),
            (90, .touch(Touch(.stroke, strength: 0.6))),
            (95, .touch(Touch(.stroke, strength: 0.7))),
            (400, .touch(Touch(.hold, strength: 0.5))),
            (900, .praise),
            (1800, .sessionEnded),
            (8 * hour, .sessionBegan),
            (8 * hour + 60, .touch(Touch(.shake, strength: 0.9))),
            (8 * hour + 600, .touch(Touch(.stroke, strength: 0.5))),
            (8 * hour + 660, .imagined(Thought(memoryRefs: [firstMemoryID], tone: 0.4, glyph: "◌"))),
            (9 * hour, .sessionEnded),
            (2 * day, .sessionBegan),
            (2 * day + 300, .touch(Touch(.stroke, strength: 0.9))),
            (2 * day + 1200, .sessionEnded),
            (2 * day + 1300, .clock(utcOffsetSeconds: -18_000)),
            (8 * day + 1234, .sessionBegan),
            (8 * day + 1500, .touch(Touch(.hold, strength: 0.6))),
            (8 * day + 2400, .sessionEnded),
        ]
    }

    /// The scripted life, recorded live and advanced to `end`.
    static func live(_ moment: Moment = dusk, end: Int64 = 9 * day) throws -> Life {
        var life = Life.hatch(from: moment)
        let first = life.state.memories[0].id
        for (tick, event) in script(firstMemoryID: first) {
            try life.record(event, at: tick)
        }
        life.advance(to: end)
        return life
    }
}
