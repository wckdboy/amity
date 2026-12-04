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

    /// A sensed world laid over `script`: the room, a face, music while it is stroked, a loud
    /// sound, a walk, rain, a new place, a fall, a pocket, charging at night, a storm while alone,
    /// and what the person did while away.
    static func sensedScript(firstMemoryID: Int64) -> [(Int64, Event)] {
        let senses: [(Int64, Event)] = [
            (10, .sensed(Sense(.light, "room", level: 0.55))),
            (20, .sensed(Sense(.presence, "face", level: 0.8))),
            (80, .sensed(Sense(.sound, "music", level: 0.4))),
            (300, .sensed(Sense(.sound, "dog", level: 0.9))),
            (310, .sensed(Sense(.sound, "quiet", level: 0.05))),
            (1000, .sensed(Sense(.motion, "walking", level: 0.5))),
            (1100, .sensed(Sense(.weather, "rain", level: 0.4))),
            (1200, .sensed(Sense(.place, "new", level: 0.9))),
            (1500, .sensed(Sense(.handling, "dropped", level: 0.8))),
            (1700, .sensed(Sense(.proximity, "near"))),
            (4 * hour, .sensed(Sense(.weather, "storm", level: 0.5))),
            (8 * hour + 5, .sensed(Sense(.activity, "walked", level: 0.4))),
            (8 * hour + 20, .sensed(Sense(.handling, "rocked", level: 0.6))),
            (8 * hour + 30, .sensed(Sense(.light, "dark", level: 0.02))),
            (8 * hour + 40, .sensed(Sense(.power, "charging", level: 0.3))),
            (2 * day + 280, .sensed(Sense(.sound, "music", level: 0.5))),
            (2 * day + 290, .sensed(Sense(.sound, "laughter", level: 0.5))),
            (8 * day + 1300, .sensed(Sense(.place, "home", level: 0.1))),
        ]
        return (script(firstMemoryID: firstMemoryID) + senses).enumerated()
            .sorted { $0.element.0 != $1.element.0 ? $0.element.0 < $1.element.0 : $0.offset < $1.offset }
            .map(\.element)
    }

    /// The scripted life with senses, born under RulesV2.
    static func liveSensing(_ moment: Moment = dusk, end: Int64 = 9 * day) throws -> Life {
        var life = Life.hatch(from: moment, rules: RulesV2.self)
        let first = life.state.memories[0].id
        for (tick, event) in sensedScript(firstMemoryID: first) {
            try life.record(event, at: tick)
        }
        life.advance(to: end)
        return life
    }

    /// The RulesV1 scripted life up to day 3, then migrated to RulesV2 and living on with senses.
    /// Like the app, it only sends senses once the creature's rules perceive them.
    static func liveMigrated(end: Int64 = 9 * day) throws -> Life {
        var life = Life.hatch(from: dusk, rules: RulesV1.self)
        let first = life.state.memories[0].id
        let migrationTick = 3 * day
        for (tick, event) in sensedScript(firstMemoryID: first) {
            if tick >= migrationTick && life.effectiveRuleVersion == 1 {
                try life.migrate(toRules: 2, at: migrationTick)
            }
            if case .sensed = event, life.effectiveRuleVersion < 2 { continue }
            try life.record(event, at: tick)
        }
        life.advance(to: end)
        return life
    }

    /// Hatches under rule version `version` (tests parameterized over versions).
    static func hatch(_ moment: Moment = dusk, version: Int) throws -> Life {
        Life.hatch(from: moment, rules: try Rules.forVersion(version))
    }

    /// The scripted life, recorded live and advanced to `end`. Lives under RulesV1 unless told
    /// otherwise: the RulesV1 golden test pins this life.
    static func live(
        _ moment: Moment = dusk, end: Int64 = 9 * day, rules: any LifeRules.Type = RulesV1.self
    ) throws -> Life {
        var life = Life.hatch(from: moment, rules: rules)
        let first = life.state.memories[0].id
        for (tick, event) in script(firstMemoryID: first) {
            try life.record(event, at: tick)
        }
        life.advance(to: end)
        return life
    }
}
