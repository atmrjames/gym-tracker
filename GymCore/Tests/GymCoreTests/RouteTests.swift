import Testing
import Foundation
@testable import GymCore

@Suite struct RouteTests {
    /// North at 3 m/s for `seconds`, a fix a second.
    func run(_ seconds: Int, speed: Double? = nil, height: (Int) -> Double) -> [RouteTrack.Fix] {
        (0...seconds).map { s in
            .init(time: Date(timeIntervalSince1970: Double(s)), latitude: -33.9 + Double(s) * 3 / 111_194.93, longitude: 151.2,
                  altitude: height(s), speed: speed)
        }
    }

    @Test func distanceSpeedAndSplits() {
        let t = RouteTrack(run(800) { _ in 10 })   // 2.4 km
        #expect(abs(t.km - 2.4) < 0.005)
        #expect(t.splits.count == 3)
        #expect(abs(t.splits[0].seconds - 333.3) < 1 && abs(t.splits[0].pace - 333.3) < 1)
        #expect(abs(t.splits[2].km - 0.4) < 0.005 && abs(t.splits[2].pace - 333.3) < 2)
        #expect(t.points.allSatisfy { abs(($0.kmh ?? 0) - 10.8) < 0.2 })
        #expect(t.points.count <= 162)
    }

    @Test func climbIgnoresJitter() {
        let flat = RouteTrack(run(600) { $0 % 2 == 0 ? 10 : 11.5 })
        #expect(flat.climbM == 0 && flat.descentM == 0)
        // Up 30 m over five minutes, then back down.
        let hill = RouteTrack(run(600) { $0 <= 300 ? Double($0) / 10 : 60 - Double($0) / 10 })
        #expect(abs(hill.climbM - 30) < 3 && abs(hill.descentM - 30) < 3)
    }

    @Test func gpsSpeedWinsAndEmptyIsEmpty() {
        #expect(RouteTrack(run(100, speed: 4) { _ in 0 }).points.allSatisfy { abs($0.kmh! - 14.4) < 0.01 })
        #expect(RouteTrack([]).points.isEmpty)
        #expect(RouteTrack([.init(time: .now, latitude: 0, longitude: 0)]).points.isEmpty)
    }
}
