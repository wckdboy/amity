import MetalKit
import os
import PhrenCore
import SwiftUI
import UIKit

/// The creature's 3D world: an `MTKView` driven at the display's rate (up to 120 Hz), drawn by the
/// shared `Renderer`. It reads the store's life, the body model and the sensor hub's live values;
/// it never writes creature state. Touches are handled by SwiftUI above it. The body's cues are
/// felt (haptics) and heard (its voice) from here, only while it is on screen and in front.
struct CreatureView: UIViewRepresentable {
    let store: Store
    let senses: SensorHub
    let bodyModel: BodyModel
    let expressive: Expressive
    let room: RoomSession

    func makeCoordinator() -> Coordinator {
        Coordinator(store: store, senses: senses, bodyModel: bodyModel, expressive: expressive, room: room)
    }

    static func dismantleUIView(_ view: MTKView, coordinator: Coordinator) {
        coordinator.dismantle()
    }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: context.coordinator.renderer?.device)
        view.colorPixelFormat = .bgra8Unorm
        view.depthStencilPixelFormat = .invalid
        view.preferredFramesPerSecond = 120
        view.isPaused = false
        view.enableSetNeedsDisplay = false
        view.isUserInteractionEnabled = false
        view.isOpaque = true
        view.backgroundColor = .black
        view.delegate = context.coordinator
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, MTKViewDelegate {
        let store: Store
        let senses: SensorHub
        let bodyModel: BodyModel
        let expressive: Expressive
        let room: RoomSession
        private var lastDraw: CFTimeInterval?
        let renderer: Renderer?
        private let haptics = Haptics()
        private let voice = Voice()
        private var inFront = true
        private var observers: [NSObjectProtocol] = []
        private var thoughtScannedAt = -1
        /// One interval per drawn frame (CPU side: update and encode), for Instruments and XCTest.
        private let signposter = OSSignposter(subsystem: "sh.amity.phren", category: "Frame")
        // Test mode only: frame-to-frame times, the probe for the UI tests, a perf log.
        private let frameClock = FrameClock()
        private var probedAt = Date.distantPast
        private var perfLoggedAt = Date()
        private var probeCounts = (logCount: -1, fields: [(String, String)]())

        init(store: Store, senses: SensorHub, bodyModel: BodyModel, expressive: Expressive, room: RoomSession) {
            self.room = room
            self.store = store
            self.senses = senses
            self.bodyModel = bodyModel
            self.expressive = expressive
            if let device = MTLCreateSystemDefaultDevice(), let library = device.makeDefaultLibrary() {
                renderer = try? Renderer(device: device, library: library, outputFormat: .bgra8Unorm)
            } else {
                renderer = nil
            }
            super.init()
            // Voice and haptics stop the moment the app leaves the front.
            let center = NotificationCenter.default
            observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil,
                                                queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.inFront = false
                    self?.quiet()
                    if let self { self.room.leaveNow(body: self.bodyModel) }
                }
            })
            observers.append(center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil,
                                                queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.inFront = true }
            })
        }

        /// Stops voice and haptics. Also called when the view goes away.
        func quiet() {
            haptics.stop()
            voice.stop()
        }

        /// When the view goes away for good.
        func dismantle() {
            observers.forEach(NotificationCenter.default.removeObserver)
            observers.removeAll()
            quiet()
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

        func draw(in view: MTKView) {
            guard let renderer, let life = store.life, let drawable = view.currentDrawable,
                  let commandBuffer = renderer.makeCommandBuffer() else { return }
            let frame = signposter.beginInterval("Frame")
            defer { signposter.endInterval("Frame", frame) }
            let size = view.drawableSize
            bodyModel.aspect = Float(size.width / max(size.height, 1))
            // The phone's live senses, as plain numbers: tilt, shake, sound, a face. View only.
            let ambient = senses.ambient()
            bodyModel.ambient = ambient
            if life.log.count != thoughtScannedAt {
                thoughtScannedAt = life.log.count
                bodyModel.thought = Self.latestThought(in: life)
            }
            let now = Date()
            // In the room, the AR camera replaces the pool's before the body moves.
            let tick = CACurrentMediaTime()
            let roomInput = room.frame(body: bodyModel, state: life.state, viewport: size,
                                       dt: min(tick - (lastDraw ?? tick), 0.1))
            lastDraw = tick
            // A dream playing as light, the camera drifting in while it does (DreamKeeper.swift).
            let shown = store.dreams.show(at: now, life: life, on: bodyModel)
            bodyModel.update(to: now, state: shown, genome: life.genome)
            express(life: life, ambient: ambient)
            expressive.observe(bodyModel.expression, ambient: ambient, now: now)
            renderer.encode(commandBuffer, state: shown, genome: life.genome, body: bodyModel, output: drawable.texture,
                            room: roomInput)
            if TestMode.isOn {
                // The interval between draws: the frame cadence MTKView manages to keep.
                frameClock.presented(at: CACurrentMediaTime())
                probe(life: life, renderer: renderer, now: now)
            }
            commandBuffer.present(drawable)
            commandBuffer.commit()
        }

        /// Test mode: what the UI tests read (counts from the log, where the body is on screen,
        /// frame and GPU times, thermal state), four times a second; a perf line every 15 s.
        private func probe(life: Life, renderer: Renderer, now: Date) {
            guard now.timeIntervalSince(probedAt) > 0.25 else { return }
            probedAt = now
            if probeCounts.logCount != life.log.count {
                var touches: [Touch.Kind: Int] = [:]
                var praise = 0, began = 0, ended = 0
                for entry in life.log {
                    switch entry.event {
                    case .touch(let t): touches[t.kind, default: 0] += 1
                    case .praise: praise += 1
                    case .sessionBegan: began += 1
                    case .sessionEnded: ended += 1
                    default: break
                    }
                }
                probeCounts = (life.log.count, [
                    ("events", "\(life.log.count)"), ("pokes", "\(touches[.poke] ?? 0)"),
                    ("strokes", "\(touches[.stroke] ?? 0)"), ("holds", "\(touches[.hold] ?? 0)"),
                    ("shakes", "\(touches[.shake] ?? 0)"), ("praise", "\(praise)"),
                    ("began", "\(began)"), ("ended", "\(ended)"),
                ])
            }
            // The bell's centre in scene coordinates (0...1, y down), where a finger finds it.
            let p = bodyModel.camera.viewProj * SIMD4<Float>(bodyModel.position, 1)
            let x = p.w > 0 ? (p.x / p.w + 1) / 2 : -1, y = p.w > 0 ? (1 - p.y / p.w) / 2 : -1
            let f = FrameClock.summarize(frameClock.snapshot())
            let gpu = renderer.timing.summary
            let thermal = TestMode.thermalName(ProcessInfo.processInfo.thermalState)
            let perf: [(String, String)] = [
                ("body", String(format: "%.3f,%.3f", x, y)), ("frames", "\(f.frames)"),
                ("fps", String(format: "%.1f", f.fps)), ("p50", String(format: "%.2f", f.median)),
                ("p95", String(format: "%.2f", f.p95)), ("p99", String(format: "%.2f", f.p99)),
                ("dropped", "\(f.dropped)"), ("gpu50", String(format: "%.2f", gpu.median)),
                ("gpu95", String(format: "%.2f", gpu.p95)), ("thermal", thermal),
                ("bgtaps", "\(TestProbe.shared.backgroundTaps)"), ("room", room.phase.rawValue), ("roomsee", room.diagnostics),
            ]
            TestProbe.shared.set(probeCounts.fields + perf)
            if now.timeIntervalSince(perfLoggedAt) >= 15 {
                perfLoggedAt = now
                let line = ISO8601DateFormatter().string(from: now) + " "
                    + perf.dropFirst().map { "\($0.0)=\($0.1)" }.joined(separator: " ") + "\n"
                TestMode.log.log("perf \(line, privacy: .public)")
                // Only ever next to the test creature, in PhrenTest/.
                let url = store.fileURL.deletingLastPathComponent().appending(path: "perf.log")
                if let handle = try? FileHandle(forWritingTo: url) {
                    handle.seekToEndOfFile()
                    handle.write(Data(line.utf8))
                    try? handle.close()
                } else {
                    try? Data(line.utf8).write(to: url)
                }
            }
        }

        /// The body's cues, felt and heard. Never in test mode.
        private func express(life: Life, ambient: Ambient) {
            let active = inFront && !TestMode.isOn && UIApplication.shared.applicationState == .active
            if active && expressive.hapticsOn { haptics.start() } else { haptics.stop() }
            if active && expressive.voiceOn { voice.start(genome: life.genome) } else { voice.stop() }
            let asleep = life.state.activity == .sleep
            let music = ambient.music > 0.3 || ambient.beat != nil
            for cue in bodyModel.takeCues() {
                switch cue {
                case .pulse(let strength, let held) where held:
                    haptics.heartbeat(strength: strength)
                case .touched(.poke):
                    haptics.flutter()
                case .touched(.shake):
                    haptics.shiver(level: 1)
                case .jolt(let level):
                    haptics.shiver(level: level)
                default:
                    break
                }
                voice.hear(cue, asleep: asleep, music: music, time: bodyModel.time)
            }
            haptics.purr(level: bodyModel.strokeLevel)
        }

        /// The most recent imagined thought in the last few hundred events, if any.
        private static func latestThought(in life: Life) -> ThoughtCue? {
            for entry in life.log.suffix(400).reversed() {
                if case .imagined(let t) = entry.event {
                    return ThoughtCue(memoryRefs: t.memoryRefs, tone: t.tone, tick: entry.tick)
                }
            }
            return nil
        }
    }
}
