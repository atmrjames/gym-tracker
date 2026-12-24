import Testing
import Foundation
@testable import GymCore

@Suite struct PlanFeedbackTests {
    @Test func summarisesHeavierAndSkipped() {
        func set(_ kg: Double, _ status: SetStatus = .completed) -> SetRecord {
            SetRecord(id: UUID(), roundNo: 1, kind: .working, targetReps: RepRange(min: 8, max: 10), targetWeightKg: 60,
                      status: status, reps: status == .completed ? 12 : nil, weightKg: status == .completed ? kg : nil)
        }
        let now = Date(timeIntervalSince1970: 1_000_000)
        let w = WorkoutRecord(id: UUID(), planID: "p1", name: "A", status: .completed, source: .plan,
                              startedAt: now.addingTimeInterval(-86400),
                              blocks: [BlockRecord(kind: .single, rounds: 1, exercises: [
                                ExerciseEntry(exercise: "Bench Press", sets: [set(62.5), set(62.5), set(0, .skipped)])])])
        let lines = PlanFeedback.lines([w], now: now)
        #expect(lines.count == 1)
        #expect(lines[0].contains("+2.5 kg"))
        #expect(lines[0].contains("reps above the range in 2 of 2"))
        #expect(lines[0].contains("1 planned set skipped"))
    }
}
