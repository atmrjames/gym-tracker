import Testing
import Foundation
@testable import GymCore

@Suite struct StretchesTests {
    @Test func picksForTheDaysMuscles() {
        let picked = Stretches.pick(for: [.chest: 6, .triceps: 3, .frontDelts: 3])
        #expect(picked.first?.name == "Cat Cow")
        #expect(picked.contains { $0.name == "Doorway chest stretch" })
        #expect(picked.contains { $0.name == "Overhead triceps stretch" })
        #expect(picked.count <= 5)
    }

    @Test func leavesAPlanWithAWarmUpAlone() {
        let warm = SetRecord(id: UUID(), roundNo: 1, kind: .mobility, status: .planned)
        let w = WorkoutRecord(id: UUID(), name: "A", status: .planned, source: .plan,
                              blocks: [BlockRecord(kind: .single, rounds: 1, exercises: [ExerciseEntry(exercise: "Cat-cow", sets: [warm])])])
        #expect(Stretches.withWarmUp(w, library: ExerciseLibrary()) == w)
    }
}
