import CoreHaptics
import Foundation

/// Felt, never a notification: a heartbeat while you hold it, in time with its warm pulse; a soft
/// purr while you stroke it; a tiny flutter when poked; a shiver when shaken. Subtle throughout.
///
/// Runs only while the creature is on screen. Core Haptics plays through the system's haptic
/// engine, which follows the phone's System Haptics setting; there is also a switch in the
/// inspector.
@MainActor
final class Haptics {
    private var engine: CHHapticEngine?
    private var purr: CHHapticAdvancedPatternPlayer?
    private var purrLevel: Float = 0
    private var purrSent = Date.distantPast
    private var lastBeat = Date.distantPast
    private var broken = false

    static var supported: Bool { CHHapticEngine.capabilitiesForHardware().supportsHaptics }

    var running: Bool { engine != nil }

    func start() {
        guard engine == nil, !broken, Self.supported else { return }
        do {
            let engine = try CHHapticEngine()
            engine.playsHapticsOnly = true
            engine.isAutoShutdownEnabled = true
            engine.resetHandler = Self.onReset { [weak self] in
                Task { @MainActor in self?.restart() }
            }
            engine.stoppedHandler = Self.onStopped { [weak self] in
                Task { @MainActor in self?.purr = nil }
            }
            try engine.start()
            self.engine = engine
        } catch {
            broken = true
        }
    }

    func stop() {
        try? purr?.stop(atTime: CHHapticTimeImmediate)
        purr = nil
        purrLevel = 0
        engine?.stop()
        engine = nil
    }

    private func restart() {
        purr = nil
        try? engine?.start()
    }

    // Handlers are made outside the main actor: Core Haptics calls them on its own queue.
    nonisolated private static func onReset(_ f: @escaping @Sendable () -> Void) -> CHHapticEngine.ResetHandler { f }
    nonisolated private static func onStopped(_ f: @escaping @Sendable () -> Void) -> CHHapticEngine.StoppedHandler {
        { _ in f() }
    }

    private func play(_ events: [CHHapticEvent]) {
        guard let engine else { return }
        do {
            let player = try engine.makePlayer(with: try CHHapticPattern(events: events, parameters: []))
            try player.start(atTime: CHHapticTimeImmediate)
        } catch {}
    }

    private func tap(_ t: TimeInterval, _ intensity: Float, _ sharpness: Float) -> CHHapticEvent {
        CHHapticEvent(
            eventType: .hapticTransient,
            parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness),
            ], relativeTime: t)
    }

    /// Lub-dub, soft and dull, on a contraction while held.
    func heartbeat(strength: Double) {
        guard Date().timeIntervalSince(lastBeat) > 0.35 else { return }
        lastBeat = Date()
        let s = Float(min(max(strength, 0.3), 1))
        play([tap(0, 0.42 * s, 0.08), tap(0.14, 0.24 * s, 0.05)])
    }

    /// Three tiny wingbeats.
    func flutter() {
        play([tap(0, 0.28, 0.6), tap(0.045, 0.22, 0.65), tap(0.09, 0.16, 0.7)])
    }

    /// A shiver that dies away.
    func shiver(level: Double) {
        let l = Float(min(max(level, 0.3), 1))
        play((0..<9).map { i in tap(Double(i) * 0.032, l * 0.45 * (1 - Float(i) / 10), 0.75) })
    }

    /// A purr that follows the stroke: a low continuous rumble, its intensity eased per frame.
    func purr(level: Float) {
        guard let engine else { return }
        let target = min(max(level, 0), 1)
        purrLevel += (target - purrLevel) * 0.2
        if purrLevel < 0.03 {
            if purr != nil {
                try? purr?.stop(atTime: CHHapticTimeImmediate)
                purr = nil
            }
            return
        }
        if purr == nil {
            // A low rumble that throbs four times a second: alternating soft and softer.
            var rumble: [CHHapticEvent] = []
            for i in 0..<8 {
                let level: Float = i % 2 == 0 ? 0.24 : 0.15
                let intensity = CHHapticEventParameter(parameterID: .hapticIntensity, value: level)
                let sharpness = CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.05)
                rumble.append(CHHapticEvent(eventType: .hapticContinuous, parameters: [intensity, sharpness],
                                            relativeTime: Double(i) * 0.25, duration: 0.25))
            }
            guard let pattern = try? CHHapticPattern(events: rumble, parameters: []),
                let player = try? engine.makeAdvancedPlayer(with: pattern)
            else { return }
            player.loopEnabled = true
            try? player.start(atTime: CHHapticTimeImmediate)
            purr = player
        }
        // Dynamic parameters at most ~15 times a second.
        guard Date().timeIntervalSince(purrSent) > 0.066 else { return }
        purrSent = Date()
        try? purr?.sendParameters(
            [CHHapticDynamicParameter(parameterID: .hapticIntensityControl, value: purrLevel * 0.8, relativeTime: 0)],
            atTime: CHHapticTimeImmediate)
    }
}
