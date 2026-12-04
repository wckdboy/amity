import PhrenCore
import SwiftUI
import UIKit

/// The first screen, shown once: choose the moment it hatches from.
struct HatchView: View {
    @Environment(Store.self) private var store
    @State private var showingCamera = false

    private var cameraAvailable: Bool {
        UIImagePickerController.isSourceTypeAvailable(.camera)
    }

    var body: some View {
        VStack(spacing: 28) {
            Spacer()
            // The egg: a clear membrane with a larva curled inside, turning in its sleep.
            TimelineView(.animation) { timeline in
                World.egg(side: 220, time: timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 3600))
            }
            .frame(width: 220, height: 220)
            .accessibilityHidden(true)
            Text("Show it a moment.")
                .accessibilityIdentifier("phren.hatch.prompt")
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.6))
            Spacer()
            if TestMode.isOn {
                // Test mode never opens the camera: it hatches from the time and a fixed palette.
                Button("Hatch from right now") { store.hatch(from: TestMode.fixedMoment()) }
                    .buttonStyle(.plain)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.white.opacity(0.8))
                    .accessibilityIdentifier("phren.hatch.now")
            } else if cameraAvailable {
                Button("Open the camera") { showingCamera = true }
                    .buttonStyle(.plain)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.white.opacity(0.8))
            } else {
                Button("Hatch from right now") {
                    store.hatch(from: MomentCapture.timeOnly())
                }
                .buttonStyle(.plain)
                .font(.footnote.weight(.medium))
                .foregroundStyle(.white.opacity(0.8))
            }
            Text("It keeps the colors and the time, never the picture.")
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.35))
                .padding(.bottom, 24)
        }
        .padding(.horizontal, 16)
        .fullScreenCover(isPresented: $showingCamera) {
            CameraCapture { image in
                showingCamera = false
                if let image { store.hatch(from: MomentCapture.moment(from: image)) }
            }
            .ignoresSafeArea()
        }
    }
}

/// Takes one photo with the system camera. The image is used in memory and dropped.
struct CameraCapture: UIViewControllerRepresentable {
    let done: (UIImage?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.cameraCaptureMode = .photo
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(done: done) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let done: (UIImage?) -> Void
        init(done: @escaping (UIImage?) -> Void) { self.done = done }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            done(info[.originalImage] as? UIImage)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            done(nil)
        }
    }
}

/// Reduces a photo to the derived signals a Phren is allowed to keep.
enum MomentCapture {
    static func timeOnly() -> Moment {
        Moment(
            unixTime: Int64(Date().timeIntervalSince1970),
            utcOffsetSeconds: Int32(TimeZone.current.secondsFromGMT()))
    }

    static func moment(from image: UIImage) -> Moment {
        var moment = timeOnly()
        let (palette, brightness) = palette(of: image)
        moment.palette = palette
        moment.brightness = brightness
        return moment
    }

    /// Dominant colors by hue, from a 32×32 reduction of the image.
    static func palette(of image: UIImage) -> ([Moment.Swatch], Double?) {
        let side = 32
        guard let cg = image.cgImage else { return ([], nil) }
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard
                let ctx = CGContext(
                    data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                    bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return ([], nil) }

        let bins = 12
        var weight = [Double](repeating: 0, count: bins)
        var sumX = [Double](repeating: 0, count: bins)
        var sumY = [Double](repeating: 0, count: bins)
        var sumS = [Double](repeating: 0, count: bins)
        var sumB = [Double](repeating: 0, count: bins)
        var count = [Double](repeating: 0, count: bins)
        var totalBrightness = 0.0
        let n = side * side

        for i in 0..<n {
            let color = UIColor(
                red: CGFloat(pixels[i * 4]) / 255, green: CGFloat(pixels[i * 4 + 1]) / 255,
                blue: CGFloat(pixels[i * 4 + 2]) / 255, alpha: 1)
            var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            color.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
            totalBrightness += Double(b)
            let bin = min(Int(h * CGFloat(bins)), bins - 1)
            let w = Double(s * b) + 0.02
            weight[bin] += w
            // Hue is circular: average it as an angle.
            sumX[bin] += cos(Double(h) * 2 * .pi) * w
            sumY[bin] += sin(Double(h) * 2 * .pi) * w
            sumS[bin] += Double(s)
            sumB[bin] += Double(b)
            count[bin] += 1
        }

        let total = weight.reduce(0, +)
        let ranked = (0..<bins).sorted { weight[$0] > weight[$1] }
        var swatches: [Moment.Swatch] = []
        for bin in ranked.prefix(3) where weight[bin] / total > 0.05 && count[bin] > 0 {
            var hue = atan2(sumY[bin], sumX[bin]) / (2 * .pi)
            if hue < 0 { hue += 1 }
            swatches.append(
                .init(
                    hue: (hue * 1000).rounded() / 1000,
                    saturation: ((sumS[bin] / count[bin]) * 1000).rounded() / 1000,
                    brightness: ((sumB[bin] / count[bin]) * 1000).rounded() / 1000,
                    weight: ((weight[bin] / total) * 1000).rounded() / 1000))
        }
        return (swatches, ((totalBrightness / Double(n)) * 1000).rounded() / 1000)
    }
}
