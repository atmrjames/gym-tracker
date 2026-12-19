import CoreLocation
import HealthKit
import SwiftData
import WeatherKit
import GymCore
import GymStore

/// The outside temperature and humidity when a workout starts (James, 11 Dec: "how hot and humid was it").
/// One location fix while the app is in use, then WeatherKit; nothing else is kept. If it couldn't be had at the
/// start, the summary tries again with the hour the workout started.
@MainActor
enum WorkoutWeather {
    /// At Start: current conditions.
    static func record(_ workout: Workout, _ context: ModelContext) {
        Task {
            _ = await fill(workout, context)
            await WorkoutPlace.record(workout, context)
        }
    }

    /// Fills in a recent app workout's weather if it's missing. Returns why it couldn't, for the summary to show;
    /// nil when it's there, or the workout is too old or imported (no point asking where it was).
    static func fill(_ workout: Workout, _ context: ModelContext) async -> String? {
        // Workouts from before conditions were kept get them too.
        guard workout.temperatureC == nil || workout.weatherSymbol == nil, workout.sourceRaw == WorkoutSource.app.rawValue || workout.sourceRaw == WorkoutSource.plan.rawValue,
              let started = workout.startedAt, started > .now.addingTimeInterval(-2 * 86_400) else { return nil }
        guard let location = await location() else {
            return "No location. Allow it in Settings › Gym › Location (While Using)."
        }
        do {
            let c = try await conditions(at: location, on: started)
            workout.temperatureC = c.temperature
            workout.humidity = c.humidity
            workout.weatherCondition = c.condition
            workout.weatherSymbol = c.symbol
            try? context.save()
            Exporter.shared.schedule()
            return nil
        } catch {
            return "Unavailable: \(error.localizedDescription)"
        }
    }

    /// Current conditions within 15 minutes of the start, else the forecast hour nearest it.
    static func conditions(at location: CLLocation, on date: Date) async throws
        -> (temperature: Double, humidity: Double, condition: String, symbol: String) {
        if abs(date.timeIntervalSinceNow) < 15 * 60 {
            let c = try await WeatherService.shared.weather(for: location, including: .current)
            return (c.temperature.converted(to: .celsius).value, c.humidity, c.condition.description, c.symbolName)
        }
        let hours = try await WeatherService.shared.weather(
            for: location, including: .hourly(startDate: date.addingTimeInterval(-3600), endDate: date.addingTimeInterval(3600)))
        guard let h = hours.min(by: { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }) else {
            throw CocoaError(.featureUnsupported)
        }
        return (h.temperature.converted(to: .celsius).value, h.humidity, h.condition.description, h.symbolName)
    }

    /// One fix, asking for permission the first time; nil if refused or nothing within a minute (time to answer
    /// the permission prompt).
    static func location() async -> CLLocation? {
        // One fix serves the weather and the place at the start.
        if let last = lastFix, last.timestamp > .now.addingTimeInterval(-120) { return last }
        lastFix = await freshLocation()
        return lastFix
    }
    private static var lastFix: CLLocation?

