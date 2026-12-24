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
        #expect(WorkoutSummary.line(bench) == "Machine Bench Press: ramps 65 x 6, 105 x 3 | 140 x 12, 12, 11 | RPE 8 (RIR 2) | vs last: top set 140 x 12 (same), volume +3%")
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
        #expect(lines[0] == "Sat 6 Dec 2025 · Push A · 58 min · 4 of 5 working sets · volume 4900 kg · session effort 7/10")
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
        #expect(WorkoutSummary.line(e) == "Cable Row: 65 x 10, 7 | plan 70 kg, 1 below rep range | vs last: top set 65 x 10 (was 70 x 10), volume +58%, 2 sets (was 1)")
    }

    @Test func repsVersusLastCompareOnlySetsDoneBothTimes() {
        let e = WorkoutSummary.Exercise(name: "Cable Row", sets: [set(10, 125), set(nil, 115, .skipped), set(nil, 115, .skipped)],
                                        lastTime: [set(12, 125), set(12, 115), set(12, 115)])
        #expect(WorkoutSummary.line(e) == "Cable Row: 125 x 10 | 2 skipped | vs last: top set 125 x 10 (was 125 x 12), volume −71%, 1 set (was 3)")
    }

    @Test func anExerciseInTwoBlocksIsOneLine() {
        let s = WorkoutSummary(name: "", startedAt: nil, endedAt: nil, exercises: [
            .init(name: "Hammer Curls", sets: [set(6, 10, kind: .ramp)]),
            .init(name: "Hammer Curls", sets: [set(12, 15), set(12, 15)], effortRPE: 8),
            .init(name: "Dead Bug", sets: [set(10, nil), set(10, nil)])])
        #expect(s.exercises.map(\.name) == ["Hammer Curls", "Dead Bug"])
        #expect(WorkoutSummary.line(s.exercises[0]) == "Hammer Curls: ramps 10 x 6 | 15 x 12, 12 | RPE 8 (RIR 2)")
    }

    @Test func volumeCountsBothHandsOrBothSidesOnce() {
        #expect(volumeFactor(.stack, .bilateral) == 1)
        #expect(volumeFactor(.perSide, .bilateral) == 2)        // two dumbbells
        #expect(volumeFactor(.stack, .eachSide) == 2)           // Standing Leg Curl: each leg lifts the stack
        #expect(volumeFactor(.perSide, .eachSide) == 2)         // one dumbbell, each arm in turn
        #expect(volumeFactor(.bodyweight, nil) == 0)
        let curl = WorkoutSummary.Exercise(name: "Standing Leg Curl", sets: [set(12, 35), set(10, 35)], volumeFactor: 2)
        #expect(WorkoutSummary(name: "", startedAt: nil, endedAt: nil, exercises: [curl]).volumeKg == 22 * 35 * 2)
    }

    @Test func setsLoggedSideBySideAddTheSidesInsteadOfDoubling() {
        var left = set(12, 35)
        left.repsRight = 10
        left.weightKgRight = 35
        var uneven = set(10, 30)
        uneven.repsRight = 8
        uneven.weightKgRight = 25
        var curl = WorkoutSummary.Exercise(name: "Standing Leg Curl", sets: [left, uneven], effortRPE: 8, volumeFactor: 2)
        curl.effortRPERight = 7
        let expected: Double = 420 + 350 + 300 + 200   // 12x35 + 10x35, then 10x30 + 8x25
        #expect(curl.volumeKg == expected)
        #expect(WorkoutSummary.line(curl) == "Standing Leg Curl: 35 x 12/10, 30 x 10 / 25 x 8 | RIR left 2, right 3")
        let entry = ExerciseEntry(exercise: "Standing Leg Curl", sideMode: .eachSide, sets: [left])
        let block = BlockRecord(kind: .single, rounds: 1, exercises: [entry])
        var workout = WorkoutRecord(id: UUID(), planID: nil, name: "Legs", status: .completed, source: .app, plannedFor: nil,
                                    startedAt: Date(), estimatedMinutes: nil, legacyDate: nil, blocks: [block])
        workout.temperatureC = 30.64
        workout.humidity = 0.705
        workout.weatherCondition = "Mostly Cloudy"
        let csv = HistoryCSV.write([workout], exportedAt: Date())
        let rows = CSV.parse(csv)
        #expect(rows[0].dropLast(5).suffix(6) == ["RepsRight", "WeightKgRight", "EffortValueRight", "TemperatureC", "HumidityPct", "WeatherCondition"])
        #expect(rows[1].dropLast(5).suffix(6) == ["10", "35", "", "30.6", "71", "Mostly Cloudy"])
        var summary = WorkoutSummary(name: "Legs", startedAt: nil, endedAt: nil, exercises: [])
        summary.temperatureC = 30.64
        summary.humidity = 0.705
        #expect(summary.weather == "31°C, 71% humidity")
        summary.weatherCondition = "Mostly Cloudy"
        #expect(summary.weather == "Mostly cloudy, 31°C, 71% humidity")
    }

    @Test func perSideSetsCompareFairlyWithLastTimeLoggedAsOne() {
        var both = set(12, 35)
        both.repsRight = 10
        let curl = WorkoutSummary.Exercise(name: "Standing Leg Curl", sets: [both], lastTime: [set(12, 35)], volumeFactor: 2)
        // 12x35 + 10x35 = 770 against 12x35 doubled = 840; the top set isn't "same" with fewer right reps.
        #expect(WorkoutSummary.versusLast(curl) == "vs last: top set 35 x 12/10 (was 35 x 12), volume −8%")
    }

    @Test func versusLastNamesTheDateAndSupersetsAreGrouped() throws {
        let start = Date(timeIntervalSince1970: 1_765_000_000)
        let row = WorkoutSummary.Exercise(name: "Lat Pulldown", sets: [set(12, 100)], lastTime: [set(12, 100)],
                                          lastDate: start.addingTimeInterval(-3 * 86_400), group: "Superset 4")
        let curl = WorkoutSummary.Exercise(name: "Standing Leg Curl", sets: [set(12, 35)], group: "Superset 4")
        let lines = WorkoutSummary(name: "", startedAt: start, endedAt: nil, estimatedMinutes: 40, exercises: [row, curl])
            .text().split(separator: "\n").map(String.init)
        #expect(lines[1] == "Superset 4: Lat Pulldown + Standing Leg Curl")
        #expect(lines[2] == "Lat Pulldown: 100 x 12 | vs 3 Dec: top set 100 x 12 (same), volume same")
        #expect(WorkoutSummary.group([set(nil, nil)]) == "done")   // a timed set marked done with no time entered
    }

    @Test func theDocumentedExamplePlanImportsCleanly() throws {
        let result = PlanParser.parse(PlanFormat.example)
        #expect(result.errors.isEmpty)
        #expect(result.issues.filter { $0.severity == .warning && !$0.message.contains("library") }.isEmpty)
        #expect(PromptSnippet.text(equipment: Equipment.gym).contains("SetNo counts separately"))
    }
}
