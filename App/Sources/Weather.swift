import CoreLocation
import SwiftData
import WeatherKit
import GymStore

/// The outside temperature and humidity when a workout starts (James, 11 Dec: "how hot and humid was it").
/// One location fix while the app is in use, then WeatherKit's current conditions; nothing else is kept.
@MainActor
enum WorkoutWeather {
    static func record(_ workout: Workout, _ context: ModelContext) {
        guard workout.temperatureC == nil else { return }
        Task {
            guard let location = await location(),
                  let current = try? await WeatherService.shared.weather(for: location, including: .current)
            else { return }
            workout.temperatureC = current.temperature.converted(to: .celsius).value
            workout.humidity = current.humidity
            try? context.save()
        }
    }

    /// One fix, asking for permission the first time; nil if refused or nothing within 20 seconds.
    private static func location() async -> CLLocation? {
        let session = CLServiceSession(authorization: .whenInUse)
        defer { session.invalidate() }
        return await withTaskGroup(of: CLLocation?.self) { group in
            group.addTask {
                do {
                    for try await update in CLLocationUpdate.liveUpdates() {
                        if update.authorizationDenied || update.authorizationDeniedGlobally { return nil }
                        if let l = update.location { return l }
                    }
                } catch {}
                return nil
            }
            group.addTask { try? await Task.sleep(for: .seconds(20)); return nil }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }
}
