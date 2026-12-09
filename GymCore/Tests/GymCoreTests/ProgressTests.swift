import Foundation
import Testing
@testable import GymCore

@Suite struct Progress {
    func set(_ reps: Int?, _ kg: Double?, _ kind: SetType = .working, seconds: Double? = nil) -> SetRecord {
        SetRecord(id: UUID(), roundNo: 1, kind: kind, status: .completed, reps: reps, weightKg: kg, durationS: seconds)
    }
    let day = 86_400.0
    var history: ExerciseProgress {
        let a = UUID(), b = UUID(), c = UUID()
        return ExerciseProgress([
            .init(id: a, date: Date(timeIntervalSince1970: 0), sets: [set(12, 125), set(12, 115)]),
            .init(id: b, date: Date(timeIntervalSince1970: day), sets: [set(6, 85, .ramp)]),
            .init(id: b, date: Date(timeIntervalSince1970: day), sets: [set(11, 125), set(13, 115)], effortRPE: 8),
            .init(id: c, date: Date(timeIntervalSince1970: 2 * day), sets: [set(5, 140), set(10, 115)]),
        ])
    }

    @Test func sessionsMergePerWorkoutNewestFirst() {
        let h = history
        #expect(h.sessions.count == 3)
        #expect(h.sessions[1].line == "125 x 11, 115 x 13 · RIR 2")
        #expect(h.sessions[1].sets.count == 3 && h.sessions[1].working.count == 2)
    }

    @Test func recordsKeepTheDateTheyWereFirstSet() {
        let h = history
        #expect(h.heaviest == .init(reps: 5, kg: 140, date: Date(timeIntervalSince1970: 2 * day)))
        #expect(h.bestSet == .init(reps: 12, kg: 125, date: Date(timeIntervalSince1970: 0)))   // 1500 beats 13 x 115 = 1495
        #expect(h.mostReps?.reps == 13)
        #expect(h.repsAtWeight.map { "\(Int($0.kg!))x\($0.reps!)" } == ["140x5", "125x12", "115x13"])
        #expect(h.repsAtWeight[1].date == Date(timeIntervalSince1970: 0))
    }

    @Test func seriesAreOldestFirstAndSkipEmptyValues() {
        let h = history
        #expect(h.series(.topWeight).map(\.value) == [125, 125, 140])
        #expect(h.series(.volume).map(\.value) == [2880, 2870, 1850])
        #expect(h.metrics == [.topWeight, .volume, .bestReps])
        let bike = ExerciseProgress([.init(id: UUID(), date: .now, sets: [set(nil, nil, .warmup, seconds: 300)])])
        #expect(bike.metrics == [.duration] && bike.series(.duration).first?.value == 5)
        #expect(bike.heaviest == nil && bike.bestSet == nil)
    }
}
