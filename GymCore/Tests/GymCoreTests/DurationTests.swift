import Testing
import Foundation
@testable import GymCore

@Suite struct DurationTests {
    func set(_ at: Double?, rest: Int = 60, status: SetStatus = .completed) -> SetRecord {
        var s = SetRecord(id: UUID(), roundNo: 1, kind: .working, restS: rest, status: status, reps: 10)
        s.loggedAt = at.map { Date(timeIntervalSince1970: $0) }
        return s
    }

    @Test func learnsOverheadAndPredicts() {
        // Bench: sets 100 s apart with 60 s rest planned -> 40 s overhead. Then row, 200 s after.
        let done = WorkoutRecord(id: UUID(), name: "A", status: .completed, source: .app, blocks: [
            BlockRecord(kind: .single, rounds: 1, exercises: [ExerciseEntry(exercise: "Bench", sets: [set(0), set(100), set(200)])]),
            BlockRecord(kind: .single, rounds: 1, exercises: [ExerciseEntry(exercise: "Row", sets: [set(400), set(500)])]),
        ])
        let m = DurationModel.learn([done])
        #expect(m.overhead[.init(exercise: "bench", follows: true)] == 40)
        #expect(m.overhead[.init(exercise: "row", follows: false)] == 140)
        let plan = WorkoutRecord(id: UUID(), name: "B", status: .planned, source: .plan, blocks: [
            BlockRecord(kind: .single, rounds: 1, exercises: [ExerciseEntry(exercise: "Bench", sets: [set(nil, status: .planned), set(nil, status: .planned)])]),
        ])
        let t = m.predict(plan)
        // First set: change overhead (never seen as a first set: default 140 from learnt change median); second: 60 rest + 40.
        #expect(t > 150 && t < 300)
    }

    @Test func ignoresFitBodAndLongGaps() {
        let w = WorkoutRecord(id: UUID(), name: "A", status: .completed, source: .fitbod, blocks: [
            BlockRecord(kind: .single, rounds: 1, exercises: [ExerciseEntry(exercise: "Bench", sets: [set(0), set(100)])]),
        ])
        #expect(DurationModel.learn([w]).overhead.isEmpty)
        let long = WorkoutRecord(id: UUID(), name: "A", status: .completed, source: .app, blocks: [
            BlockRecord(kind: .single, rounds: 1, exercises: [ExerciseEntry(exercise: "Bench", sets: [set(0), set(2000)])]),
        ])
        #expect(DurationModel.learn([long]).overhead.isEmpty)
    }
}
