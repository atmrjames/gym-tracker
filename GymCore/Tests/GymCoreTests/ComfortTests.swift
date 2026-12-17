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
        for q in ["stretch", "stretches", "stretching", "mobility", "warm up", "warm-up"] { #expect(Stretches.all.allSatisfy { $0.matches(q) }, "\(q)") }
        #expect(Stretches.all.filter { $0.matches("cat") }.map(\.name) == ["Cat-cow"])
        // The usual ones by body part.
        for part in ["shoulder", "hamstring", "hip flexor", "quad", "calf", "chest", "lat", "glute", "piriformis", "thoracic", "neck", "wrist", "lower back"] {
            #expect(Stretches.all.contains { $0.matches(part + " stretch") }, "\(part)")
        }
        #expect(Set(Stretches.all.map { $0.name.lowercased() }).count == Stretches.all.count)
        // Plain names, as anyone would look for them (James, 18 Dec).
        for name in ["Shoulder stretch", "Hamstring stretch", "Quad stretch", "Calf stretch", "Chest stretch", "Hip flexor stretch"] {
            #expect(Stretches.named(name) != nil, "\(name)")
        }
        // One of the library's own that isn't in the list.
        #expect(Stretches.matches("stretch", name: "Foam roll upper back"))
        #expect(Stretches.pick(for: [.calves: 5, .hamstrings: 5]).allSatisfy { $0.automatic })
    }
}

@Suite struct HowToTests {
    @Test func findsTheMovement() {
        #expect(HowTo.text(for: "Cable Row")?.contains("shoulder blades") == true)
        #expect(HowTo.text(for: "Machine Bench Press")?.contains("mid-chest") == true)
        #expect(HowTo.text(for: "Standing Leg Curl")?.contains("heel") == true)
        #expect(HowTo.text(for: "Dumbbell Lateral Raise")?.contains("sides") == true)
        #expect(HowTo.text(for: "Hamstring stretch") != nil)
        #expect(HowTo.text(for: "Narrow Something") == nil)
    }
}
