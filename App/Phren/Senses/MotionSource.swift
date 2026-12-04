import CoreMotion
import Foundation
import PhrenCore

/// Motion & Fitness permission, asked once and remembered by iOS.
@MainActor
enum MotionPermission {
    static var available: Bool { CMMotionActivityManager.isActivityAvailable() }

    /// Returns whether activity data may be read, asking the first time.
    static func request() async -> Bool {
        guard available else { return false }
        switch CMMotionActivityManager.authorizationStatus() {
        case .authorized: return true
        case .denied, .restricted: return false
        case .notDetermined: break
        @unknown default: return false
        }
        // There is no explicit request call: the first query asks, and answers after the prompt.
        let manager = CMMotionActivityManager()
        let now = Date()
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            manager.queryActivityStarting(
                from: now.addingTimeInterval(-60), to: now, to: .main, withHandler: answered(done))
        }
        return CMMotionActivityManager.authorizationStatus() == .authorized
    }

    /// Made outside the main actor so it is safe on whatever queue Core Motion uses.
    nonisolated private static func answered(_ done: CheckedContinuation<Void, Never>) -> CMMotionActivityQueryHandler {
        { _, _ in done.resume() }
    }
}

/// How the phone moves (`motion`) and how it is handled (`handling`), from Core Motion.
///
/// Motion activity says walking, running, cycling or in a vehicle. Device motion tells being held
/// from lying still, and catches the moments it is lifted, tilted, turned over, rocked or dropped.
/// Samples are reduced as they arrive and kept only in a three-second window.
@MainActor
final class MotionSource: SenseSource {
    let channels: [Sense.Channel] = [.motion, .handling]

    private let motion = CMMotionManager()
    private let activity = CMMotionActivityManager()
    private weak var hub: SensorHub?
    private var wanted: Set<Sense.Channel> = []
    private var ticker: Task<Void, Never>?

    private static let rate = 30.0
    private var reader = HandlingReader(rate: MotionSource.rate)
    /// The latest confident activity, already in Phren's vocabulary, or nil for stationary/unknown.
    private var moving: String?
    private var activityKnown = false
    private var rock = 0.0
    private var lastJolt = Date.distantPast
    private var steps = StepCadence()

    func start(_ channels: Set<Sense.Channel>, hub: SensorHub) async {
        self.hub = hub
        wanted = channels
        reader = HandlingReader(rate: Self.rate)
        steps = StepCadence()
        let deviceMotion = motion.isDeviceMotionAvailable
        let activityAllowed = channels.contains(.motion) ? await MotionPermission.request() : false
        guard self.hub != nil else { return }  // Stopped while asking.

        if channels.contains(.handling) {
            hub.report(.handling, deviceMotion ? .on : .unavailable)
        }
        if channels.contains(.motion) {
            if deviceMotion || activityAllowed {
                hub.report(.motion, .on)
            } else {
                hub.report(.motion, MotionPermission.available ? .notAllowed : .unavailable)
            }
        }

        if deviceMotion {
            motion.deviceMotionUpdateInterval = 1 / Self.rate
            motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
                guard let data else { return }
                let g = SIMD3(data.gravity.x, data.gravity.y, data.gravity.z)
                let a = SIMD3(data.userAcceleration.x, data.userAcceleration.y, data.userAcceleration.z)
                MainActor.assumeIsolated { self?.sample(gravity: g, user: a) }
            }
        }
        if activityAllowed {
            activity.startActivityUpdates(to: .main) { [weak self] update in
                guard let update, update.confidence != .low else { return }
                let kind: String? =
                    update.automotive ? "vehicle"
                    : update.cycling ? "cycling"
                    : update.running ? "running"
                    : update.walking ? "walking"
                    : nil
                MainActor.assumeIsolated {
                    self?.moving = kind
                    self?.activityKnown = true
                }
            }
        }
        if channels.contains(.motion) && (deviceMotion || activityAllowed) {
            ticker = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(1))
                    self?.judgeMotion()
                }
            }
        }
    }

    func stop() {
        motion.stopDeviceMotionUpdates()
        activity.stopActivityUpdates()
        ticker?.cancel()
        ticker = nil
        hub = nil
        moving = nil
        activityKnown = false
    }

    private func sample(gravity g: SIMD3<Double>, user a: SIMD3<Double>) {
        guard let hub else { return }
        let magnitude = (a * a).sum().squareRoot()
        hub.updateMotion(gravity: g, userAcceleration: magnitude)
        let gesture = reader.add(gravity: g, user: a)
        if let (kind, level) = gesture, wanted.contains(.handling) {
            hub.receive(Sense(.handling, kind, level: level))
        }
        // Live, for the body: how it is held right now. Rocking soothes it for a while after.
        let now = Date()
        if gesture?.0 == "rocked" { rock = max(rock, 0.5 + 0.5 * (gesture?.1 ?? 0)) }
        rock = max(rock - 1 / (Self.rate * 8), 0)
        let jolted = magnitude > 1.6 && now.timeIntervalSince(lastJolt) > 1.2
        if jolted { lastJolt = now }
        let step = steps.add(gravity: g, user: a, at: now)
        let (rocking, faceDown) = (rock, reader.isFaceDown)
        hub.updateLive { live in
            live.faceDown = faceDown
            live.rocking = rocking
            if gesture?.0 == "lifted" { live.lifted.fire(gesture?.1 ?? 0.5) }
            if jolted { live.jolt.fire(min((magnitude - 1.2) / 1.5, 1)) }
            if let step { live.steps = step } else if !steps.walking { live.steps = nil }
        }
    }

    private func judgeMotion() {
        guard let hub, wanted.contains(.motion) else { return }
        let intensity = min(reader.intensity / 0.5, 1)
        if let moving {
            hub.receive(Sense(.motion, moving, level: intensity))
        } else if reader.hasSamples {
            if reader.lyingStill {
                hub.receive(Sense(.motion, "still", level: 0))
            } else {
                hub.receive(Sense(.motion, "held", level: intensity))
            }
        } else if activityKnown {
            hub.receive(Sense(.motion, "still", level: 0))
        }
    }
}

