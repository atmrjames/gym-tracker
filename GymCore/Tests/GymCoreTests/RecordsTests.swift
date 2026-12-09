import Foundation
import Testing
@testable import GymCore

@Suite struct Records {
    @Test func planBecomesBlocksWithSupersetRoundsAndLinkedRamps() throws {
        let plan = try #require(PlanParser.parse(try fixture("chatgpt-test-plan.csv")).plan)
        let w = WorkoutRecord(plan: plan)
        #expect(w.status == .planned && w.source == .plan && w.planID == plan.planID)
        #expect(w.blocks.count == 7)
        #expect(w.allSets.count == 19)
        let superset = w.blocks[6]
        #expect(superset.kind == .superset && superset.rounds == 2)
        #expect(superset.exercises.map(\.exercise) == ["Hammer Curls", "Dead Bug"])
        #expect(superset.exercises[1].cue == "Keep lower back supported; slow controlled extension")
        #expect(w.blocks[5].linkedTo == 6)
        #expect(w.blocks[2].exercises[0].sets.map(\.kind) == [.ramp, .ramp, .working, .working, .working])
    }

    @Test func planIDsAreStableAcrossReimports() throws {
        let text = try fixture("chatgpt-test-plan.csv")
        let a = WorkoutRecord(plan: try #require(PlanParser.parse(text).plan))
        let b = WorkoutRecord(plan: try #require(PlanParser.parse(text).plan))
        #expect(a.id == b.id && a.allSets.map(\.id) == b.allSets.map(\.id))
        #expect(Set(a.allSets.map(\.id)).count == 19)
    }

    @Test func fitbodSessionsBecomeCompletedWorkouts() throws {
        let rows = try FitBod.parse(sample)
        let workouts = WorkoutRecord.fromFitBod(rows)
        #expect(workouts.count == 2)
        let w = workouts[0]
        #expect(w.status == .completed && w.source == .fitbod)
        #expect(w.blocks.map { $0.exercises[0].exercise } == ["Cable Row", "Dumbbell Lateral Raise", "Isometric Leg Extension"])
        #expect(w.blocks[0].exercises[0].sets.map(\.kind) == [.ramp, .working])
        #expect(w.blocks[2].exercises[0].sets[0].durationS == 60 && w.blocks[2].exercises[0].sets[0].reps == nil)
        #expect(w.startedAt == FitBod.date("2026-12-06 07:57:07 +0000"))
    }

    @Test func warmupBeforeAMainSetIsARampOtherwiseAWarmupExercise() throws {
        let text = """
        Date,Exercise,Reps,Weight(kg),Duration(s),Distance(m),Incline,Resistance,isWarmup,Note,multiplier
        2026-12-07 07:00:00 +0000,Cycling - Stationary, 0,0.0,300.0,0.0,0.0,0.0,true,, 0.0
        2026-12-07 07:00:00 +0000,Lat Pulldown, 10,0.0,0.0,0.0,0.0,0.0,true,, 1.0
        2026-12-07 07:00:00 +0000,Lat Pulldown, 8,45.0,0.0,0.0,0.0,0.0,true,, 1.0
        2026-12-07 07:00:00 +0000,Lat Pulldown, 10,65.0,0.0,0.0,0.0,0.0,false,, 1.0
        """
        let w = try #require(WorkoutRecord.fromFitBod(try FitBod.parse(text)).first)
        #expect(w.blocks[0].exercises[0].sets.map(\.kind) == [.warmup])
        #expect(w.blocks[1].exercises[0].sets.map(\.kind) == [.ramp, .ramp, .working])
    }

    @Test func fitbodToRecordsToLegacyRoundTrips() throws {
        let rows = try FitBod.parse(sample)
        #expect(FitBod.rows(from: WorkoutRecord.fromFitBod(rows)) == rows)
    }

    @Test func legacyExportExcludesPlannedAndSkipped() throws {
        var w = WorkoutRecord(plan: try #require(PlanParser.parse(try fixture("chatgpt-test-plan.csv")).plan))
        w.startedAt = FitBod.date("2026-12-10 08:00:00 +0000")
        #expect(FitBod.rows(from: [w]).isEmpty)
        w.blocks[2].exercises[0].sets[2].status = .completed
        w.blocks[2].exercises[0].sets[2].reps = 11
        w.blocks[2].exercises[0].sets[2].weightKg = 125
        w.blocks[2].exercises[0].sets[3].status = .skipped
        let out = FitBod.rows(from: [w])
        #expect(out == [FitBodRow(date: "2026-12-10 08:00:00 +0000", exercise: "Cable Row", reps: 11, weightKg: 125, multiplier: 1)])
    }

    @Test func libraryFromFitBodHistory() throws {
        let lib = ExerciseLibrary.seed(fromFitBod: try FitBod.parse(sample))
        #expect(lib.match("Dumbbell Lateral Raise")?.weightMode == .perSide)
        #expect(lib.match("Running")?.measurement == .durationDistance)
        #expect(lib.match("Isometric Leg Extension")?.measurement == .duration)
        #expect(lib.match("Cable Row")?.weightMode == .stack && lib.match("Cable Row")?.needsConfirmation == true)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["GYM_FITBOD_EXPORT"] != nil))
    func realHistoryRoundTripsThroughRecords() throws {
        let text = try String(contentsOfFile: try #require(ProcessInfo.processInfo.environment["GYM_FITBOD_EXPORT"]), encoding: .utf8)
        let rows = try FitBod.parse(text)
        let library = ExerciseLibrary.seed(fromFitBod: rows)
        let workouts = WorkoutRecord.fromFitBod(rows, library: library)
        #expect(workouts.count == FitBod.sessions(rows).count)  // one workout per FitBod session; the count grows with each new export
        #expect(workouts.reduce(0) { $0 + $1.allSets.count } == rows.count)
        #expect(Set(workouts.flatMap { $0.allSets.map(\.id) }).count == rows.count)
        #expect(FitBod.rows(from: workouts, library: library) == rows)
        // Milestone 3 acceptance: the app's WorkoutExport.csv holds FitBod's rows exactly, in FitBod's order and layout
        // (FitBod's own file also has a few stray blank lines, which aren't kept).
        let legacy = FitBod.legacyExport(workouts, library: library)
        #expect(try FitBod.parse(legacy) == rows)
        #expect(legacy == text.split(separator: "\n", omittingEmptySubsequences: true).joined(separator: "\n"))
        #expect(FitBod.missingSessions(in: rows, from: rows).isEmpty)
        #expect(library.exercises.count == 210)
        // The seed library knows ChatGPT's bike name through its alias.
        #expect(library.match("Upright Bike")?.name == "Cycling - Stationary")
        let plan = PlanParser.parse(try fixture("chatgpt-test-plan.csv"), library: library)
        #expect(plan.issues.map(\.message) == ["Thoracic Rotation isn't in your library: map it to an existing exercise or create it."])
    }
}
