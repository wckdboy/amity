import PhrenCore
import simd
import Testing

/// Into the room: the room map, what it wants from the room, and how it swims there.
@Suite("Room space")
struct RoomSpaceTests {
    /// A flat square of surface points every 2 cm, at height `y`, facing up (or sideways).
    static func floor(y: Float, half: Float = 0.5, up: Bool = true) -> (points: [SIMD3<Float>], normals: [SIMD3<Float>]) {
        var points: [SIMD3<Float>] = []
        var x = -half
        while x <= half {
            var z = -half
            while z <= half {
                points.append(SIMD3<Float>(x, y, z))
                z += 0.02
            }
            x += 0.02
        }
        let n = up ? SIMD3<Float>(0, 1, 0) : SIMD3<Float>(1, 0, 0)
        return (points, Array(repeating: n, count: points.count))
    }

    /// A wall: the plane x = `x`, facing -x, from y -1 to 1 and z -1 to 1.
    static func wall(x: Float) -> OccupancyGrid {
        var points: [SIMD3<Float>] = []
        var y: Float = -1
        while y <= 1 {
            var z: Float = -1
            while z <= 1 {
                points.append(SIMD3<Float>(x, y, z))
                z += 0.03
            }
            y += 0.03
        }
        var grid = OccupancyGrid()
        grid.insert(points: points, normals: Array(repeating: SIMD3<Float>(-1, 0, 0), count: points.count))
        return grid
    }

    // MARK: The room map

    @Test func emptyRoomPushesNothing() {
        let grid = OccupancyGrid()
        let push = grid.repulsion(at: .zero, reach: 0.3)
        #expect(push.strength == 0 && push.direction == .zero)
        #expect(grid.surfaceBelow(.zero, drop: 2) == nil)
    }

    @Test func wallPushesAwayAndHarderWhenCloser() {
        let grid = Self.wall(x: 0.5)
        let near = grid.repulsion(at: SIMD3<Float>(0.4, 0, 0), reach: 0.3)
        let nearer = grid.repulsion(at: SIMD3<Float>(0.45, 0, 0), reach: 0.3)
        let far = grid.repulsion(at: SIMD3<Float>(0, 0, 0), reach: 0.3)
        #expect(near.direction.x < -0.95)
        #expect(nearer.strength > near.strength)
        #expect(near.strength > 0)
        #expect(far.strength == 0)
    }

    @Test func clearPointBacksAwayFromAWallTowardThePhone() {
        let grid = Self.wall(x: 0.5)
        let eye = SIMD3<Float>(-1, 0, 0)
        let inside = SIMD3<Float>(0.5, 0, 0)
        let cleared = grid.clear(inside, toward: eye, margin: 0.12)
        #expect(cleared.x < 0.5 - 0.1)
        #expect(grid.isClear(cleared, margin: 0.12))
        // Already clear: unchanged.
        let free = SIMD3<Float>(0, 0, 0)
        #expect(grid.clear(free, toward: eye, margin: 0.12) == free)
    }

    @Test func findsTheTableBelowButNotAWallOrSomethingAbove() {
        var grid = OccupancyGrid()
        let table = Self.floor(y: 0.75)
        grid.insert(points: table.points, normals: table.normals)
        let y = grid.surfaceBelow(SIMD3<Float>(0.1, 1.2, 0.1), drop: 2)
        #expect(y.map { abs($0 - 0.75) < 0.01 } == true)
        // Too far down to reach, or beside the table, or under it: nothing.
        #expect(grid.surfaceBelow(SIMD3<Float>(0, 1.2, 0), drop: 0.2) == nil)
        #expect(grid.surfaceBelow(SIMD3<Float>(2, 1.2, 0), drop: 2) == nil)
        #expect(grid.surfaceBelow(SIMD3<Float>(0, 0.4, 0), drop: 2) == nil)

        var sideways = OccupancyGrid()
        let wall = Self.floor(y: 0.75, up: false)
        sideways.insert(points: wall.points, normals: wall.normals)
        #expect(sideways.surfaceBelow(SIMD3<Float>(0, 1.2, 0), drop: 2) == nil)
    }

