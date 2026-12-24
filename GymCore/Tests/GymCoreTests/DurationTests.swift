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

    /// Mid-workout, the set he's on counts only what's left of its rest, less what he's already spent on it.
    @Test func countsTimeAlreadySpentOnTheNextSet() {
        let m = DurationModel.learn([WorkoutRecord(id: UUID(), name: "A", status: .completed, source: .app, blocks: [
            BlockRecord(kind: .single, rounds: 1, exercises: [ExerciseEntry(exercise: "Bench", sets: [set(0), set(100), set(200)])]),
        ])])
        let live = WorkoutRecord(id: UUID(), name: "B", status: .active, source: .app, blocks: [
            BlockRecord(kind: .single, rounds: 1, exercises: [ExerciseEntry(exercise: "Bench", sets: [set(0, rest: 90), set(nil, status: .planned), set(nil, status: .planned)])]),
        ])
        let fresh = m.predict(live)                       // 90 rest + o, then 60 + o
        let o = (fresh - 150) / 2
        #expect(o > 20 && o < 120)
        #expect(m.predict(live, restLeft: 30) == fresh - 60)               // 30 of the rest left
        #expect(m.predict(live, restLeft: 0, spent: 15) == max(10, o - 15) + 60 + o)   // rest over, 15 s into the set
        #expect(m.predict(live, restLeft: 0, spent: 600) == 10 + 60 + o)    // never less than 10 s for it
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

    @Test func usesTheWatchsMotionWhenItFoundBothSets() {
        // Logged 100 s apart, but the sets really ended 130 s apart with 90 s of rest (60 s planned).
        func seen(_ log: Double, _ start: Double, _ end: Double) -> SetRecord {
            var s = set(log); s.motionStart = Date(timeIntervalSince1970: start); s.motionEnd = Date(timeIntervalSince1970: end); return s
        }
        let w = WorkoutRecord(id: UUID(), name: "A", status: .completed, source: .app, blocks: [
            BlockRecord(kind: .single, rounds: 1, exercises: [ExerciseEntry(exercise: "Bench", sets: [
                seen(1000, 960, 1000), seen(1100, 1090, 1130), seen(1300, 1220, 1260), seen(1400, 1350, 1390)])]),
        ])
        let m = DurationModel.learn([w])
        #expect(m.overhead[.init(exercise: "bench", follows: true)] == 70)
        #expect(m.restDrift["bench"] == 30)
    }
}
