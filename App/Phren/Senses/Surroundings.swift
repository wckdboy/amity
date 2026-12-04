@preconcurrency import AVFoundation
import CoreLocation
import CoreMotion
import Foundation
import UIKit

/// The phone's surroundings, live, for the body only: the air pressure's trend and climbing (the
/// barometer), which way the phone faces (the compass), the screen's brightness, Low Power Mode,
/// how hot the phone is, headphones, all reduced to a few numbers in `SensorHub.live`. None of it
/// becomes an event or is stored, and nothing leaves the phone.
///
/// It asks for no permission: the barometer runs only once Motion & Fitness is allowed (the motion
/// sense asks), and the compass reads magnetic heading, which needs none.
@MainActor
final class Surroundings: NSObject, CLLocationManagerDelegate {
    private weak var hub: SensorHub?
    private let altimeter = CMAltimeter()
    private var compass: CLLocationManager?
    private var observers: [NSObjectProtocol] = []
    /// Pressure samples (seconds, hPa) and altitude samples (seconds, metres), a few minutes.
    private var pressure: [(Double, Double)] = []
    private var altitude: [(Double, Double)] = []
    private var started = false

    func start(hub: SensorHub, barometer: Bool, compass wantCompass: Bool) {
        guard !started else { return }
        started = true
        self.hub = hub
        if barometer && CMAltimeter.isRelativeAltitudeAvailable() && CMAltimeter.authorizationStatus() == .authorized {
            altimeter.startRelativeAltitudeUpdates(to: .main) { [weak self] data, _ in
                guard let data else { return }
                let kPa = data.pressure.doubleValue, metres = data.relativeAltitude.doubleValue
                MainActor.assumeIsolated { self?.air(kPa: kPa, metres: metres) }
            }
        }
        if wantCompass && CLLocationManager.headingAvailable() {
            let m = CLLocationManager()
            m.headingFilter = 4
            m.delegate = self
            m.startUpdatingHeading()
            compass = m
        }
        let center = NotificationCenter.default
        let watch: [Notification.Name] = [
            UIScreen.brightnessDidChangeNotification, .NSProcessInfoPowerStateDidChange,
            ProcessInfo.thermalStateDidChangeNotification, AVAudioSession.routeChangeNotification,
        ]
        for name in watch {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.read() }
            })
        }
        read()
    }

    func stop() {
        guard started else { return }
        started = false
        altimeter.stopRelativeAltitudeUpdates()
        compass?.stopUpdatingHeading()
        compass?.delegate = nil
        compass = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        pressure.removeAll()
        altitude.removeAll()
        hub = nil
    }

    /// The things that change only now and then.
    private func read() {
        guard let hub else { return }
        let screen = UIApplication.shared.connectedScenes.lazy.compactMap { ($0 as? UIWindowScene)?.screen }.first
        let brightness = Double(screen?.brightness ?? 0.5)
        let info = ProcessInfo.processInfo
        let thermal: Double = switch info.thermalState {
        case .nominal: 0
        case .fair: 0.3
        case .serious: 0.7
        case .critical: 1
        @unknown default: 0
        }
        let listening: Set<AVAudioSession.Port> = [.headphones, .bluetoothA2DP, .bluetoothLE, .bluetoothHFP, .usbAudio]
        let outputs: [AVAudioSessionPortDescription] = AVAudioSession.sharedInstance().currentRoute.outputs
        let headphones: Bool = outputs.contains { (port: AVAudioSessionPortDescription) -> Bool in listening.contains(port.portType) }
        let lowPower = info.isLowPowerModeEnabled
        hub.updateLive { a in
            a.screenBrightness = brightness
            a.lowPower = lowPower
            a.thermal = thermal
            a.headphones = headphones
        }
    }

    /// The barometer: the pressure's trend over the last few minutes, in hPa an hour, and how far
    /// it climbed over the last minute.
    private func air(kPa: Double, metres: Double) {
        guard let hub else { return }
        let now = ProcessInfo.processInfo.systemUptime
        pressure.append((now, kPa * 10))
        altitude.append((now, metres))
        pressure.removeAll { now - $0.0 > 600 }
        altitude.removeAll { now - $0.0 > 60 }
        var trend = 0.0
        if let first = pressure.first, now - first.0 > 90 {
            // Least-squares slope.
            let n = Double(pressure.count)
            let mt = pressure.reduce(0) { $0 + $1.0 } / n, mp = pressure.reduce(0) { $0 + $1.1 } / n
            let cov = pressure.reduce(0) { $0 + ($1.0 - mt) * ($1.1 - mp) }
            let varT = pressure.reduce(0) { $0 + ($1.0 - mt) * ($1.0 - mt) }
            trend = varT > 0 ? cov / varT * 3600 : 0
        }
        let climb = (altitude.last?.1 ?? 0) - (altitude.first?.1 ?? 0)
        hub.updateLive { a in
            a.pressureTrend = min(max(trend, -10), 10)
            a.climb = climb
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
        guard newHeading.headingAccuracy >= 0 else { return }
        let degrees = newHeading.magneticHeading
        MainActor.assumeIsolated { hub?.updateLive { $0.heading = degrees } }
    }

    nonisolated func locationManagerShouldDisplayHeadingCalibration(_ manager: CLLocationManager) -> Bool { false }
}
