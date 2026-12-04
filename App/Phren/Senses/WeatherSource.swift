import CoreLocation
import Foundation
import PhrenCore
import WeatherKit

/// The weather where the phone is, from WeatherKit. Level is a temperature band from -10 °C (0)
/// to 35 °C (1).
///
/// This is the one sense that leaves the device: WeatherKit sends the coarse location to Apple.
/// It asks at most every 30 minutes while the app is open, and keeps only the derived reading.
@MainActor
final class WeatherSource: SenseSource {
    let channels: [Sense.Channel] = [.weather]
    private var loop: Task<Void, Never>?
    private weak var hub: SensorHub?

    private static let every: TimeInterval = 30 * 60
    private static let lastKey = "senses.weather.last"

    func start(_ channels: Set<Sense.Channel>, hub: SensorHub) async {
        self.hub = hub
        guard await hub.location.authorize() else {
            if self.hub != nil { hub.report(.weather, .notAllowed) }
            return
        }
        guard self.hub != nil else { return }
        hub.report(.weather, .on)
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.look()
                try? await Task.sleep(for: .seconds(Self.every))
            }
        }
    }

    func stop() {
        loop?.cancel()
        loop = nil
        hub = nil
    }

    /// The last reading and when it was made: derived values only, so the 30-minute limit holds
    /// across launches.
    private struct Reading: Codable {
        var kind: String
        var level: Double
        var date: Date
    }

    private func look() async {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: Self.lastKey),
            let last = try? JSONDecoder().decode(Reading.self, from: data),
            Date().timeIntervalSince(last.date) < Self.every
        {
            hub?.receive(Sense(.weather, last.kind, level: last.level))
            return
        }
        guard let hub, let coordinate = await hub.location.current(maxAge: Self.every) else { return }
        let place = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        do {
            let now = try await WeatherService.shared.weather(for: place, including: .current)
            guard self.hub != nil else { return }
            let celsius = now.temperature.converted(to: .celsius).value
            let reading = Reading(
                kind: Self.kind(now.condition), level: (celsius + 10) / 45, date: Date())
            if let data = try? JSONEncoder().encode(reading) { defaults.set(data, forKey: Self.lastKey) }
            hub.report(.weather, .on)
            hub.receive(Sense(.weather, reading.kind, level: reading.level))
        } catch {
            // No entitlement, no network, or the service said no. Quietly nothing.
            self.hub?.report(.weather, .unavailable)
        }
    }

    static func kind(_ condition: WeatherCondition) -> String {
        switch condition {
        case .clear, .mostlyClear, .hot:
            "clear"
        case .partlyCloudy, .mostlyCloudy, .cloudy:
            "cloudy"
        case .drizzle, .rain, .heavyRain, .sunShowers, .freezingDrizzle, .freezingRain, .hail:
            "rain"
        case .snow, .heavySnow, .flurries, .sunFlurries, .sleet, .wintryMix, .blizzard, .blowingSnow, .frigid:
            "snow"
        case .thunderstorms, .isolatedThunderstorms, .scatteredThunderstorms, .strongStorms, .tropicalStorm,
            .hurricane:
            "storm"
        case .foggy, .haze, .smoky, .blowingDust:
            "fog"
        case .breezy, .windy:
            "wind"
        @unknown default:
            "cloudy"
        }
    }
}
