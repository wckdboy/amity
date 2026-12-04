import CoreGraphics
import Foundation
import PhrenCore

/// The body's moment-to-moment motion: a view of the creature, never part of its identity.
/// It reads the life core's state and moves toward goals with simple physics, so movement shows
/// intention (approach, hesitation, retreat) without any canned animation.
/// It may use its own randomness; it never writes back into creature state.
@MainActor
final class BodyModel {
    /// Position in the scene, each coordinate in [0, 1].
    private(set) var position = CGPoint(x: 0.5, y: 0.62)
    private var velocity = CGVector.zero
    private var target = CGPoint(x: 0.5, y: 0.62)
    /// Where it is looking, as an offset in [-1, 1].
    private(set) var look = CGVector.zero
    private var lookTarget = CGVector.zero

    private(set) var breathPhase = 0.0
    private(set) var time = 0.0
    private(set) var blink = 1.0
    private var nextBlink = 2.0
    private var hesitateUntil = 0.0
    private var dwellUntil = 0.0
    private var lastActivity: Activity?
    private var lastDate: Date?
    private var rng = SystemRandomNumberGenerator()

    /// Where the person's finger is, if touching, in scene coordinates.
    var finger: CGPoint?
    /// Short-lived reactions to touch: a squash or flinch, decaying to zero.
    private(set) var squash = 0.0
    private(set) var flinch = 0.0

    func react(to kind: Touch.Kind) {
        switch kind {
        case .poke: squash = 0.18
        case .stroke: squash = max(squash, 0.06)
        case .hold: squash = max(squash, 0.1)
        case .shake: flinch = 1
        }
    }

    private func random(_ lo: Double, _ hi: Double) -> Double {
        Double.random(in: lo...hi, using: &rng)
    }

    func update(to date: Date, state: CreatureState, genome: Genome) {
        let dt = min(lastDate.map { date.timeIntervalSince($0) } ?? 0, 1.0 / 20)
        lastDate = date
        time += dt
        let p = state.pressures
        let activity = state.activity

        // A new activity: look first, then go. Hesitation reads as a mind deciding.
        if activity != lastActivity {
            lastActivity = activity
            pickTarget(for: activity, state: state)
            hesitateUntil = time + random(0.3, 1.2) * (0.6 + p.unease)
        }
        if time > dwellUntil && wanders(activity) {
            pickTarget(for: activity, state: state)
        }
        if let finger, activity == .watch || activity == .play || activity == .approach {
            target = activity == .watch ? target : finger
            lookTarget = CGVector(dx: (finger.x - position.x) * 3, dy: (finger.y - position.y) * 3)
        }

        // Spring toward the target, with a sideways drift so paths curve.
        let speed = 0.15 + 0.5 * p.arousal + (activity == .play ? 0.4 : 0)
        let stiffness = 2.0 + 6.0 * p.arousal
        let damping = 2.2 * stiffness.squareRoot()
        if time > hesitateUntil && activity != .sleep {
            let dx = target.x - position.x
            let dy = target.y - position.y
            let curve = sin(time * 0.7) * 0.35
            velocity.dx += (dx * stiffness - velocity.dx * damping - dy * curve) * dt
            velocity.dy += (dy * stiffness - velocity.dy * damping + dx * curve) * dt
        } else {
            velocity.dx -= velocity.dx * 3 * dt
            velocity.dy -= velocity.dy * 3 * dt
        }
        let v = (velocity.dx * velocity.dx + velocity.dy * velocity.dy).squareRoot()
        if v > speed {
            velocity.dx *= speed / v
            velocity.dy *= speed / v
        }
        if flinch > 0 {
            velocity.dx += random(-1, 1) * flinch * 0.8 * dt * 60
            velocity.dy += random(-1, 1) * flinch * 0.8 * dt * 60
        }
        position.x = min(max(position.x + velocity.dx * dt, 0.08), 0.92)
        position.y = min(max(position.y + velocity.dy * dt, 0.18), 0.9)

        // Eyes lead the body, with small saccades.
        if finger == nil {
            if random(0, 1) < dt * (0.8 + 2 * p.curiosity) {
                lookTarget = CGVector(
                    dx: (target.x - position.x) * 4 + random(-0.5, 0.5) * p.curiosity,
                    dy: (target.y - position.y) * 4 + random(-0.3, 0.3) * p.curiosity)
            }
        }
        lookTarget.dx = min(max(lookTarget.dx, -1), 1)
        lookTarget.dy = min(max(lookTarget.dy, -1), 1)
        let follow = min(dt * 14, 1)
        look.dx += (lookTarget.dx - look.dx) * follow
        look.dy += (lookTarget.dy - look.dy) * follow

        // Breathing follows arousal; asleep, it slows right down.
        let breathsPerSecond = activity == .sleep ? 0.13 : 0.2 + 0.45 * p.arousal
        breathPhase += dt * breathsPerSecond * 2 * .pi

        // Blinks: irregular, more often when tired.
        if time > nextBlink {
            blink = 0
            nextBlink = time + random(1.5, 6) * (1.2 - p.fatigue * 0.6)
        }
        blink = min(blink + dt * 7, 1)

        squash = max(squash - dt * 0.9, 0)
        flinch = max(flinch - dt * 0.8, 0)
    }

    private func wanders(_ a: Activity) -> Bool {
        switch a {
        case .drift, .explore, .gather, .play: true
        default: false
        }
    }

    private func pickTarget(for activity: Activity, state: CreatureState) {
        let p = position
        switch activity {
        case .sleep:
            if let nest = state.traces.last(where: { $0.kind == .nest }) {
                target = CGPoint(x: nest.x, y: nest.y - 0.02)
            } else {
                target = CGPoint(x: min(max(p.x, 0.3), 0.7), y: 0.72)
            }
            dwellUntil = .infinity
        case .drift:
            target = CGPoint(x: p.x + random(-0.08, 0.08), y: p.y + random(-0.05, 0.05))
            dwellUntil = time + random(2, 6)
        case .explore:
            target = CGPoint(x: random(0.12, 0.88), y: random(0.3, 0.85))
            dwellUntil = time + random(2.5, 7)
        case .approach:
            target = CGPoint(x: 0.5, y: 0.8)
            dwellUntil = .infinity
        case .watch:
            target = CGPoint(x: p.x + random(-0.05, 0.05), y: max(p.y, 0.55))
            dwellUntil = .infinity
        case .hide:
            target = CGPoint(x: p.x < 0.5 ? 0.1 : 0.9, y: random(0.75, 0.88))
            dwellUntil = .infinity
        case .play:
            target = CGPoint(x: random(0.2, 0.8), y: random(0.35, 0.8))
            dwellUntil = time + random(0.6, 1.6)
        case .gather:
            target = CGPoint(x: random(0.15, 0.85), y: random(0.6, 0.88))
            dwellUntil = time + random(3, 8)
        case .build:
            target = CGPoint(x: p.x, y: max(p.y, 0.65))
            dwellUntil = .infinity
        }
    }
}
