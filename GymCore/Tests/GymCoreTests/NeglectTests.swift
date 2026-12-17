import Testing
import Foundation
@testable import GymCore

@Suite struct NeglectTests {
    @Test func flagsAMuscleTrainedLessThanUsual() {
        var lib = ExerciseLibrary()
        var bench = ExerciseRef(name: "Bench Press"); bench.primaryMuscles = [.chest]; lib.add(bench)
        var squat = ExerciseRef(name: "Squat"); squat.primaryMuscles = [.quads]; lib.add(squat)
        let now = Date(timeIntervalSince1970: 100 * 86400)
        func w(_ daysAgo: Double, _ ex: String) -> WorkoutRecord {
            let s = SetRecord(id: UUID(), roundNo: 1, kind: .working, status: .completed, reps: 8, weightKg: 50)
            return WorkoutRecord(id: UUID(), name: "A", status: .completed, source: .app, startedAt: now.addingTimeInterval(-daysAgo * 86400),
                                 blocks: [BlockRecord(kind: .single, rounds: 1, exercises: [ExerciseEntry(exercise: ex, sets: [s, s, s])])])
        }
        // Chest and legs weekly for the 8 weeks before; only chest in the last 14 days.
        let history = stride(from: 15.0, to: 70, by: 7).flatMap { [w($0, "Bench Press"), w($0, "Squat")] } + [w(3, "Bench Press"), w(10, "Bench Press")]
        let n = Neglect.compute(history, library: lib, now: now)
        #expect(n.first?.muscle == .quads)
        #expect(n.first?.ratio == 0)
        #expect(Neglect.lines(n).count == 1)
    }
}