    @Test func meshPiecesAreMovedIntoTheWorld() {
        let local = Self.floor(y: 0, half: 0.2)
        var lift = matrix_identity_float4x4
        lift.columns.3 = SIMD4<Float>(3, 0.4, 0, 1)
        let grid = OccupancyGrid.build([MeshPiece(transform: lift, vertices: local.points, normals: local.normals)])
        let y = grid.surfaceBelow(SIMD3<Float>(3, 1, 0), drop: 2)
        #expect(y.map { abs($0 - 0.4) < 0.01 } == true)
        #expect(grid.surfaceBelow(SIMD3<Float>(0, 1, 0), drop: 2) == nil)
    }

    // MARK: What it wants

    @Test func comfortDistanceStaysInRangeAndFollowsTheBond() {
        var r = SplitMix(state: 7)
        func u() -> Float { Float.random(in: 0...1, using: &r) }
        for _ in 0..<2000 {
            let activity = Activity.allCases.randomElement(using: &r)!
            let m = RoomMood(activity: activity, trust: u(), familiarity: u(), curiosity: u(), unease: u(),
                             fatigue: u(), arousal: u(), restWant: u(), startled: u())
            let d = RoomBehaviour.comfortDistance(m)
            #expect(d >= 0.5 && d <= 1.2)
        }
        let stranger = RoomMood(trust: 0.1, curiosity: 0.2)
        let bonded = RoomMood(trust: 0.95, familiarity: 0.9, curiosity: 0.8)
        let startled = RoomMood(trust: 0.95, familiarity: 0.9, curiosity: 0.8, startled: 1)
        #expect(RoomBehaviour.comfortDistance(bonded) < RoomBehaviour.comfortDistance(stranger))
        #expect(RoomBehaviour.comfortDistance(bonded) == 0.5)
        #expect(RoomBehaviour.comfortDistance(startled) == 1.2)
    }

    @Test func followPointKeepsItsDistanceAndComesIntoView() {
        let eye = SIMD3<Float>(0, 1.5, 0)
        let forward = SIMD3<Float>(0, 0, -1)
        let bonded = RoomMood(trust: 0.95, familiarity: 0.9, curiosity: 0.8)
        // Far off to the side: wants to come within its band and toward the middle of the view.
        let far = SIMD3<Float>(3, 1.5, 0)
        let p = RoomBehaviour.followPoint(here: far, eye: eye, forward: forward, mood: bonded, curious: false)
        let band = RoomBehaviour.comfortBand(bonded)
        #expect(band.contains(simd_length(p - eye)) || abs(simd_length(p - eye) - band.upperBound) < 0.06)
        #expect(p.z < -0.1)
        // Inside its band, it doesn't come or go.
        let inBand = eye + SIMD3<Float>(0, 0, -0.55)
        let q = RoomBehaviour.followPoint(here: inBand, eye: eye, forward: forward, mood: bonded, curious: false)
        #expect(abs(simd_length(q - eye) - 0.55) < 0.06)
        // Too close and startled, it backs off.
        let close = eye + SIMD3<Float>(0, 0, -0.3)
        let fled = RoomBehaviour.followPoint(here: close, eye: eye, forward: forward,
                                             mood: RoomMood(startled: 1), curious: false)
        #expect(simd_length(fled - eye) > 0.9)
    }

