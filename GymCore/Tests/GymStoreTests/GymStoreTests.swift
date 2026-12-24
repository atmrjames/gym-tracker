#if canImport(SwiftData)
import Foundation
import SwiftData
import Testing
import GymCore
@testable import GymStore

let fitbodSample = """
Date,Exercise,Reps,Weight(kg),Duration(s),Distance(m),Incline,Resistance,isWarmup,Note,multiplier
2026-12-06 07:57:07 +0000,Cable Row, 6,85.0,0.0,0.0,0.0,0.0,true,, 1.0
2026-12-06 07:57:07 +0000,Cable Row, 11,125.0,0.0,0.0,0.0,0.0,false,, 1.0
2026-12-06 07:57:07 +0000,Dumbbell Lateral Raise, 10,10.0,0.0,0.0,0.0,0.0,false,, 2.0
2026-12-06 07:57:07 +0000,Dumbbell Lateral Raise, 10,10.0,0.0,0.0,0.0,0.0,false,"Left 9, right 10", 2.0
2026-12-06 07:57:07 +0000,Dumbbell Lateral Raise, 10,10.0,0.0,0.0,0.0,0.0,false,, 2.0
2026-12-06 07:57:07 +0000,Isometric Leg Extension, 0,35.0,60.0,0.0,0.0,0.0,false,, 0.0
2026-12-05 08:29:15 +0000,Running, 0,0.0,3732.5081663131714,9252.552809666342,0.0,0.0,false,, 0.0
"""

@MainActor
func makeStore() throws -> (ModelContainer, GymStore) {
    let container = try GymSchema.container(inMemory: true)
    return (container, GymStore(container.mainContext))
}

@MainActor
func count<T: PersistentModel>(_ type: T.Type, _ store: GymStore) throws -> Int {
    try store.context.fetchCount(FetchDescriptor<T>())
}

/// Legacy rows in the original file's session order, so they can be compared line for line.
@MainActor
func legacyRows(_ store: GymStore, sessionOrder: [String]) throws -> [FitBodRow] {
    let byDate = Dictionary(uniqueKeysWithValues: try store.records().map { ($0.legacyDate ?? "", $0) })
    return FitBod.rows(from: sessionOrder.compactMap { byDate[$0] })
}

@MainActor
@Suite struct Store {
    @Test func fitbodImportIsIdempotent() throws {
        let (_, store) = try makeStore()
        let rows = try FitBod.parse(fitbodSample)
        let first = try store.importFitBod(rows)
        #expect(first.workoutsAdded == 2 && first.setsAdded == 7)
        let second = try store.importFitBod(rows)
        #expect(second.workoutsAdded == 0 && second.setsAdded == 0 && second.setsUpdated == 0 && second.setsUnchanged == 7)
        #expect(try count(Workout.self, store) == 2)
        #expect(try count(WorkoutSet.self, store) == 7)
        #expect(try count(Exercise.self, store) == 4)
    }

    @Test func legacyExportMatchesTheOriginalRows() throws {
        let (_, store) = try makeStore()
        let rows = try FitBod.parse(fitbodSample)
        try store.importFitBod(rows)
        #expect(try legacyRows(store, sessionOrder: FitBod.sessions(rows).map(\.date)) == rows)
    }

    @Test func correctedFitBodSetUpdatesInPlace() throws {
        let (_, store) = try makeStore()
        try store.importFitBod(try FitBod.parse(fitbodSample))
        let corrected = fitbodSample.replacingOccurrences(of: "Cable Row, 11,125.0", with: "Cable Row, 12,125.0")
        let result = try store.importFitBod(try FitBod.parse(corrected))
        #expect(result.setsUpdated == 1 && result.setsAdded == 0)
        let reps = try store.context.fetch(FetchDescriptor<WorkoutSet>()).compactMap(\.reps)
        #expect(reps.contains(12) && !reps.contains(11))
    }

    @Test func libraryEditsSurviveFitBodReimport() throws {
        let (_, store) = try makeStore()
        let rows = try FitBod.parse(fitbodSample)
        try store.importFitBod(rows)
        let filled = """
        FormatVersion,Exercise,PrimaryMuscles,SecondaryMuscles,Preference,Precautions
        1,Cable Row,Upper back; Lats,Biceps,preferred,Neutral spine
        """
        let merged = LibraryCSV.parse(filled, into: try store.library())
        #expect(merged.errors.isEmpty)
        try store.upsert(library: merged.library)
        try store.importFitBod(rows)
        let row = try #require(try store.library().match("Cable Row"))
        #expect(row.primaryMuscles == [.upperBack, .lats] && row.preference == .preferred && row.precautions == "Neutral spine")
        #expect(try count(Exercise.self, store) == 4)
        // Workouts point at the library entry.
        let uses = try store.context.fetch(FetchDescriptor<WorkoutExercise>()).filter { $0.exerciseName == "Cable Row" }
        #expect(uses.count == 1 && uses[0].exercise?.precautions == "Neutral spine")
    }