/// Reads handling gestures from a stream of device-motion samples. Pure arithmetic, no hardware,
/// so it can be reasoned about (and tested) on its own.
struct HandlingReader {
    let rate: Double
    private var dt: Double { 1 / rate }

    /// Slow average of how hard the phone is being moved, in g.
    private(set) var intensity = 0.0
    private(set) var hasSamples = false

    private var window: [SIMD3<Double>] = []
    private var accelWindow: [Double] = []
    private var windowSize: Int { Int(rate * 3) }
    private var sinceRockCheck = 0

    private var reference: SIMD3<Double>?
    private var faceDown = false
    private var fallTime = 0.0
    private var liftSamples = 0
    private var liftPeak = 0.0
    private var quietUntil = 0.0
    private var lastRock = -100.0
    private var clock = 0.0

    init(rate: Double) { self.rate = rate }

    /// Lying screen down.
    var isFaceDown: Bool { faceDown }

    /// Flat on its back or face, and barely moving for the last few seconds.
    var lyingStill: Bool {
        guard let g = window.last, accelWindow.count >= Int(rate) else { return false }
        return abs(g.z) > 0.93 && (accelWindow.max() ?? 1) < 0.03
    }

    /// Adds one sample; returns a handling gesture when one just happened.
    mutating func add(gravity g: SIMD3<Double>, user a: SIMD3<Double>) -> (String, Double)? {
        clock += dt
        hasSamples = true
        let aMag = (a * a).sum().squareRoot()
        intensity += (aMag - intensity) * 0.03
        window.append(g)
        accelWindow.append(aMag)
        if window.count > windowSize { window.removeFirst() }
        if accelWindow.count > windowSize { accelWindow.removeFirst() }

        // Dropped: total acceleration near zero, i.e. free fall, for more than 0.12 s.
        let total = g + a
        let totalMag = (total * total).sum().squareRoot()
        if totalMag < 0.3 {
            fallTime += dt
            return nil
        }
        if fallTime > 0.12 {
            let level = min(fallTime / 0.5, 1)
            fallTime = 0
            quietUntil = clock + 1.0  // The landing is not a lift or a tilt.
            reference = normalized(g)
            return ("dropped", level)
        }
        fallTime = 0
        guard clock >= quietUntil else { return nil }

        let gn = normalized(g)

        // Turned face down: gravity points out through the screen (+z).
        if !faceDown && gn.z > 0.8 {
            faceDown = true
            reference = gn
            return ("turned", gn.z)
        }
        if faceDown && gn.z < 0.5 { faceDown = false }

        // Lifted: a sharp push against gravity, held for a few samples.
        let up = -(a * gn).sum()
        if up > 0.25 {
            liftSamples += 1
            liftPeak = max(liftPeak, up)
        } else {
            if liftSamples >= 3 {
                let level = min(liftPeak / 0.8, 1)
                liftSamples = 0
                liftPeak = 0
                quietUntil = clock + 0.5
                return ("lifted", level)
            }
            liftSamples = 0
            liftPeak = 0
        }

        // Tilted: the way down has swung more than about 35 degrees.
        if let ref = reference {
            let cosine = min(max((gn * ref).sum(), -1), 1)
            if cosine < 0.819 {  // cos 35°
                reference = gn
                let degrees = acos(cosine) * 180 / .pi
                return ("tilted", min(degrees / 90, 1))
            }
        } else {
            reference = gn
        }

        // Rocked: a gentle sway of about 0.5 to 2 Hz.
        sinceRockCheck += 1
        if sinceRockCheck >= Int(rate / 2), window.count == windowSize, clock - lastRock > 5 {
            sinceRockCheck = 0
            if let amplitude = rocking() {
                lastRock = clock
                return ("rocked", min(amplitude / 0.3, 1))
            }
        }
        return nil
    }