    @Test func restsWhenTiredWithHysteresisAndWakesForThePhone() {
        let asleep = RoomMood(activity: .sleep)
        let drowsy = RoomMood(fatigue: 0.85, arousal: 0.3, restWant: 0.5)
        let lively = RoomMood(activity: .play, fatigue: 0.2, arousal: 0.8)
        #expect(RoomBehaviour.shouldRest(was: false, mood: asleep, woken: false))
        #expect(RoomBehaviour.shouldRest(was: false, mood: drowsy, woken: false))
        #expect(!RoomBehaviour.shouldRest(was: false, mood: lively, woken: false))
        // Woken by the phone, or startled, it lifts off even asleep.
        #expect(!RoomBehaviour.shouldRest(was: true, mood: asleep, woken: true))
        #expect(!RoomBehaviour.shouldRest(was: true, mood: RoomMood(activity: .sleep, startled: 0.8), woken: false))
        // In between, it keeps doing what it was doing.
        let between = RoomMood(fatigue: 0.9, arousal: 0.5)
        #expect(RoomBehaviour.shouldRest(was: true, mood: between, woken: false))
        #expect(!RoomBehaviour.shouldRest(was: false, mood: between, woken: false))
    }

    @Test func thePhoneWakesItWhenCloseOrClosingFast() {
        #expect(RoomBehaviour.phoneWakes(distance: 0.3, previous: nil, dt: 0.016))
        #expect(!RoomBehaviour.phoneWakes(distance: 0.7, previous: 0.7, dt: 0.016))
        #expect(RoomBehaviour.phoneWakes(distance: 0.7, previous: 0.71, dt: 0.016))
        #expect(!RoomBehaviour.phoneWakes(distance: 1.5, previous: 1.6, dt: 0.016))
    }

    // MARK: How it swims

    /// Runs a swimmer for `seconds` at 60 Hz, pulsing at 1 Hz.
    static func swim(_ swimmer: inout RoomSwimmer, goal: SIMD3<Float>, seconds: Float, resting: Bool = false,
                     grid: OccupancyGrid? = nil, trace: ((RoomSwimmer, Float) -> Void)? = nil) {
        let dt: Float = 1 / 60
        var t: Float = 0
        var last: Float = 0
        while t < seconds {
            t += dt
            let phase = t - t.rounded(.down)
            let contraction: Float = phase < 0.3 ? phase / 0.3 : max(1 - (phase - 0.3) / 0.7, 0)
            var step = RoomSwimmer.Step(goal: goal, stroke: max(contraction - last, 0), resting: resting)
            last = contraction
            if let grid { step.push = grid.repulsion(at: swimmer.position, reach: 0.3) }
            swimmer.step(step, dt: dt)
            trace?(swimmer, t)
        }
    }

    @Test func swimsToItsGoalWithPulsesAndLags() {
        var s = RoomSwimmer()
        let goal = SIMD3<Float>(1, 0, 0)
        var afterOne: Float = 0
        var surges = 0
        var lastSpeed: Float = 0
        var rising = false
        Self.swim(&s, goal: goal, seconds: 20) { swimmer, t in
            if abs(t - 1) < 0.01 { afterOne = swimmer.position.x }
            let speed = simd_length(swimmer.velocity)
            if speed > lastSpeed + 1e-4 { if !rising { surges += 1 }; rising = true } else { rising = false }
            lastSpeed = speed
        }
        // Not a linear lerp: it lags at first, then arrives, moving in surges, one per pulse.
        #expect(afterOne < 0.5)
        #expect(simd_length(s.position - goal) < 0.08)
        #expect(surges >= 8)
    }

    @Test func aWallStopsItShort() {
        let grid = Self.wall(x: 0.5)
        var s = RoomSwimmer()
        var deepest: Float = 0
        Self.swim(&s, goal: SIMD3<Float>(1.5, 0, 0), seconds: 20, grid: grid) { swimmer, _ in
            deepest = max(deepest, swimmer.position.x)
        }
        #expect(deepest < 0.5)
    }

    @Test func restingItSinksGentlyOntoTheSurface() {
        var s = RoomSwimmer(position: SIMD3<Float>(0, 1.2, 0), velocity: .zero)
        let rest = SIMD3<Float>(0, 0.8, 0)
        var fastest: Float = 0
        Self.swim(&s, goal: rest, seconds: 15, resting: true) { swimmer, _ in
            fastest = max(fastest, simd_length(swimmer.velocity))
        }
        #expect(abs(s.position.y - 0.8) < 0.03)
        #expect(fastest < 0.25)
    }
}
