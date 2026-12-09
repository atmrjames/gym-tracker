import Foundation
import Testing
@testable import GymCore

@Suite struct Summary {
    func set(_ reps: Int?, _ kg: Double?, target: (Int, Int, Double?)? = nil,
             _ status: SetStatus = .completed, seconds: Double? = nil, kind: SetType = .working) -> SetRecord {
        SetRecord(id: UUID(), roundNo: 1, kind: kind, targetReps: target.map { RepRange(min: $0.0, max: $0.1) },
                  targetWeightKg: target?.2, status: status, reps: reps, weightKg: kg, durationS: seconds)
    }

    var bench: WorkoutSummary.Exercise {
        .init(name: "Machine Bench Press", primaryMuscles: [.chest, .triceps],
              sets: [set(6, 65, kind: .ramp), set(3, 105, kind: .ramp),
                     set(12, 140, target: (10, 12, 140)), set(12, 140, target: (10, 12, 140)), set(11, 140, target: (10, 12, 140))],
              effortRPE: 8, history: [set(12, 140), set(11, 140), set(10, 140)],
              lastTime: [set(12, 140), set(11, 140), set(11, 140)])
    }

    @Test func compactLineMatchesTheRoutineTableStyle() {
        #expect(WorkoutSummary.line(bench) == "Machine Bench Press: ramps 65 x 6, 105 x 3 | 140 x 12, 12, 11 | RPE 8 (RIR 2) | +1 rep vs last")
    }

    @Test func totalsCountWorkingSetsOnly() throws {
        let start = Date(timeIntervalSince1970: 1_765_000_000)
        let s = WorkoutSummary(name: "Push A", startedAt: start, endedAt: start.addingTimeInterval(58 * 60), sessionRPE: 7,
                               notes: "Felt strong",
                               exercises: [bench, .init(name: "Plank", primaryMuscles: [.abs, .chest],
                                                         sets: [set(nil, nil, seconds: 60), set(nil, nil, .skipped)])])
        #expect(s.volumeKg == 35 * 140)
        #expect(s.completedSets == 6 && s.skippedSets == 1)
        #expect(s.musclesWorked == [.chest, .triceps, .abs])
        var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC")!
        let lines = s.text(calendar: utc).split(separator: "\n").map(String.init)
        #expect(lines[0] == "Sat 6 Dec 2025 · Push A · 58 min · volume 4900 kg · session effort 7/10")
        #expect(lines[2] == "Plank: 1:00 | 1 skipped")
        #expect(lines.last == "Notes: Felt strong")
    }

    @Test func heavierLoadIsARecordOtherwiseMoreRepsAtThatLoadOrHeavier() {
        var e = bench
        #expect(WorkoutSummary(name: "", startedAt: nil, endedAt: nil, exercises: [e]).records == [])
        e.sets.append(set(13, 140))
        #expect(WorkoutSummary(name: "", startedAt: nil, endedAt: nil, exercises: [e]).records
                == [.mostReps(exercise: "Machine Bench Press", reps: 13, atKg: 140, previous: 12)])
        e.sets.append(set(5, 150))
        let r = WorkoutSummary(name: "", startedAt: nil, endedAt: nil, exercises: [e]).records
        #expect(r == [.heaviest(exercise: "Machine Bench Press", kg: 150, previous: 140)])
        #expect(r[0].text == "Machine Bench Press: heaviest 150 kg (was 140 kg)")
        e.history = []
        #expect(WorkoutSummary(name: "", startedAt: nil, endedAt: nil, exercises: [e]).records == [])   // nothing to beat
    }

    @Test func bodyweightRepsRecord() {
        let e = WorkoutSummary.Exercise(name: "Pull-up", sets: [set(9, nil), set(8, nil)], history: [set(8, nil)])
        #expect(WorkoutSummary(name: "", startedAt: nil, endedAt: nil, exercises: [e]).records
                == [.mostReps(exercise: "Pull-up", reps: 9, atKg: nil, previous: 8)])
        #expect(WorkoutSummary.group(e.working) == "9, 8 reps")
    }

    @Test func changesFromThePlanAreNoted() {
        let e = WorkoutSummary.Exercise(name: "Cable Row", sets: [set(10, 65, target: (8, 10, 70)), set(7, 65, target: (8, 10, 70))],
                                        lastTime: [set(10, 70)])
        #expect(WorkoutSummary.line(e) == "Cable Row: 65 x 10, 7 | plan 70 kg, 1 below rep range | −5 kg vs last")
    }

    @Test func repsVersusLastCompareOnlySetsDoneBothTimes() {
        let e = WorkoutSummary.Exercise(name: "Cable Row", sets: [set(10, 125), set(nil, 115, .skipped), set(nil, 115, .skipped)],
                                        lastTime: [set(12, 125), set(12, 115), set(12, 115)])
        #expect(WorkoutSummary.line(e) == "Cable Row: 125 x 10 | 2 skipped | −2 reps vs last")
    }

    @Test func anExerciseInTwoBlocksIsOneLine() {
        let s = WorkoutSummary(name: "", startedAt: nil, endedAt: nil, exercises: [
            .init(name: "Hammer Curls", sets: [set(6, 10, kind: .ramp)]),
            .init(name: "Hammer Curls", sets: [set(12, 15), set(12, 15)], effortRPE: 8),
            .init(name: "Dead Bug", sets: [set(10, nil), set(10, nil)])])
        #expect(s.exercises.map(\.name) == ["Hammer Curls", "Dead Bug"])
        #expect(WorkoutSummary.line(s.exercises[0]) == "Hammer Curls: ramps 10 x 6 | 15 x 12, 12 | RPE 8 (RIR 2)")
    }
}
