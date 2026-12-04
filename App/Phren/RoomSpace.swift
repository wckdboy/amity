import PhrenCore
import simd

// How the creature lives in a real room: the room as a coarse map of solid things, what it wants
// from the room right now (how near the phone, whether to rest on a surface), and how it swims
// there. Pure and testable: no ARKit, no Metal, no clocks. `RoomSession` feeds it.
//
// View only. The map is built in memory from the scene mesh, never stored and never given to the
// creature's life; nothing here writes creature state.

// MARK: The room as solid cells

/// A piece of the room's scene mesh, copied out of ARKit: vertices and normals in the piece's own
/// coordinates, and where the piece sits in the world.
struct MeshPiece: Sendable {
    var transform: simd_float4x4
    var vertices: [SIMD3<Float>]
    var normals: [SIMD3<Float>]
}

/// A coarse occupancy map: which cells of space hold a real surface, and which hold a surface
/// facing up that something could rest on. Built off the main thread a few times a second.
struct OccupancyGrid: Sendable {
    struct Cell: Hashable, Sendable {
        var x: Int32, y: Int32, z: Int32
    }

    /// The edge of a cell, in metres.
    let cell: Float
    /// Occupied cells, each with the mean position of the surface points in it.
    private(set) var solid: [Cell: SIMD3<Float>] = [:]
    /// Cells holding upward-facing surface (a table, the floor), with the surface's height there.
    private(set) var upward: [Cell: Float] = [:]

    init(cell: Float = 0.08) {
        self.cell = max(cell, 0.01)
    }

    var isEmpty: Bool { solid.isEmpty }

    func key(_ p: SIMD3<Float>) -> Cell {
        let q = (p / cell).rounded(.down)
        return Cell(x: Int32(clamping: Int(q.x)), y: Int32(clamping: Int(q.y)), z: Int32(clamping: Int(q.z)))
    }

    /// Marks surface points (world space, with their normals) as solid.
    mutating func insert(points: [SIMD3<Float>], normals: [SIMD3<Float>]) {
        var sums: [Cell: SIMD4<Float>] = [:]
        var tops: [Cell: Float] = [:]
        for (i, p) in points.enumerated() where p.x.isFinite && p.y.isFinite && p.z.isFinite {
            let k = key(p)
            sums[k, default: SIMD4<Float>()] += SIMD4<Float>(p, 1)
            if i < normals.count, normals[i].y > 0.8 {
                tops[k] = max(tops[k] ?? -.infinity, p.y)
            }
        }
        for (k, s) in sums {
            let mean = SIMD3<Float>(s.x, s.y, s.z) / s.w
            if let old = solid[k] { solid[k] = (old + mean) / 2 } else { solid[k] = mean }
        }
        for (k, y) in tops { upward[k] = max(upward[k] ?? -.infinity, y) }
    }

    /// The whole map from mesh pieces. Pure; safe to run on any thread.
    static func build(_ pieces: [MeshPiece], cell: Float = 0.08) -> OccupancyGrid {
        var grid = OccupancyGrid(cell: cell)
        for piece in pieces {
            let m = piece.transform
            let rotation = simd_float3x3(SIMD3<Float>(m.columns.0.x, m.columns.0.y, m.columns.0.z),
                                         SIMD3<Float>(m.columns.1.x, m.columns.1.y, m.columns.1.z),
                                         SIMD3<Float>(m.columns.2.x, m.columns.2.y, m.columns.2.z))
            let points: [SIMD3<Float>] = piece.vertices.map { v in
                let w = m * SIMD4<Float>(v, 1)
                return SIMD3<Float>(w.x, w.y, w.z)
            }
            let normals: [SIMD3<Float>] = piece.normals.map { simd_normalize(rotation * $0) }
            grid.insert(points: points, normals: normals)
        }
        return grid
    }

    /// The push away from nearby surfaces: a direction (unit, or zero) and how close the nearest
    /// one is, 0 at `reach` or beyond to 1 touching it.
    func repulsion(at p: SIMD3<Float>, reach: Float) -> (direction: SIMD3<Float>, strength: Float) {
        guard reach > 0, !solid.isEmpty else { return (.zero, 0) }
        let k = key(p)
        let n = Int32(clamping: Int((reach / cell).rounded(.up)))
        var sum = SIMD3<Float>()
        var strongest: Float = 0
        for dx in -n...n {
            for dy in -n...n {
                for dz in -n...n {
                    guard let s = solid[Cell(x: k.x &+ dx, y: k.y &+ dy, z: k.z &+ dz)] else { continue }
                    let away = p - s
                    let d = simd_length(away)
                    guard d < reach, d > 1e-4 else { continue }
                    let closeness = 1 - d / reach
                    let w = closeness * closeness
                    sum += away / d * w
                    strongest = max(strongest, w)
                }
            }
        }
        let length = simd_length(sum)
        guard length > 1e-5 else { return (.zero, strongest) }
        return (sum / length, strongest)
    }

