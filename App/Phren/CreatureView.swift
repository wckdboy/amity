import MetalKit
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

    func makeCoordinator() -> Coordinator {
        Coordinator(store: store, senses: senses, bodyModel: bodyModel, expressive: expressive)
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
        let renderer: Renderer?
        private let haptics = Haptics()
        private let voice = Voice()
        private var inFront = true
        private var observers: [NSObjectProtocol] = []
        private var thoughtScannedAt = -1

        init(store: Store, senses: SensorHub, bodyModel: BodyModel, expressive: Expressive) {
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
                MainActor.assumeIsolated { self?.inFront = false; self?.quiet() }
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
            bodyModel.update(to: now, state: life.state, genome: life.genome)
            express(life: life, ambient: ambient)
            expressive.observe(bodyModel.expression, ambient: ambient, now: now)
            renderer.encode(commandBuffer, state: life.state, genome: life.genome, body: bodyModel, output: drawable.texture)
            commandBuffer.present(drawable)
            commandBuffer.commit()
        }

        /// The body's cues, felt and heard.
        private func express(life: Life, ambient: Ambient) {
            let active = inFront && UIApplication.shared.applicationState == .active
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