    @Test func mergedExerciseMovesItsHistory() throws {
        let (_, store) = try makeStore()
        try store.importFitBod(try FitBod.parse(fitbodSample))
        let text = """
        FormatVersion,Exercise,Aliases,PrimaryMuscles
        1,Cable Row,Isometric Leg Extension,Upper back
        """
        let merged = LibraryCSV.parse(text, into: try store.library())
        #expect(merged.merged == ["Isometric Leg Extension → Cable Row"])
        try store.upsert(library: merged.library)
        #expect(try count(Exercise.self, store) == 3)
        let uses = try store.context.fetch(FetchDescriptor<WorkoutExercise>()).filter { $0.exerciseName == "Isometric Leg Extension" }
        #expect(uses.count == 1 && uses[0].exercise?.name == "Cable Row")
        // History keeps its original name, so the legacy export is unchanged.
        let rows = try FitBod.parse(fitbodSample)
        #expect(try legacyRows(store, sessionOrder: FitBod.sessions(rows).map(\.date)) == rows)
    }

    @Test func exercisesLinkToTheGymsEquipmentBothWays() throws {
        let (_, store) = try makeStore()
        let text = """
        FormatVersion,Exercise,Equipment,PrimaryMuscles
        1,Dumbbell Bench Press,Adjustable bench; Dumbbells,Chest
        1,Lat Pulldown,High pulley,Lats
        1,Cable Tricep Pushdown,High pulley,Triceps
        """
        try store.upsert(library: LibraryCSV.parse(text, into: ExerciseLibrary()).library)
        let equipment = try store.context.fetch(FetchDescriptor<GymEquipment>())
        let pulley = try #require(equipment.first { $0.name == "Pulley station" })
        #expect(Set((pulley.exercises ?? []).map(\.name)) == ["Lat Pulldown", "Cable Tricep Pushdown"])
        let bench = try #require(try store.context.fetch(FetchDescriptor<Exercise>()).first { $0.name == "Dumbbell Bench Press" })
        #expect(Set((bench.equipment ?? []).map(\.name)) == ["Adjustable bench", "Dumbbell pairs"])
        #expect(try store.library().match("Dumbbell Bench Press")?.equipment == .dumbbells)
    }

    /// The most the equipment has, for the warning when a weight is more (James, 18 Dec: 35 kg on dumbbells).
    @Test func heaviestLoadIsPerHandForDumbbells() throws {
        let (_, store) = try makeStore()
        try store.seedGym()
        try store.upsert(library: LibraryCSV.parse("FormatVersion,Exercise,Equipment\n1,Dumbbell Bench Press,Adjustable bench; Dumbbells\n1,Push-up,", into: ExerciseLibrary()).library)
        let bench = try #require(try store.context.fetch(FetchDescriptor<Exercise>()).first { $0.name == "Dumbbell Bench Press" })
        let entry = WorkoutExercise(order: 0, exerciseName: bench.name)
        store.context.insert(entry)
        entry.exercise = bench
        entry.weightModeRaw = WeightMode.perSide.rawValue
        #expect(entry.heaviestLoadKg == 15)
        entry.weightModeRaw = WeightMode.total.rawValue
        #expect(entry.heaviestLoadKg == 30)
        entry.weightModeRaw = WeightMode.bodyweight.rawValue
        #expect(entry.heaviestLoadKg == nil)
    }

    @Test func gymSeedIsIdempotent() throws {
        let (_, store) = try makeStore()
        try store.seedGym()
        let gym = try store.seedGym()
        #expect(try count(Gym.self, store) == 1)
        #expect(gym.equipment?.count == Equipment.gym.count)
        #expect(gym.equipment?.first { $0.name == "Dumbbell pairs" }?.availableKg.first == 3)
        #expect(gym.equipment?.first { $0.name == "Pulley station" }?.setups?.count == Equipment.pulleySetups.count)
    }

