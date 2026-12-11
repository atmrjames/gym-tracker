import Foundation
import Testing
@testable import GymCore

@Suite struct HeartRates {
    @Test func averagesAndPeaksInsideEachSetsWindow() {
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        let readings = stride(from: 0, to: 120, by: 5).map { HeartRate.Reading(date: t0.addingTimeInterval(Double($0)), bpm: 100 + Double($0) / 5) }
        let a = UUID(), b = UUID(), c = UUID()
        let result = HeartRate.perSet(readings, windows: [
            .init(id: a, start: t0, end: t0.addingTimeInterval(20)),                               // 100...104
            .init(id: b, start: t0.addingTimeInterval(60), end: t0.addingTimeInterval(68)),         // two readings: too few
            .init(id: c, start: t0.addingTimeInterval(100), end: t0.addingTimeInterval(100)),       // empty window
        ])
        #expect(result[a] == HeartRate.Result(avg: 102, max: 104))
        #expect(result[b] == nil && result[c] == nil)
    }
}

@Suite struct Zones {
    @Test func matchesFitness() {
        let z = HeartZones.mine
        #expect([100, 130, 131, 143, 144, 156, 157, 168, 169, 190].map { z.zone(for: Double($0)) } == [1, 1, 2, 2, 3, 3, 4, 4, 5, 5])
    }
}
