import MetalKit
import PhrenCore
import SwiftUI

/// The creature's 3D world: an `MTKView` driven at the display's rate (up to 120 Hz), drawn by the
/// shared `Renderer`. It reads the store's life and the body model; it never writes either.
/// Touches are handled by SwiftUI above it.
struct CreatureView: UIViewRepresentable {
    let store: Store
    let bodyModel: BodyModel
    /// Camera tilt for parallax, from the phone's gravity later; zero for now.
    var cameraTilt: CGVector = .zero

    func makeCoordinator() -> Coordinator { Coordinator(store: store, bodyModel: bodyModel) }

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

    func updateUIView(_ view: MTKView, context: Context) {
        context.coordinator.cameraTilt = cameraTilt
    }

    @MainActor
    final class Coordinator: NSObject, MTKViewDelegate {
        let store: Store
        let bodyModel: BodyModel
        let renderer: Renderer?
        var cameraTilt = CGVector.zero

        init(store: Store, bodyModel: BodyModel) {
            self.store = store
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
            bodyModel.cameraTilt = cameraTilt
            bodyModel.update(to: Date(), state: life.state, genome: life.genome)
            renderer.encode(commandBuffer, life: life, body: bodyModel, output: drawable.texture)
            commandBuffer.present(drawable)
            commandBuffer.commit()
        }
    }
}
