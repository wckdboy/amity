import CoreLocation
import Foundation

/// A coarse location while the app is open, for place and weather. When-in-use only, reduced
/// accuracy, one fix at a time on request. Coordinates stay in memory and are never stored.
@MainActor
final class LocationFix: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var fix: (coordinate: CLLocationCoordinate2D, date: Date)?
    private var authorizing: [CheckedContinuation<Bool, Never>] = []
    private var locating: [CheckedContinuation<CLLocationCoordinate2D?, Never>] = []

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyReduced
    }

    private var allowed: Bool? {
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways: true
        case .denied, .restricted: false
        case .notDetermined: nil
        @unknown default: false
        }
    }

    /// Whether location may be used, asking the first time.
    func authorize() async -> Bool {
        if let allowed { return allowed }
        return await withCheckedContinuation { done in
            authorizing.append(done)
            if authorizing.count == 1 { manager.requestWhenInUseAuthorization() }
        }
    }

    /// A coarse coordinate no older than `maxAge`, or nil if none can be had.
    func current(maxAge: TimeInterval = 30 * 60) async -> CLLocationCoordinate2D? {
        if let fix, Date().timeIntervalSince(fix.date) < maxAge { return fix.coordinate }
        guard allowed == true else { return nil }
        return await withCheckedContinuation { done in
            locating.append(done)
            if locating.count == 1 { manager.requestLocation() }
        }
    }

    /// Forgets the fix when the senses stop, and answers anyone still waiting.
    func reset() {
        fix = nil
        if !locating.isEmpty { manager.stopUpdatingLocation() }
        finishLocating(nil)
    }

    private func finishLocating(_ coordinate: CLLocationCoordinate2D?) {
        let waiting = locating
        locating.removeAll()
        for w in waiting { w.resume(returning: coordinate) }
    }

    // Delegate calls arrive on the main thread, where the manager was made.

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated {
            guard let allowed else { return }
            let waiting = authorizing
            authorizing.removeAll()
            for w in waiting { w.resume(returning: allowed) }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let coordinate = locations.last?.coordinate else { return }
        MainActor.assumeIsolated {
            fix = (coordinate, Date())
            finishLocating(coordinate)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) {
        MainActor.assumeIsolated { finishLocating(nil) }
    }
}
