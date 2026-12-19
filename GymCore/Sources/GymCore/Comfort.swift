import Foundation

/// How sticky the air was, from the temperature and relative humidity (James, 14 Dec: absolute humidity, dew point
/// and a sweatiness factor for workouts).
public enum Comfort {
    /// Dew point in °C (Magnus formula). Relative humidity is 0-1.
    public static func dewPoint(temperatureC t: Double, humidity: Double) -> Double {
        let g = log(min(1, max(0.01, humidity))) + 17.625 * t / (243.04 + t)
        return 243.04 * g / (17.625 - g)
    }

    /// Grams of water in a cubic metre of air.
    public static func absoluteHumidity(temperatureC t: Double, humidity: Double) -> Double {
        6.112 * exp(17.67 * t / (t + 243.5)) * min(1, max(0, humidity)) * 100 * 2.1674 / (273.15 + t)
    }

    /// Sweat dries slower as the dew point climbs; these are the bands forecasters use.
    public static func sweatiness(dewPoint d: Double) -> String {
        switch d {
        case ..<10: "Dry"
        case ..<16: "Comfortable"
        case ..<18: "A bit sticky"
        case ..<21: "Sticky"
        case ..<24: "Very sticky"
        default: "Oppressive"
        }
    }

    /// "Sticky · dew point 19°C · 16 g/m³"
    /// Just the word ("Comfortable"), for a one-line row (James, 19 Dec: two lines looked bad).
    public static func short(temperatureC t: Double, humidity: Double) -> String {
        sweatiness(dewPoint: dewPoint(temperatureC: t, humidity: humidity))
    }

    /// The numbers under it: "dew point 14°C · 12 g/m³" (James, 19 Dec: brought back, on its own line).
    public static func detail(temperatureC t: Double, humidity: Double) -> String {
        let d = dewPoint(temperatureC: t, humidity: humidity)
        return "dew point \(Int(d.rounded()))°C · \(Int(absoluteHumidity(temperatureC: t, humidity: humidity).rounded())) g/m³"
    }

    public static func text(temperatureC t: Double, humidity: Double) -> String {
        let d = dewPoint(temperatureC: t, humidity: humidity)
        return "\(sweatiness(dewPoint: d)) · dew point \(Int(d.rounded()))°C · \(Int(absoluteHumidity(temperatureC: t, humidity: humidity).rounded())) g/m³"
    }
}
