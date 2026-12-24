import Foundation
import Testing
@testable import GymCore

@Suite struct Exports {
    /// The test plan, done: every set logged at target (low end of range), one skipped, effort and tags on Cable Row.
    func loggedPlan() throws -> WorkoutRecord {
        var w = WorkoutRecord(plan: try #require(PlanParser.parse(try fixture("chatgpt-test-plan.csv")).plan))
        w.status = .completed
        w.source = .app
        w.startedAt = Date(timeIntervalSince1970: 1_765_350_000)   // 10 Dec 2025, 18:00 Sydney
        w.endedAt = w.startedAt!.addingTimeInterval(45 * 60)
        w.sessionRPE = 7
        w.notes = "Felt good"
        for b in w.blocks.indices {
            for e in w.blocks[b].exercises.indices {
                for s in w.blocks[b].exercises[e].sets.indices {
                    var set = w.blocks[b].exercises[e].sets[s]
                    set.status = .completed
                    set.reps = set.targetReps?.min
                    set.weightKg = set.targetWeightKg
                    set.durationS = set.targetDurationS
                    w.blocks[b].exercises[e].sets[s] = set
                }
            }
        }
        w.blocks[1].exercises[0].sets[0].status = .skipped
        w.blocks[2].exercises[0].effortRPE = 8
        w.blocks[2].exercises[0].feedbackTags = ["Good technique"]
        return w
    }

    @Test func historyHasOneRowPerSetInExecutionOrderWithEffortOnTheLastWorkingSet() throws {
        let w = try loggedPlan()
        let table = CSVTable(text: HistoryCSV.write([w], exportedAt: w.endedAt!))
        #expect(table.rows.count == 19)
        let exercises = (0..<table.rows.count).map { table.value("Exercise", row: $0) }
        #expect(Array(exercises.suffix(4)) == ["Hammer Curls", "Dead Bug", "Hammer Curls", "Dead Bug"])
        let row = (0..<table.rows.count).filter { table.value("Exercise", row: $0) == "Cable Row" }
        #expect(row.map { table.value("EffortValue", row: $0) } == ["", "", "", "", "2"])
        #expect(table.value("EffortScale", row: row[4]) == "RIR")
        #expect(table.value("FeedbackTags", row: row[4]) == "goodTechnique")
        #expect(table.value("SetNo", row: row[3]) == "2" && table.value("SetType", row: row[3]) == "working")
        #expect(table.value("StartedAt", row: 0) == "2025-12-10T18:00:00+11:00")
        #expect(table.value("WorkoutNote", row: 0) == "Felt good" && table.value("WorkoutNote", row: 1) == "")
        #expect(table.value("SetStatus", row: 1) == "skipped")
        #expect(table.value("Cue", row: row[0]) == "Keep torso stable and avoid momentum" && table.value("Cue", row: row[1]) == "")
    }

    @Test func legacyExportFollowsTheOrderSetsWereDone() throws {
        let rows = try FitBod.parse(FitBod.legacyExport([try loggedPlan()]))
        #expect(rows.count == 18)   // skipped mobility left out
        #expect(Array(rows.suffix(4).map(\.exercise)) == ["Hammer Curls", "Dead Bug", "Hammer Curls", "Dead Bug"])
        #expect(rows.first?.isWarmup == true && rows.first?.exercise == "Upright Bike")
        #expect(rows.first { $0.exercise == "Dumbbell Lateral Raise" }?.multiplier == 2)
    }

    @Test func overwritingWorkoutExportOnlyWhenNothingWouldBeLost() throws {
        let fitbod = try FitBod.parse(sample)
        let history = WorkoutRecord.fromFitBod(fitbod)
        #expect(FitBod.missingSessions(in: fitbod, from: try FitBod.parse(FitBod.legacyExport(history))).isEmpty)
        #expect(FitBod.missingSessions(in: fitbod, from: try FitBod.parse(FitBod.legacyExport([history[1]]))) == [fitbod[0].date])
        // A session the app wrote itself last time (then edited or deleted) doesn't block the overwrite.
        #expect(FitBod.missingSessions(in: fitbod, from: try FitBod.parse(FitBod.legacyExport([history[1]])), written: [fitbod[0].date]).isEmpty)
        #expect(FitBod.describeSession(fitbod[0].date, in: fitbod).hasPrefix(String(fitbod[0].date.prefix(16)) + ": " + fitbod[0].exercise + " x"))
        #expect(ExportFile.legacy.isOwnContent(sample) && !ExportFile.history.isOwnContent(sample))
        #expect(ExportFile.context.isOwnContent("\u{FEFF}\n") && !ExportFile.context.isOwnContent("My notes"))
    }

    @Test func contextPackListsLoadsRecentWorkAndGaps() throws {
        var library = ExerciseLibrary([ExerciseRef(name: "Cable Row", equipment: Equipment.named("Mid pulley"), weightMode: .stack)])
        library.upsert(ExerciseRef(name: "Barbell Squat"), matching: "Barbell Squat")
        let w = try loggedPlan()
        let md = ContextPack.markdown(.init(exportedAt: w.endedAt!, equipment: Equipment.gym, library: library, workouts: [w],
                                            contextLog: ("Health context log.docx", w.endedAt!.addingTimeInterval(-20 * 86_400))))
        #expect(md.hasPrefix(ContextPack.title))
        #expect(md.contains("- Press station: 10-35 by 5, 45-125 by 10, 140-200 by 15 kg"))
        #expect(md.contains("- Dumbbell pairs: 3-10 by 1, 12.5, 15 kg per hand (pairs)"))
        #expect(md.contains("- **Cable Row** (Mid pulley; stack)"))
        #expect(md.contains("  - Recent: 2025-12-10 125 x 10, 115 x 12, 12 RIR 2"))
        #expect(md.contains("- Barbell Squat (never logged)"))
        #expect(md.contains("Context log: the Google Doc \"Health and Workout Context Log\"") && !md.contains("docx"))
        #expect(md.contains("Cable Row: ramps 85 x 6, 105 x 3 | 125 x 10, 115 x 12, 12 | RPE 8 (RIR 2) | good technique"))
        #expect(md.contains("- Now: active today, 1 of the last 4 days."))
        #expect(md.contains("Apple Health isn't connected"))
        #expect(md.contains("## Muscle recovery") && md.contains("- Ready (90%+): Chest, "))

        var run = Activity(date: w.startedAt!.addingTimeInterval(-86_400), kind: .run, name: "Running", minutes: 31.6, km: 5.12)
        run.effort = 6
        run.temperatureC = 22.4
        run.humidity = 0.6
        run.measured = ActivityMetrics()
        run.measured?.climbM = 84.2
        run.measured?.avgPowerW = 251
        run.measured?.maxPowerW = 340
        let stroll = Activity(date: w.startedAt!.addingTimeInterval(-2 * 86_400), kind: .walk, name: "Walking", minutes: 40, km: 3)
        let withHealth = ContextPack.markdown(.init(exportedAt: w.endedAt!, equipment: [], library: library, workouts: [w], cardio: [run, stroll]))
        #expect(withHealth.contains("- Now: active today, 2 of the last 4 days."))
        #expect(withHealth.contains("- Latest Apple Health workout: 2025-12-09T"))
        #expect(withHealth.contains("Running, 32 min, 5.1 km, effort 6 (Moderate), 22°C, 60% humidity, dew point 14°C, climb 84 m, power 251 W (max 340)\n"))
        #expect(withHealth.contains("Walking, 40 min, 3.0 km (light workout: doesn't count towards the cycle)"))
        #expect(!withHealth.contains("Apple Health isn't connected"))
    }

    @Test func promptSnippetNamesColumnsAndLoads() {
        let text = PromptSnippet.text(equipment: Equipment.gym)
        #expect(text.contains(PlanWriter.columns.joined(separator: ",")))
        #expect(text.contains("Dumbbell pairs: 3-10 by 1, 12.5, 15 kg per hand"))
    }

    @Test func backupRoundTripsEverything() throws {
        var w = try loggedPlan()
        w.blocks[0].exercises[0].sets[0].loggedAt = w.startedAt
        w.blocks[2].exercises[0].notes = "Grip slipped"
        var row = ExerciseRef(name: "Cable Row", aliases: ["Seated Cable Row"], equipment: Equipment.named("Mid pulley"), weightMode: .stack)
        row.primaryMuscles = [.upperBack, .lats]
        row.preference = .preferred
        row.precautions = "Neutral spine"
        let backup = Backup(exportedAt: w.endedAt!, library: [row], workouts: [w])
        let text = try backup.json()
        #expect(Backup.isBackup(text) && ExportFile.backup.isOwnContent(text) && !ExportFile.history.isOwnContent(text))
        #expect(try Backup.read(text) == backup)
        #expect(throws: Backup.Problem.notABackup) { try Backup.read("{\"hello\": 1}") }
        #expect(throws: Backup.Problem.newerVersion(2)) {
            try Backup.read(text.replacingOccurrences(of: "\"gymAppBackup\":1", with: "\"gymAppBackup\":2"))
        }
    }
}
