@preconcurrency import AVFoundation
import Foundation
import ImageIO
import PhrenCore
import Vision

/// Light (`light`) and a face in front of the screen (`presence`), from the front camera.
///
/// Where the phone has a TrueDepth camera (and face tracking is on), ARKit face tracking sees the
/// face: presence, and live for the body only, where the person looks, a smile, surprise and
/// blinks (`FaceTracker`). Otherwise a small, slow stream: the lowest preset at about eight frames
/// a second, with Vision for a face. Either way each frame is reduced to a few numbers and
/// dropped. No frame is kept, copied or stored.
@MainActor
final class CameraSource: SenseSource {
    let channels: [Sense.Channel] = [.light, .presence]
    private var eye: Eye?
    private var tracker: FaceTracker?
    /// Glances per eighth of a second: 1 from the plain camera, 2 from the face tracker.
    private var pace = 1
    private weak var hub: SensorHub?
    private var wanted: Set<Sense.Channel> = []
    private var brightness: Double?
    private var faceFrames = 0
    private var awayFrames = 0
    private var attention = 0.0

    func start(_ channels: Set<Sense.Channel>, hub: SensorHub) async {
        self.hub = hub
        wanted = channels
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: break
        case .notDetermined:
            let allowed = await AVCaptureDevice.requestAccess(for: .video)
            guard self.hub != nil else { return }
            if !allowed { return report(.notAllowed) }
        default: return report(.notAllowed)
        }
        if channels.contains(.presence) && hub.faceTracking && FaceTracker.supported {
            let tracker = FaceTracker(sight: { [weak self] glance in
                Task { @MainActor in self?.saw(glance) }
            })
            tracker.run()
            self.tracker = tracker
            pace = 2
            return report(.on)
        }
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) else {
            return report(.unavailable)
        }
        let eye = Eye(
            seeFaces: channels.contains(.presence),
            sight: { [weak self] glance in
                Task { @MainActor in self?.saw(glance) }
            })
        guard eye.configure(device) else { return report(.unavailable) }
        self.eye = eye
        eye.run()
        report(.on)
    }

    func stop() {
        eye?.halt()
        eye = nil
        tracker?.halt()
        tracker = nil
        pace = 1
        hub = nil
        brightness = nil
        faceFrames = 0
        awayFrames = 0
        attention = 0
    }

    private func report(_ status: SensorHub.Status) {
        for c in wanted { hub?.report(c, status) }
    }

    private func saw(_ glance: Glance) {
        guard let hub else { return }
        if wanted.contains(.light) {
            // Smooth over a second or so: auto-exposure and a passing hand shouldn't flicker.
            let b = brightness.map { $0 + (glance.brightness - $0) * 0.15 / Double(pace) } ?? glance.brightness
            brightness = b
            hub.receive(Sense(.light, Self.lightKind(b), level: b))
        }
        if wanted.contains(.presence) {
            if glance.face {
                faceFrames += 1
                awayFrames = 0
                attention += (glance.attention - attention) * 0.3
            } else {
                awayFrames += 1
                faceFrames = 0
                attention *= 0.8
            }
            // About a second of agreement before a face arrives or leaves.
            // Live, for the body: the face's expression, while there is one.
            hub.updateLive { a in
                a.gaze = glance.face ? glance.gaze : nil
                a.smile = glance.face ? glance.smile : 0
                a.surprise = glance.face ? glance.surprise : 0
                a.blink = glance.face ? glance.blink : 0
            }
            if faceFrames == 6 * pace || (faceFrames > 6 * pace && faceFrames % (8 * pace) == 0) {
                hub.updateFace(true)
                hub.receive(Sense(.presence, "face", level: attention))
            } else if awayFrames == 10 * pace {
                hub.updateFace(false)
                hub.receive(Sense(.presence, "away", level: 0))
            }
        }
    }

    /// Brightness in [0, 1] is scene brightness on a log scale (see `Eye`).
    static func lightKind(_ brightness: Double) -> String {
        switch brightness {
        case ..<0.2: "dark"
        case ..<0.4: "dim"
        case ..<0.62: "room"
        case ..<0.82: "bright"
        default: "sun"
        }
    }
}

/// What one frame was reduced to.
struct Glance: Sendable {
    /// Scene brightness in [0, 1].
    var brightness: Double
    var face: Bool
    /// How squarely and closely a face looks at the screen, in [0, 1].
    var attention: Double
    /// TrueDepth only: where on the screen the person looks (x right, y up, -1...1), and their
    /// smile, surprise and blink, 0...1.
    var gaze: SIMD2<Double>?
    var smile = 0.0
    var surprise = 0.0
    var blink = 0.0
}