    private static func freshLocation() async -> CLLocation? {
        let session = CLServiceSession(authorization: .whenInUse)
        defer { session.invalidate() }
        return await withTaskGroup(of: CLLocation?.self) { group in
            group.addTask {
                do {
                    for try await update in CLLocationUpdate.liveUpdates() {
                        if update.authorizationDenied || update.authorizationDeniedGlobally || update.authorizationRestricted { return nil }
                        if let l = update.location { return l }
                    }
                } catch {}
                return nil
            }
            group.addTask { try? await Task.sleep(for: .seconds(60)); return nil }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }
}

/// Health's weather conditions (saved with workouts by the Watch and other apps) as words and SF Symbols.
enum WeatherNames {
    static func of(_ c: HKWeatherCondition) -> (name: String, symbol: String)? {
        switch c {
        case .clear: ("Clear", "sun.max.fill")
        case .fair: ("Fair", "sun.min.fill")
        case .partlyCloudy: ("Partly Cloudy", "cloud.sun.fill")
        case .mostlyCloudy: ("Mostly Cloudy", "cloud.sun.fill")
        case .cloudy: ("Cloudy", "cloud.fill")
        case .foggy: ("Foggy", "cloud.fog.fill")
        case .haze: ("Haze", "sun.haze.fill")
        case .windy, .blustery: ("Windy", "wind")
        case .smoky: ("Smoky", "smoke.fill")
        case .dust: ("Dust", "sun.dust.fill")
        case .snow: ("Snow", "cloud.snow.fill")
        case .hail: ("Hail", "cloud.hail.fill")
        case .sleet, .mixedRainAndSleet, .mixedSnowAndSleet: ("Sleet", "cloud.sleet.fill")
        case .freezingDrizzle, .drizzle: ("Drizzle", "cloud.drizzle.fill")
        case .freezingRain, .mixedRainAndHail, .mixedRainAndSnow: ("Rain", "cloud.rain.fill")
        case .scatteredShowers: ("Scattered Showers", "cloud.sun.rain.fill")
        case .showers: ("Showers", "cloud.heavyrain.fill")
        case .thunderstorms: ("Thunderstorms", "cloud.bolt.rain.fill")
        case .tropicalStorm: ("Tropical Storm", "tropicalstorm")
        case .hurricane: ("Hurricane", "hurricane")
        case .tornado: ("Tornado", "tornado")
        case .none: nil
        @unknown default: nil
        }
    }
}

/// The weather a Health workout was saved with (the Watch saves it for outdoor ones, some apps for any).
struct HealthWeather {
    var temperatureC: Double
    var humidity: Double?
    var condition: String?
    var symbol: String?

    init?(_ hk: HKWorkout) {
        guard let t = hk.metadata?[HKMetadataKeyWeatherTemperature] as? HKQuantity else { return nil }
        temperatureC = t.doubleValue(for: .degreeCelsius())
        humidity = (hk.metadata?[HKMetadataKeyWeatherHumidity] as? HKQuantity)
            .map { $0.doubleValue(for: .percent()) }.map { $0 > 1 ? $0 / 100 : $0 }   // stored as 0-1; some apps write 0-100
        if let raw = hk.metadata?[HKMetadataKeyWeatherCondition] as? NSNumber,
           let c = HKWeatherCondition(rawValue: raw.intValue), let d = WeatherNames.of(c) {
            condition = d.name
            symbol = d.symbol
        }
    }
}

/// Where a workout was (James, 16 Dec: location for every workout). The app's own: one fix at the start and its
/// place name. Health's runs and walks carry their route; indoor ones have none.
@MainActor
enum WorkoutPlace {
    static func record(_ workout: Workout, _ context: ModelContext) async {
        guard workout.latitude == nil, !workout.isTest, let location = await WorkoutWeather.location() else { return }
        workout.latitude = location.coordinate.latitude
        workout.longitude = location.coordinate.longitude
        workout.placeName = await name(location)
        // Filed under the gym it's at (James, 19 Dec: equipment by gym).
        if workout.gym == nil, let gym = gym(near: location, in: (try? context.fetch(FetchDescriptor<Gym>())) ?? []) { workout.gym = gym }
        try? context.save()
    }

    /// "Anytime Fitness, Surry Hills": a point of interest or street, then the suburb.
    static func name(_ location: CLLocation) async -> String? {
        guard let p = try? await CLGeocoder().reverseGeocodeLocation(location).first else { return nil }
        var parts: [String] = []
        for part in [p.areasOfInterest?.first ?? p.name, p.subLocality ?? p.locality] {
            if let part, !parts.contains(part) { parts.append(part) }
        }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    static func mapsURL(latitude: Double, longitude: Double, name: String?) -> URL? {
        var c = URLComponents(string: "https://maps.apple.com/")!
        c.queryItems = [URLQueryItem(name: "ll", value: "\(latitude),\(longitude)"), URLQueryItem(name: "q", value: name ?? "Workout")]
        return c.url
    }
}
