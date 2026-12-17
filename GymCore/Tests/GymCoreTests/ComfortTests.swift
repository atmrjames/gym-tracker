import Testing
import Foundation
@testable import GymCore

@Suite struct ComfortTests {
    @Test func dewPointAndAbsoluteHumidity() {
        // Reference values: 25°C at 60% has a 16.7°C dew point and 13.8 g/m³.
        #expect(abs(Comfort.dewPoint(temperatureC: 25, humidity: 0.6) - 16.7) < 0.1)
        #expect(abs(Comfort.absoluteHumidity(temperatureC: 25, humidity: 0.6) - 13.8) < 0.1)
        #expect(abs(Comfort.dewPoint(temperatureC: 20, humidity: 1) - 20) < 0.01)
        #expect(Comfort.text(temperatureC: 31, humidity: 0.7) == "Oppressive · dew point 25°C · 22 g/m³")
        #expect(Comfort.dewPoint(temperatureC: 20, humidity: 0).isFinite)
    }
}

@Suite struct StretchSearchTests {
    @Test func foundByWhatTheyAre() {
        for q in ["stretch", "mobility", "warm up", "warm-up"] { #expect(Stretches.all.allSatisfy { $0.matches(q) }, "\(q)") }
        #expect(Stretches.all.filter { $0.matches("cat") }.map(\.name) == ["Cat-cow"])
    }
}