/// Owns the capture session on its own queue. Frames arrive there, are measured, and are gone.
private final class Eye: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    // The session and output are configured before `run` and then only touched on `queue`.
    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "phren.senses.eye", qos: .utility)
    private let seeFaces: Bool
    private let sight: @Sendable (Glance) -> Void
    private let faces = VNDetectFaceRectanglesRequest()
    private var lastLook = CMTime.invalid

    init(seeFaces: Bool, sight: @escaping @Sendable (Glance) -> Void) {
        self.seeFaces = seeFaces
        self.sight = sight
        faces.revision = VNDetectFaceRectanglesRequestRevision3
    }

    func configure(_ device: AVCaptureDevice) -> Bool {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        if session.canSetSessionPreset(.low) { session.sessionPreset = .low }
        guard let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else { return false }
        session.addInput(input)
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        ]
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddOutput(output) else { return false }
        session.addOutput(output)
        // About eight frames a second, if the camera allows a rate that slow.
        let slow = CMTime(value: 1, timescale: 8)
        if (try? device.lockForConfiguration()) != nil {
            let ranges = device.activeFormat.videoSupportedFrameRateRanges
            if ranges.contains(where: { $0.minFrameDuration <= slow && slow <= $0.maxFrameDuration }) {
                device.activeVideoMinFrameDuration = slow
                device.activeVideoMaxFrameDuration = slow
            }
            device.unlockForConfiguration()
        }
        return true
    }

    func run() {
        queue.async { [session] in session.startRunning() }
    }

    func halt() {
        queue.async { [session] in
            session.stopRunning()
            for output in session.outputs { session.removeOutput(output) }
            for input in session.inputs { session.removeInput(input) }
        }
    }

    func captureOutput(
        _ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection
    ) {
        // If the camera would not slow down, look at no more than about eight frames a second.
        let when = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        if lastLook.isValid, CMTimeGetSeconds(CMTimeSubtract(when, lastLook)) < 0.11 { return }
        lastLook = when
        guard let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let exif = CMGetAttachment(sampleBuffer, key: kCGImagePropertyExifDictionary, attachmentModeOut: nil)
            as? [String: Any]
        let brightness = Exposure.brightness(pixels, exif: exif)
        var face = false
        var attention = 0.0
        if seeFaces {
            let handler = VNImageRequestHandler(cvPixelBuffer: pixels, orientation: .leftMirrored)
            if (try? handler.perform([faces])) != nil, let best = faces.results?.max(by: { area($0) < area($1) }) {
                face = true
                // Close and facing the screen is full attention; turned away or far is little.
                let size = min(max((Double(best.boundingBox.width) - 0.12) / 0.38, 0), 1)
                let yaw = abs(best.yaw?.doubleValue ?? 0)
                let facing = max(1 - yaw / (.pi / 2), 0)
                attention = min(max(0.25 + 0.75 * size, 0), 1) * facing
            }
        }
        sight(Glance(brightness: brightness, face: face, attention: attention))
    }

    private func area(_ o: VNFaceObservation) -> CGFloat { o.boundingBox.width * o.boundingBox.height }
}

/// Scene brightness from a camera frame, shared by the plain front camera and the TrueDepth face
/// sense. Reads a sparse grid of luma and the frame's exposure metadata; keeps nothing.
enum Exposure {
    /// Scene brightness from the frame's mean luma and the exposure that produced it.
    ///
    /// Auto-exposure pulls every frame towards mid-grey, so luma alone can't tell a dim room from
    /// noon. The exposure time, gain and aperture from the frame's metadata undo that: together
    /// they give an exposure value (EV at ISO 100), mapped from about 0 (night indoors) to 16
    /// (sunlight). Without metadata it falls back to luma alone.
    static func brightness(_ pixels: CVPixelBuffer, exif: [String: Any]?) -> Double {
        let luma = meanLuma(pixels)
        guard
            let exif,
            let time = (exif[kCGImagePropertyExifExposureTime as String] as? NSNumber)?.doubleValue,
            let fNumber = (exif[kCGImagePropertyExifFNumber as String] as? NSNumber)?.doubleValue,
            let iso = (exif[kCGImagePropertyExifISOSpeedRatings as String] as? [NSNumber])?.first?.doubleValue,
            time > 0, fNumber > 0, iso > 0
        else { return luma }
        let ev100 = log2(fNumber * fNumber / time) - log2(iso / 100) + log2(max(luma, 0.01) / 0.18)
        return min(max(ev100 / 16, 0), 1)
    }

    /// Mean of a sparse grid of luma samples (about one in every 64 pixels).
    private static func meanLuma(_ pixels: CVPixelBuffer) -> Double {
        CVPixelBufferLockBaseAddress(pixels, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
        guard CVPixelBufferGetPlaneCount(pixels) > 0,
            let base = CVPixelBufferGetBaseAddressOfPlane(pixels, 0)
        else { return 0 }
        let width = CVPixelBufferGetWidthOfPlane(pixels, 0)
        let height = CVPixelBufferGetHeightOfPlane(pixels, 0)
        let stride = CVPixelBufferGetBytesPerRowOfPlane(pixels, 0)
        let bytes = base.assumingMemoryBound(to: UInt8.self)
        var sum = 0
        var count = 0
        for y in Swift.stride(from: 0, to: height, by: 8) {
            for x in Swift.stride(from: 0, to: width, by: 8) {
                sum += Int(bytes[y * stride + x])
                count += 1
            }
        }
        return count > 0 ? Double(sum) / Double(count) / 255 : 0
    }
}