    /// Whether no surface point lies within `margin` of `p`.
    func isClear(_ p: SIMD3<Float>, margin: Float) -> Bool {
        let k = key(p)
        let n = Int32(clamping: Int((margin / cell).rounded(.up)))
        for dx in -n...n {
            for dy in -n...n {
                for dz in -n...n {
                    if let s = solid[Cell(x: k.x &+ dx, y: k.y &+ dy, z: k.z &+ dz)], simd_length(p - s) < margin {
                        return false
                    }
                }
            }
        }
        return true
    }

    /// `p` if it is clear of surfaces by `margin`, else the first clear point on the way from it
    /// back toward `origin` (stopping 15 cm short of the origin).
    func clear(_ p: SIMD3<Float>, toward origin: SIMD3<Float>, margin: Float) -> SIMD3<Float> {
        let line = origin - p
        let length = simd_length(line)
        guard length > 1e-3, !solid.isEmpty else { return p }
        let stride = cell * 0.5
        let step = line / length * stride
        var q = p
        var travelled: Float = 0
        while travelled < length - 0.15 {
            if isClear(q, margin: margin) { return q }
            q += step
            travelled += stride
        }
        return q
    }

    /// The highest upward-facing surface at most `drop` below `p` that is broad enough to rest on
    /// (at least three of the nine columns around it agree on its height), or nil.
    func surfaceBelow(_ p: SIMD3<Float>, drop: Float) -> Float? {
        guard !upward.isEmpty else { return nil }
        let k = key(p)
        let lowest = key(p - SIMD3<Float>(0, drop, 0)).y
        var y = k.y
        while y >= lowest {
            var heights: [Float] = []
            for dx: Int32 in -1...1 {
                for dz: Int32 in -1...1 {
                    if let h = upward[Cell(x: k.x &+ dx, y: y, z: k.z &+ dz)], h <= p.y { heights.append(h) }
                }
            }
            if heights.count >= 3, let top = heights.max() { return top }
            y -= 1
        }
        return nil
    }
}

// MARK: What it wants from the room

/// The parts of the creature's state that move it through the room, plus how startled the body is.
struct RoomMood: Sendable, Equatable {
    var activity: Activity = .drift
    var trust: Float = 0.25
    var familiarity: Float = 0
    var curiosity: Float = 0.5
    var unease: Float = 0
    var fatigue: Float = 0
    var arousal: Float = 0.5
    var restWant: Float = 0
    /// The body's own startle (flinch), 0...1.
    var startled: Float = 0

    init(activity: Activity = .drift, trust: Float = 0.25, familiarity: Float = 0, curiosity: Float = 0.5,
         unease: Float = 0, fatigue: Float = 0, arousal: Float = 0.5, restWant: Float = 0, startled: Float = 0) {
        self.activity = activity
        self.trust = trust
        self.familiarity = familiarity
        self.curiosity = curiosity
        self.unease = unease
        self.fatigue = fatigue
        self.arousal = arousal
        self.restWant = restWant
        self.startled = startled
    }

    init(_ state: CreatureState, startled: Float) {
        let p = state.pressures
        self.init(activity: state.activity, trust: Float(state.bond.trust), familiarity: Float(state.bond.familiarity),
                  curiosity: Float(p.curiosity), unease: Float(p.unease), fatigue: Float(p.fatigue),
                  arousal: Float(p.arousal), restWant: Float(state.wants.rest), startled: startled)
    }
}

enum RoomBehaviour {
    static let nearest: Float = 0.5
    static let farthest: Float = 1.2

    /// How much it wants to be near the person and seen by them, 0...1: trust, knowing you,
    /// curiosity, and seeking company.
    static func closeness(_ m: RoomMood) -> Float {
        let seeking: Float = m.activity.needsCompany ? 0.3 : 0
        let c = 0.5 * m.trust + 0.2 * m.familiarity + 0.3 * m.curiosity + seeking
        return min(max(c, 0), 1)
    }

    /// How much it wants space: unease, hiding, and above all a fresh startle, 0...1.
    static func shyness(_ m: RoomMood) -> Float {
        let hiding: Float = m.activity == .hide ? 0.4 : 0
        return min(max(0.6 * m.unease + hiding + 1.2 * m.startled, 0), 1)
    }

    /// The distance from the phone it is comfortable at, in metres (0.5...1.2): nearer when bonded
    /// and curious, farther when uneasy or startled. Fear outweighs the bond while it lasts.
    static func comfortDistance(_ m: RoomMood) -> Float {
        let shy = shyness(m)
        let d = farthest - 0.8 * closeness(m) * (1 - shy) + 0.7 * shy
        return min(max(d, nearest), farthest)
    }

    /// The band around the comfortable distance inside which it doesn't bother to come or go.
    static func comfortBand(_ m: RoomMood) -> ClosedRange<Float> {
        let d = comfortDistance(m)
        return (d - 0.15)...(d + 0.2)
    }