    /// The 19 Dec rework on a store set up the old way: old pulley pieces become setups, photos and links move.
    @Test func equipmentReworkMovesOldPiecesIntoThePulleyStation() throws {
        let (_, store) = try makeStore()
        let gym = Gym(name: "My gym"); store.context.insert(gym)
        let old: [(String, String, [Double], Bool)] = [("High pulley", "weightStack", Equipment.oldStackLoads, false),
            ("Leg press machine", "weightStack", Equipment.oldStackLoads, false), ("Dumbbells", "freeWeights", Array(stride(from: 1.0, through: 10, by: 1)) + [12.5, 15], true),
            ("Medicine ball", "accessory", [], false)]
        for (n, k, kg, ps) in old { let q = GymEquipment(name: n, kind: k, availableKg: kg, perSide: ps); store.context.insert(q); q.gym = gym }
        let high = try store.context.fetch(FetchDescriptor<GymEquipment>()).first { $0.name == "High pulley" }!
        high.photo = Data([1, 2, 3])
        try store.context.save()
        try store.upsert(library: LibraryCSV.parse("FormatVersion,Exercise,Equipment\n1,Lat Pulldown,High pulley\n1,Leg Press,Leg press machine", into: ExerciseLibrary()).library)
        try store.reworkEquipment()
        try store.reworkEquipment()
        let pieces = try store.context.fetch(FetchDescriptor<GymEquipment>())
        #expect(!pieces.contains { $0.name == "High pulley" || $0.name == "Leg press machine" || $0.name == "Dumbbells" })
        let station = try #require(pieces.first { $0.name == "Pulley station" })
        #expect(station.availableKg.first == 10)
        #expect(station.photos?.first?.setupName == "High pulley")
        #expect(Set((station.exercises ?? []).map(\.name)) == ["Lat Pulldown", "Leg Press"])
        #expect(pieces.first { $0.name == "Dumbbell pairs" }?.availableKg.first == 3)
        #expect(pieces.first { $0.name == "Medicine ball" }?.availableKg == [6])
        #expect(pieces.contains { $0.name == "Speed bag" })
    }

    /// Merging keeps each logged exercise's equipment and weight mode, and splits back.
    @Test func libraryReworkMergesAndSplitsBack() throws {
        let (_, store) = try makeStore()
        try store.seedGym()
        try store.upsert(library: LibraryCSV.parse("""
        FormatVersion,Exercise,Equipment,WeightMode,PrimaryMuscles
        1,Machine Bench Press,Press station,stack,Chest
        1,Dumbbell Bench Press,Dumbbells; Adjustable bench,perSide,Chest
        """, into: ExerciseLibrary()).library)
        let x = try store.context.fetch(FetchDescriptor<Exercise>())
        for (i, e) in x.enumerated() {
            let use = WorkoutExercise(order: i, exerciseName: e.name); store.context.insert(use); use.exercise = e
            let photo = ExerciseSetupPhoto(data: Data([UInt8(i)]), order: 0); store.context.insert(photo); photo.exercise = e
        }
        try store.context.save()
        try store.reworkLibrary()
        #expect(try store.reworkLibrary().isEmpty)
        let bench = try #require(try store.context.fetch(FetchDescriptor<Exercise>()).first { $0.name == "Bench Press" })
        #expect(bench.orderedSetupPhotos.map(\.order) == [0, 1])   // both exercises' setup photos come along
        #expect(bench.uses?.count == 2)
        #expect(Set((bench.uses ?? []).compactMap(\.equipment)) == ["Press station", "Dumbbell pairs + Adjustable bench"])
        #expect(Set((bench.uses ?? []).compactMap(\.weightModeRaw)) == ["stack", "perSide"])
        #expect(bench.aliases.contains("Machine Bench Press"))
        try store.split(bench)
        let names = Set(try store.context.fetch(FetchDescriptor<Exercise>()).map(\.name))
        #expect(names.isSuperset(of: ["Machine Bench Press", "Dumbbell Bench Press"]) && !names.contains("Bench Press"))
    }

