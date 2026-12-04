import MetalKit
import PhrenCore
import SwiftUI

/// The creature's 3D world: an `MTKView` driven at the display's rate (up to 120 Hz), drawn by the
/// shared `Renderer`. It reads the store's life, the body model and the sensor hub's live values;
/// it never writes creature state. Touches are handled by SwiftUI above it.
struct CreatureView: UIViewRepresentable {
    let store: Store
    let senses: SensorHub
    let bodyModel: BodyModel

    func makeCoordinator() -> Coordinator { Coordinator(store: store, senses: senses, bodyModel: bodyModel) }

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
        let renderer: Renderer?

        init(store: Store, senses: SensorHub, bodyModel: BodyModel) {
            self.store = store
            self.senses = senses
            self.bodyModel = bodyModel
            if let device = MTLCreateSystemDefaultDevice(), let library = device.makeDefaultLibrary() {
                renderer = try? Renderer(device: device, library: library, outputFormat: .bgra8Unorm)
            } else {
                renderer = nil
            }
        }

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

        func draw(in view: MTKView) {
            guard let renderer, let life = store.life, let drawable = view.currentDrawable,
                  let commandBuffer = renderer.makeCommandBuffer() else { return }
            let size = view.drawableSize
            bodyModel.aspect = Float(size.width / max(size.height, 1))
            // The phone's live senses, as plain numbers: tilt, shake, sound, a face. View only.
            bodyModel.ambient = Ambient(gravity: senses.gravity, shake: senses.userAcceleration,
                                        loudness: senses.loudness, face: senses.facePresent)
            bodyModel.update(to: Date(), state: life.state, genome: life.genome)
            renderer.encode(commandBuffer, state: life.state, genome: life.genome, body: bodyModel, output: drawable.texture)
            commandBuffer.present(drawable)
            commandBuffer.commit()
        }
    }
}
