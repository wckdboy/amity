import SwiftUI

/// The SwiftUI side of the world: before hatching, the egg. Everything after hatching is drawn by
/// the 3D `Renderer`.
///
/// Shared with the offscreen harness in `App/Snapshot`, so it must stay free of UIKit.
@MainActor
enum World {
    /// Where the SwiftUI shaders come from. The app uses the default library; tools may load another.
    static var shaders: ShaderLibrary = .default

    /// The unhatched egg at a moment in time, in a square frame of `side` points.
    static func egg(side: CGFloat, time: Double) -> some View {
        Rectangle()
            .colorEffect(shaders.egg(.float4(0, 0, side, side), .float(time)))
            .frame(width: side, height: side)
    }
}