    /// The sway amplitude (in g along one axis) if the last window rocks gently at 0.5–2 Hz.
    private func rocking() -> Double? {
        let meanAccel = accelWindow.reduce(0, +) / Double(accelWindow.count)
        guard meanAccel < 0.15 else { return nil }  // Too rough: walking or shaking.
        let seconds = Double(window.count) / rate
        var best: Double?
        for axis in 0..<3 {
            let values = window.map { $0[axis] }
            let mean = values.reduce(0, +) / Double(values.count)
            let amplitude = ((values.max() ?? 0) - (values.min() ?? 0)) / 2
            guard amplitude >= 0.04, amplitude <= 0.5 else { continue }
            // Count crossings of the mean with hysteresis, so jitter doesn't count.
            let band = amplitude * 0.3
            var side = 0
            var crossings = 0
            for v in values {
                let s = v - mean > band ? 1 : v - mean < -band ? -1 : 0
                if s != 0 && s != side {
                    if side != 0 { crossings += 1 }
                    side = s
                }
            }
            let hertz = Double(crossings) / 2 / seconds
            if hertz >= 0.5 && hertz <= 2 { best = max(best ?? 0, amplitude) }
        }
        return best
    }

    private func normalized(_ v: SIMD3<Double>) -> SIMD3<Double> {
        let length = (v * v).sum().squareRoot()
        return length > 1e-6 ? v / length : SIMD3(0, 0, -1)
    }
}

/// Footsteps from the phone's own acceleration along gravity: each step is a peak of vertical
/// push. Steady peaks 0.33 to 1 s apart are walking; their pace and timing become a `Rhythm` the
/// body sways to. Pure arithmetic; keeps a handful of step times.
struct StepCadence {
    private var smoothed = 0.0
    private var previous = 0.0
    private var rising = false
    private var times: [Date] = []
    private var lastPeak = Date.distantPast

    /// Walking now: a step within the last 1.5 seconds and a steady pace.
    private(set) var walking = false

    /// Adds a sample; returns the step rhythm when a step lands.
    mutating func add(gravity g: SIMD3<Double>, user a: SIMD3<Double>, at now: Date) -> Rhythm? {
        let gl = (g * g).sum().squareRoot()
        let vertical = gl > 0.1 ? -(a * g).sum() / gl : 0
        smoothed += (vertical - smoothed) * 0.35
        defer { previous = smoothed }
        if now.timeIntervalSince(lastPeak) > 1.5 {
            walking = false
            times.removeAll()
        }
        // A peak: was rising, now falling, high enough.
        let wasRising = rising
        rising = smoothed > previous
        guard wasRising && !rising && previous > 0.09 else { return nil }
        let gap = now.timeIntervalSince(lastPeak)
        guard gap > 0.3 else { return nil }
        lastPeak = now
        times.append(now)
        if times.count > 8 { times.removeFirst() }
        guard times.count >= 4 else { return nil }
        let gaps = zip(times.dropFirst(), times).map { $0.timeIntervalSince($1) }
        let mean = gaps.reduce(0, +) / Double(gaps.count)
        guard mean > 0.33 && mean < 1.0 else {
            walking = false
            return nil
        }
        let spread = (gaps.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(gaps.count)).squareRoot()
        let confidence = max(1 - spread / (mean * 0.25), 0)
        walking = confidence > 0.3
        return walking ? Rhythm(bpm: 60 / mean, anchor: now, confidence: confidence) : nil
    }
}