    /// How tired it is for resting purposes, 0...1. Sleep, hiding and building are done at rest.
    static func restfulness(_ m: RoomMood) -> Float {
        switch m.activity {
        case .sleep: return 1
        case .hide, .build: return 0.8
        default:
            let r = 0.6 * m.fatigue + 0.4 * m.restWant - 0.3 * max(m.arousal - 0.5, 0)
            return min(max(r, 0), 1)
        }
    }

    /// Whether it rests on a surface: tired enough (with hysteresis, so it doesn't bob), not
    /// startled, and not just woken by the phone coming close.
    static func shouldRest(was resting: Bool, mood m: RoomMood, woken: Bool) -> Bool {
        if woken || m.startled > 0.3 { return false }
        let r = restfulness(m)
        return resting ? r > 0.45 : r > 0.65
    }

    /// Whether the phone coming near wakes it: very close, or closing in fast.
    static func phoneWakes(distance: Float, previous: Float?, dt: Float) -> Bool {
        if distance < 0.35 { return true }
        guard let previous, dt > 0 else { return false }
        let closing = (previous - distance) / dt
        return distance < 0.8 && closing > 0.3
    }

    /// Where it would like to be while following: on the side of the phone it is already on,
    /// pulled toward the middle of the view by how much it wants to be seen, at a distance inside
    /// its comfort band. Curious, it rises a little.
    static func followPoint(here: SIMD3<Float>, eye: SIMD3<Float>, forward: SIMD3<Float>, mood m: RoomMood,
                            curious: Bool) -> SIMD3<Float> {
        var level = forward
        level.y *= 0.4
        let levelLength = simd_length(level)
        level = levelLength > 1e-4 ? level / levelLength : SIMD3<Float>(0, 0, -1)
        let offset = here - eye
        let distance = simd_length(offset)
        let side = distance > 1e-3 ? offset / distance : level
        let seen = 0.2 + 0.6 * closeness(m) - 0.3 * shyness(m)
        let w = min(max(seen, 0.05), 0.9)
        let blended = side * (1 - w) + level * w
        let blendedLength = simd_length(blended)
        let direction = blendedLength > 1e-4 ? blended / blendedLength : level
        let band = comfortBand(m)
        let radius = min(max(distance, band.lowerBound), band.upperBound)
        let lift: Float = curious ? 0.08 : -0.05
        return eye + direction * radius + SIMD3<Float>(0, lift, 0)
    }
}

// MARK: How it swims there

/// The creature's place in the room as a heavy, pulse-driven swimmer: each contraction of the
/// bell pushes it toward where it wants to be, water drag slows it between strokes, nearby surfaces
/// push it away, and at rest it sinks gently onto what is below.
struct RoomSwimmer: Sendable {
    var position = SIMD3<Float>()
    var velocity = SIMD3<Float>()

    /// Metres per second gained per full contraction, toward the goal.
    static let strokeGain: Float = 0.45
    /// A faint continuous glide toward the goal, so it never stalls between slow pulses.
    static let glide: Float = 0.05
    /// Linear and quadratic water drag.
    static let drag: (linear: Float, quadratic: Float) = (1.1, 2.5)
    /// Acceleration away from a touching surface, in m/s².
    static let cushion: Float = 2.4
    /// Sinking toward a resting place, in m/s² per metre.
    static let sink: Float = 0.9

    struct Step: Sendable {
        /// Where it wants to be.
        var goal: SIMD3<Float>
        /// How much the bell contracted this frame (positive part only), 0...about 1 per stroke.
        var stroke: Float
        /// Away from nearby surfaces: unit direction and closeness, 0...1.
        var push: (direction: SIMD3<Float>, strength: Float) = (.zero, 0)
        /// Settling on a surface: it lets itself sink instead of swimming.
        var resting = false
        /// Leaving the room: it swims steadily back to the phone.
        var hurry = false
    }

    mutating func step(_ s: Step, dt: Float) {
        guard dt > 0 else { return }
        let error = s.goal - position
        let gap = simd_length(error)
        let toward = gap > 1e-4 ? error / gap : SIMD3<Float>()
        let urge = min(gap / 0.4, 1.5)

        var accel = SIMD3<Float>()
        if s.hurry {
            // A steady swim home: a damped spring, firm enough to arrive in a second or two.
            accel += error * 6 - velocity * 4.5
        } else if s.resting {
            // Passive: it lets itself drift down and settle, a few pulses only to stay upright.
            accel += error * Self.sink
            velocity += toward * urge * s.stroke * Self.strokeGain * 0.15
        } else {
            velocity += toward * urge * s.stroke * Self.strokeGain
            accel += toward * urge * Self.glide
        }
        accel += s.push.direction * s.push.strength * Self.cushion
        velocity += accel * dt

        // Moving into a surface it is touching: that part of the motion is absorbed.
        if s.push.strength > 0.4 {
            let into = -simd_dot(velocity, s.push.direction)
            if into > 0 { velocity += s.push.direction * into * min(s.push.strength, 1) }
        }

        let speed = simd_length(velocity)
        let slow = min((Self.drag.linear + Self.drag.quadratic * speed) * dt, 1)
        velocity -= velocity * slow
        position += velocity * dt
    }
}
