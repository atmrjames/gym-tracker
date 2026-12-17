import Testing
import Foundation
@testable import GymCore

@Suite struct EffortEstimateTests {
    func workout(rpe: Double, sets: Int, rated: Double?) -> WorkoutRecord {
        var s = SetRecord(id: UUID(), roundNo: 1, kind: .working, status: .completed, reps: 10)
        s.avgHR = 120
        var e = ExerciseEntry(exercise: "Bench", sets: Array(repeating: s, count: sets))
        e.effortRPE = rpe
        var w = WorkoutRecord(id: UUID(), name: "A", status: .completed, source: .app,
                              startedAt: Date(timeIntervalSince1970: 0), blocks: [BlockRecord(kind: .single, rounds: 1, exercises: [e])])
        w.endedAt = Date(timeIntervalSince1970: Double(sets) * 180)
        w.sessionRPE = rated
        return w
    }

    @Test func fallsBackWithoutHistory() {
        #expect(EffortModel().suggest(workout(rpe: 8, sets: 10, rated: nil)) == 7)
        #expect(EffortModel().suggest(workout(rpe: 8, sets: 0, rated: nil)) == nil)
    }

    @Test func learnsFromRatings() {
        // He rates one above the exercises' RPE.
        let history = (0..<12).map { i in workout(rpe: 5 + Double(i % 4), sets: 8 + i, rated: 6 + Double(i % 4)) }
        let m = EffortModel.learn(history)
        #expect(m.weights != nil)
        #expect(m.suggest(workout(rpe: 7, sets: 12, rated: nil)) == 8)
    }
}
