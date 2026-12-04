import ARKit
import Foundation

/// The face in front of the screen, from the TrueDepth camera through ARKit face tracking.
///
/// Each frame is reduced on ARKit's delegate queue, about sixteen times a second, to a `Glance`:
/// scene brightness, whether a face is there and attends, where it looks on the screen, and how
/// much it smiles, is surprised or blinks. The frame, the face mesh and the depth data are never
/// kept, copied or stored; only presence (face, away) and light become events, the rest is live
/// for the body.
final class FaceTracker: NSObject, ARSessionDelegate, @unchecked Sendable {
    // The session is configured on the main actor before `run`; afterwards ARKit calls back on
    // `queue` only, and `halt` pauses it.
    private let session = ARSession()
    private let queue = DispatchQueue(label: "phren.senses.face", qos: .utility)
    private let sight: @Sendable (Glance) -> Void
    private var lastLook: TimeInterval = 0

    static var supported: Bool { ARFaceTrackingConfiguration.isSupported }

    init(sight: @escaping @Sendable (Glance) -> Void) {
        self.sight = sight
        super.init()
        session.delegateQueue = queue
        session.delegate = self
    }

    private var configuration: ARFaceTrackingConfiguration {
        let c = ARFaceTrackingConfiguration()
        c.maximumNumberOfTrackedFaces = 1
        c.isLightEstimationEnabled = true
        c.isWorldTrackingEnabled = false
        // The slowest format the camera offers: fewer frames, less heat.
        if let slow = ARFaceTrackingConfiguration.supportedVideoFormats.min(by: { $0.framesPerSecond < $1.framesPerSecond }) {
            c.videoFormat = slow
        }
        return c
    }

    func run() {
        session.run(configuration, options: [.resetTracking, .removeExistingAnchors])
    }

    func halt() {
        session.pause()
    }

    // MARK: ARSessionDelegate (on `queue`)

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        guard frame.timestamp - lastLook >= 0.06 else { return }
        lastLook = frame.timestamp
        let brightness = Exposure.brightness(frame.capturedImage, exif: frame.exifData)
        var glance = Glance(brightness: brightness, face: false, attention: 0)
        if let face = frame.anchors.lazy.compactMap({ $0 as? ARFaceAnchor }).first, face.isTracked {
            Self.read(face, camera: frame.camera, into: &glance)
        }
        sight(glance)
    }

    func sessionInterruptionEnded(_ session: ARSession) {
        session.run(configuration, options: [.resetTracking, .removeExistingAnchors])
    }

    /// Presence, attention, gaze on the screen and the expression, from one face anchor.
    private static func read(_ face: ARFaceAnchor, camera: ARCamera, into g: inout Glance) {
        g.face = true
        let view = camera.viewMatrix(for: .portrait)
        let toCamera = view * face.transform
        let p = SIMD3<Float>(toCamera.columns.3.x, toCamera.columns.3.y, toCamera.columns.3.z)
        // The face's forward axis, in camera space: toward the phone is +z.
        let forward = SIMD3<Float>(toCamera.columns.2.x, toCamera.columns.2.y, toCamera.columns.2.z)
        let distance = Double(simd_length(p))
        let near = min(max((0.65 - distance) / 0.4, 0), 1)
        let facing = Double(max(forward.z, 0))
        g.attention = min(max(0.25 + 0.75 * near, 0), 1) * facing

        // Gaze: from between the eyes along the look direction, to the plane of the screen.
        let look = face.lookAtPoint
        let dirFace = SIMD4<Float>(look.x, look.y, look.z, 0)
        let d4 = toCamera * dirFace
        let d = simd_normalize(SIMD3<Float>(d4.x, d4.y, d4.z))
        if d.z > 0.2 {
            let t = -p.z / d.z
            let hitX = p.x + d.x * t, hitY = p.y + d.y * t
            // The lens sits at the top centre; the screen is about 7.7 by 16 cm below it.
            // Unverified on hardware: the sign of x for the mirrored front camera.
            let x = Double(hitX) / 0.0385
            let y = (Double(hitY) + 0.085) / 0.08
            g.gaze = SIMD2(min(max(x, -1.5), 1.5), min(max(y, -1.5), 1.5))
        }

        let shapes = face.blendShapes
        func v(_ k: ARFaceAnchor.BlendShapeLocation) -> Double { shapes[k]?.doubleValue ?? 0 }
        g.smile = (v(.mouthSmileLeft) + v(.mouthSmileRight)) / 2
        g.surprise = min(v(.browInnerUp), 1) * 0.6 + min(v(.jawOpen) * 1.4, 1) * 0.4
        g.blink = min(v(.eyeBlinkLeft), v(.eyeBlinkRight))
    }
}
