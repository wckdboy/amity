import Foundation
import PhrenCore
import UIKit

/// The phone's energy: charging, full, low or draining. Level is the battery level.
@MainActor
final class PowerSource: SenseSource {
    let channels: [Sense.Channel] = [.power]
    private var observers: [NSObjectProtocol] = []
    private weak var hub: SensorHub?

    func start(_ channels: Set<Sense.Channel>, hub: SensorHub) async {
        self.hub = hub
        let device = UIDevice.current
        device.isBatteryMonitoringEnabled = true
        guard device.batteryState != .unknown else {
            // The simulator, or a phone that won't say.
            device.isBatteryMonitoringEnabled = false
            hub.report(.power, .unavailable)
            return
        }
        hub.report(.power, .on)
        let center = NotificationCenter.default
        for name in [UIDevice.batteryStateDidChangeNotification, UIDevice.batteryLevelDidChangeNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.read() }
            })
        }
        read()
    }

    func stop() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        if hub != nil { UIDevice.current.isBatteryMonitoringEnabled = false }
        hub = nil
    }

    private func read() {
        let device = UIDevice.current
        let level = Double(max(device.batteryLevel, 0))
        let kind: String
        switch device.batteryState {
        case .charging: kind = "charging"
        case .full: kind = "full"
        case .unplugged: kind = level < 0.2 ? "low" : "draining"
        case .unknown: return
        @unknown default: return
        }
        // Live, for the body: plugged in, it basks.
        let charging = device.batteryState == .charging || device.batteryState == .full
        hub?.updateLive { $0.charging = charging }
        hub?.receive(Sense(.power, kind, level: level))
    }
}

/// Something right against the screen. Off by default: iOS blanks the screen while it is covered.
@MainActor
final class ProximitySource: SenseSource {
    let channels: [Sense.Channel] = [.proximity]
    private var observer: NSObjectProtocol?
    private weak var hub: SensorHub?

    func start(_ channels: Set<Sense.Channel>, hub: SensorHub) async {
        self.hub = hub
        let device = UIDevice.current
        device.isProximityMonitoringEnabled = true
        // Stays false on a device (or simulator) without the sensor.
        guard device.isProximityMonitoringEnabled else {
            hub.report(.proximity, .unavailable)
            return
        }
        hub.report(.proximity, .on)
        observer = NotificationCenter.default.addObserver(
            forName: UIDevice.proximityStateDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.read() }
        }
        read()
    }

    func stop() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        if hub != nil { UIDevice.current.isProximityMonitoringEnabled = false }
        hub = nil
    }

    private func read() {
        let near = UIDevice.current.proximityState
        hub?.receive(Sense(.proximity, near ? "near" : "clear", level: near ? 1 : 0))
    }
}
