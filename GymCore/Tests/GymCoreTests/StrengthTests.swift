import Testing
import Foundation
@testable import GymCore

@Suite struct StrengthTests {
    @Test func ratiosMatchTheRightLift() {
        #expect(Strength.ratio(for: "Barbell Bench Press") == 1.0)
        #expect(Strength.ratio(for: "Incline Dumbbell Bench Press") == 0.33)
        #expect(Strength.ratio(for: "Dumbbell Fly") == 0.15)
        #expect(Strength.ratio(for: "Reverse Fly Machine") == 0.3)
        #expect(Strength.ratio(for: "Seated Leg Curl") == 0.7)
        #expect(Strength.ratio(for: "Romanian Deadlift") == 1.1)
    }

    @Test func scoresMusclesAgainstHisAverage() {
        var lib = ExerciseLibrary()
        for (n, m) in [("Bench Press", Muscle.chest), ("Leg Press", .quads), ("Lat Pulldown", .lats), ("Barbell Curl", .biceps)] {
            var r = ExerciseRef(name: n); r.primaryMuscles = [m]; lib.add(r)
        }
        func ex(_ n: String, _ kg: Double) -> ExerciseEntry {
            ExerciseEntry(exercise: n, sets: [SetRecord(id: UUID(), roundNo: 1, kind: .working, status: .completed, reps: 5, weightKg: kg)])
        }
        let now = Date(timeIntervalSince1970: 10_000_000)
        // Bench 100, leg press 220 (average), pulldown 85 (average), curl 60 (strong: 1.33 x).
        let w = WorkoutRecord(id: UUID(), name: "A", status: .completed, source: .app, startedAt: now.addingTimeInterval(-86400),
                              blocks: [BlockRecord(kind: .single, rounds: 1, exercises: [ex("Bench Press", 100), ex("Leg Press", 220), ex("Lat Pulldown", 85), ex("Barbell Curl", 60)])])
        let scores = Strength.compute([w], library: lib, now: now)
        #expect(scores.first?.muscle == .biceps)
        #expect(abs((scores.first { $0.muscle == .chest }?.score ?? 0) - 1) < 0.01)
    }
}