    /// James, 20 Dec: a later rework must never reset what he or Claude edited since the first.
    @Test func laterReworkKeepsEdits() throws {
        let (_, store) = try makeStore()
        try store.seedGym()
        try store.upsert(library: LibraryCSV.parse("""
        FormatVersion,Exercise,Equipment,WeightMode,PrimaryMuscles
        1,Machine Bench Press,Press station,stack,Chest
        1,Dumbbell Bench Press,Dumbbells; Adjustable bench,perSide,Chest
        1,Dumbbell Squat,Dumbbells,perSide,Quads
        1,Air Squats,,bodyweight,Quads
        """, into: ExerciseLibrary()).library)
        try store.reworkLibrary()
        var all = try store.context.fetch(FetchDescriptor<Exercise>())
        let bench = try #require(all.first { $0.name == "Bench Press" })
        bench.aliases = ["Chest Press"]
        var v = LibraryRework.Variants.read(bench.variantsJSON)
        var o = try #require(v.options)
        o[0].preference = .preferred; o[0].precautions = "Warm up."
        o[1].preference = .low; o[1].precautions = "Thumbs."
        v.options = o; bench.variantsJSON = v.json()
        let squat = try #require(all.first { $0.name == "Squat" })
        squat.aliases.removeAll { $0 == "Bodyweight Squat" }
        let squatFrom = LibraryRework.Variants.read(squat.variantsJSON).mergedFrom?.count
        try store.context.save()
        let before = all.map { GymStore.ref($0) }
        #expect(try store.reworkLibrary(from: LibraryRework.version - 1).isEmpty)
        all = try store.context.fetch(FetchDescriptor<Exercise>())
        let after = all.map { GymStore.ref($0) }
        #expect(Set(before.map(\.name)) == Set(after.map(\.name)))
        for b in before { #expect(after.first { $0.name == b.name } == b) }
        #expect(LibraryRework.Variants.read(squat.variantsJSON).mergedFrom?.count == squatFrom)
    }

    @Test func secondReworkMergesSpellingsAndSidesStretches() throws {
        let (_, store) = try makeStore()
        for n in ["Cat Cow", "Cat-cow", "Dead bugs", "Single Leg Wall Sit"] {
            let e = Exercise(name: n); store.context.insert(e)
            let use = WorkoutExercise(order: 0, exerciseName: n); store.context.insert(use); use.exercise = e
        }
        try store.context.save()
        try store.reworkLibrary()
        let all = try store.context.fetch(FetchDescriptor<Exercise>())
        #expect(all.filter { $0.name == "Cat Cow" }.count == 1 && !all.contains { $0.name == "Cat-cow" })
        #expect(all.first { $0.name == "Cat Cow" }?.uses?.count == 2)
        #expect(all.contains { $0.name == "Dead Bug" })
        #expect(all.first { $0.name == "Single Leg Wall Sit" }?.sideModeRaw == "eachSide")
    }

    @Test func planRoundTripsThroughTheStore() throws {
        let (_, store) = try makeStore()
        let url = try #require(Bundle.module.url(forResource: "Fixtures/chatgpt-test-plan.csv", withExtension: nil))
        let plan = try #require(PlanParser.parse(try String(contentsOf: url, encoding: .utf8)).plan)
        let record = WorkoutRecord(plan: plan)
        try store.upsert([record])
        let again = try store.upsert([record])
        #expect(again.setsAdded == 0 && again.setsUpdated == 0)
        // Stored records also carry the linked library exercise's ID; everything else round-trips.
        let stored = try store.records(source: .plan).map { r -> WorkoutRecord in
            var r = r
            for b in r.blocks.indices { for e in r.blocks[b].exercises.indices { r.blocks[b].exercises[e].exerciseID = nil } }
            return r
        }
        #expect(stored == [record])
    }

    @Test func restoringABackupRebuildsAnEmptyStoreAndChangesNothingTwice() throws {
        let (_, source) = try makeStore()
        try source.importFitBod(try FitBod.parse(fitbodSample))
        let first = try #require(try source.context.fetch(FetchDescriptor<Workout>()).first)
        first.notes = "Restored note"
        first.sessionRPE = 7
        first.orderedBlocks[0].orderedExercises[0].effortRPE = 8
        try source.context.save()
        let backup = Backup(exportedAt: .now, library: try source.library().exercises, workouts: try source.records())

        let (_, target) = try makeStore()
        let restored = try target.restore(try Backup.read(try backup.json()))
        #expect(restored.workoutsAdded == backup.workouts.count && restored.setsAdded == backup.workouts.flatMap(\.allSets).count)
        // Library exercises get new IDs in a new store; everything else comes back as it was.
        func plain(_ r: [WorkoutRecord]) -> [WorkoutRecord] {
            r.map { w in
                var w = w
                for b in w.blocks.indices { for e in w.blocks[b].exercises.indices { w.blocks[b].exercises[e].exerciseID = nil } }
                return w
            }
        }
        #expect(plain(try target.records()) == plain(backup.workouts))
        #expect(try target.library().exercises.map(\.name).sorted() == backup.library.map(\.name).sorted())
        let again = try target.restore(backup)
        #expect(again.workoutsAdded == 0 && again.setsAdded == 0 && again.setsUpdated == 0)
        // A FitBod re-import (no notes or effort in it) leaves what the backup restored.
        try target.importFitBod(try FitBod.parse(fitbodSample))
        #expect(plain(try target.records()) == plain(backup.workouts))
    }

    @Test func deletingAWorkoutKeepsExercisesAndOtherHistory() throws {
        let (_, store) = try makeStore()
        let rows = try FitBod.parse(fitbodSample)
        try store.importFitBod(rows)
        let workouts = try store.context.fetch(FetchDescriptor<Workout>())
        let exercises = try count(Exercise.self, store)
        let removedSets = workouts[0].orderedBlocks.flatMap(\.orderedExercises).flatMap(\.orderedSets).count
        try store.delete(workouts[0])
        #expect(try count(Workout.self, store) == workouts.count - 1)
        #expect(try count(WorkoutSet.self, store) == rows.count - removedSets)
        #expect(try count(Exercise.self, store) == exercises)
        let history = HistoryCSV.write(try store.records(), exportedAt: .now)
        #expect(CSVTable(text: history).rows.count == (try count(WorkoutSet.self, store)))
    }

    @Test func reimportedPlanReplacesTheUnstartedOneOnly() throws {
        let (_, store) = try makeStore()
        let url = try #require(Bundle.module.url(forResource: "Fixtures/chatgpt-test-plan.csv", withExtension: nil))
        var plan = try #require(PlanParser.parse(try String(contentsOf: url, encoding: .utf8)).plan)
        try store.savePlan(WorkoutRecord(plan: plan))
        plan.rows.removeLast()
        try store.savePlan(WorkoutRecord(plan: plan))
        #expect(try count(Workout.self, store) == 1)
        #expect(try count(WorkoutSet.self, store) == plan.rows.count)
        let saved = try #require(try store.workout(uid: WorkoutRecord(plan: plan).id))
        saved.statusRaw = WorkoutStatus.active.rawValue
        #expect(throws: GymStore.StoreError.self) { try store.savePlan(WorkoutRecord(plan: plan)) }
    }

    @Test func planPastedIntoAStartedWorkoutGoesAfterItAndLeavesTheSavedPlanAlone() throws {
        let (container, store) = try makeStore()
        let url = try #require(Bundle.module.url(forResource: "Fixtures/chatgpt-test-plan.csv", withExtension: nil))
        let plan = try #require(PlanParser.parse(try String(contentsOf: url, encoding: .utf8)).plan)
        let record = WorkoutRecord(plan: plan)
        try store.savePlan(record)
        let empty = Workout(uid: UUID(), name: "Workout")
        empty.statusRaw = WorkoutStatus.active.rawValue
        container.mainContext.insert(empty)
        try store.append(record, to: empty)
        try store.append(record, to: empty)
        #expect(empty.name == plan.workoutName)
        #expect(empty.orderedBlocks.count == 2 * record.blocks.count)
        #expect(try count(WorkoutSet.self, store) == 3 * plan.rows.count)
        let saved = try #require(try store.workout(uid: record.id))
        #expect(saved.orderedBlocks.flatMap(\.orderedExercises).flatMap(\.orderedSets).count == plan.rows.count)
    }

    /// The real export, kept out of the repo. Run with GYM_FITBOD_EXPORT=/path/to/WorkoutExport.csv.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["GYM_FITBOD_EXPORT"] != nil))
    func realHistoryLoadsAndExportsUnchanged() throws {
        let (_, store) = try makeStore()
        let path = try #require(ProcessInfo.processInfo.environment["GYM_FITBOD_EXPORT"])
        let rows = try FitBod.parse(try String(contentsOfFile: path, encoding: .utf8))
        let start = Date()
        let first = try store.importFitBod(rows)
        print("Loaded \(first.workoutsAdded) workouts, \(first.setsAdded) sets in \(Date().timeIntervalSince(start)) s")
        #expect(first.setsAdded == rows.count)
        let second = try store.importFitBod(rows)
        #expect(second.setsAdded == 0 && second.setsUpdated == 0)
        #expect(try legacyRows(store, sessionOrder: FitBod.sessions(rows).map(\.date)) == rows)
    }
}
#endif
