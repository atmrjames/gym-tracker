#if canImport(SwiftData)
import Foundation
import SwiftData
import Testing
import GymCore
@testable import GymStore

/// Claude's edits applied to the store (James, 18 Dec: Claude can change plans and the library).
@MainActor
@Suite struct SyncApply {
    func planned(_ store: GymStore) throws -> Workout {
        let url = try #require(Bundle.module.url(forResource: "Fixtures/chatgpt-test-plan.csv", withExtension: nil))
        let plan = try #require(PlanParser.parse(try String(contentsOf: url, encoding: .utf8)).plan)
        let record = WorkoutRecord(plan: plan)
        try store.upsert([record])
        return try #require(try store.workout(uid: record.id))
    }

    func change(_ uid: String, _ target: SyncChange.Target, _ key: String, _ op: SyncChange.Op,
                before: [String: JSONValue]? = nil, after: [String: JSONValue]? = nil) -> SyncChange {
        SyncChange(seq: 1, workoutUid: uid, target: target, targetKey: key, op: op, before: before, after: after)
    }

    @Test func takesAnExerciseOutOfAPlanAndPutsItBack() throws {
        let (_, store) = try makeStore()
        let w = try planned(store)
        let block = try #require(w.orderedBlocks.first { $0.orderedExercises.count >= 2 })
        let b = w.orderedBlocks.firstIndex { $0 === block }! + 1
        let names = block.orderedExercises.map(\.exerciseName)
        try #require(names[0] != names[1])
        let doc = SyncWorkout(Self.record(store, w))
        let exDoc = doc.blocks[b - 1].exercises[0]
        let data = try JSONEncoder().encode(exDoc)
        let ex = try JSONDecoder().decode(JSONValue.self, from: data)
        let out = change(w.uid.uuidString, .exercise, "b\(b)e1", .delete,
                         before: ["blockOrder": .number(Double(b)), "exerciseOrder": .number(1), "exercise": ex])
        #expect(try store.apply(out) == .applied)
        #expect(block.orderedExercises.map(\.exerciseName) == Array(names.dropFirst()))
        #expect(block.orderedExercises.map(\.order) == Array(0..<names.count - 1))
        // A stale edit (the exercise there now isn't the one named) does nothing.
        #expect(try store.apply(out) == .skipped)
        #expect(try store.apply(out.inverse) == .applied)
        #expect(block.orderedExercises.map(\.exerciseName) == names)
        #expect(block.orderedExercises.first?.orderedSets.count == exDoc.sets.count)
    }

    static func record(_ store: GymStore, _ w: Workout) -> WorkoutRecord { GymStore.record(w) }

    /// A set logged under the wrong exercise moves to another, and back (James, 18 Dec); a side rest is set.
    @Test func movesASetToAnotherExerciseAndBack() throws {
        let (_, store) = try makeStore()
        let w = try planned(store)
        let block = try #require(w.orderedBlocks.first { $0.orderedExercises.count >= 2 })
        let b = w.orderedBlocks.firstIndex { $0 === block }! + 1
        let (first, second) = (block.orderedExercises[0], block.orderedExercises[1])
        let set = try #require(first.orderedSets.last)
        let (count1, count2) = (first.orderedSets.count, second.orderedSets.count)
        let move = change(w.uid.uuidString, .set, set.uid.uuidString, .update,
                          before: ["exercise": .string("b\(b)e1"), "order": .number(Double(count1))],
                          after: ["exercise": .string("b\(b)e2"), "order": .number(Double(count2 + 1))])
        #expect(try store.apply(move) == .applied)
        #expect(set.workoutExercise === second && second.orderedSets.last === set && first.orderedSets.count == count1 - 1)
        #expect(try store.apply(move.inverse) == .applied)
        #expect(set.workoutExercise === first && first.orderedSets.last === set && second.orderedSets.count == count2)
        #expect(try store.apply(change(w.uid.uuidString, .exercise, "b\(b)e1", .update, after: ["sideRestS": .number(60)])) == .applied)
        #expect(first.sideRestS == 60)
        #expect(GymStore.record(w).blocks[b - 1].exercises[0].sideRestS == 60)
    }

    @Test func setsAnExerciseToAvoidAndBack() throws {
        let (_, store) = try makeStore()
        let e = Exercise(name: "Leg Press"); e.aliases = ["Machine Leg Press"]; e.notes = "Seat on 5"
        store.context.insert(e)
        try store.context.save()
        let set = change("library", .exerciseDef, e.uid.uuidString, .update,
                         before: ["preference": .null, "notes": .string("Seat on 5")],
                         after: ["preference": .string("avoid"), "notes": .string("Seat on 5\nAvoid until the physio clears it")])
        #expect(try store.apply(set) == .applied)
        #expect(e.preferenceRaw == "avoid" && e.notes?.hasSuffix("clears it") == true)
        #expect(store.libraryName(set) == "Leg Press")
        #expect(set.summary.contains("preference blank → \"avoid\""))
        #expect(try store.apply(set.inverse) == .applied)
        #expect(e.preferenceRaw == nil && e.notes == "Seat on 5")
        let item = try #require(try store.libraryItems().first { $0.key == e.uid.uuidString })
        #expect(item.kind == "exercise" && item.doc["name"] == .string("Leg Press") && item.doc["uses"] == .number(0))
    }

    @Test func createsAndDeletesExercisesAndEquipment() throws {
        let (_, store) = try makeStore()
        let uid = UUID().uuidString
        let add = change("library", .exerciseDef, uid, .insert, after: ["doc": .object([
            "name": .string("Spanish Squat"), "primaryMuscles": .array([.string("quads"), .string("knees")]), "measurement": .string("duration"),
        ])])
        #expect(try store.apply(add) == .applied)
        let made = try #require(try store.context.fetch(FetchDescriptor<Exercise>()).first { $0.name == "Spanish Squat" })
        #expect(made.uid.uuidString == uid && made.primaryMuscles == ["quads"] && made.measurementRaw == "duration")
        #expect(add.summary == "Added exercise Spanish Squat")
        #expect(try store.apply(add.inverse) == .applied)
        #expect(try store.context.fetch(FetchDescriptor<Exercise>()).allSatisfy { $0.name != "Spanish Squat" })

        let q = UUID().uuidString
        let rings = change("library", .equipment, q, .insert, after: ["doc": .object([
            "name": .string("Rings"), "kind": .string("accessory"), "availableKg": .array([.number(0)]),
        ])])
        #expect(try store.apply(rings) == .applied)
        #expect(try store.libraryItems().contains { $0.kind == "equipment" && $0.doc["name"] == .string("Rings") })
        let heavier = change("library", .equipment, q, .update, before: ["availableKg": .array([.number(0)])],
                             after: ["availableKg": .array([.number(20), .number(10)])])
        #expect(try store.apply(heavier) == .applied)
        #expect(try store.context.fetch(FetchDescriptor<GymEquipment>()).first { $0.name == "Rings" }?.availableKg == [10, 20])
        // Days and settings are the app's own: the store leaves them.
        #expect(try store.apply(change("library", .day, "2026-12-19", .insert, after: ["doc": .object(["plan": .string("rest")])])) == .skipped)
    }

    @Test func anExerciseWithHistoryIsNeverDeleted() throws {
        let (_, store) = try makeStore()
        let url = try #require(Bundle.module.url(forResource: "Fixtures/chatgpt-test-plan.csv", withExtension: nil))
        let plan = try #require(PlanParser.parse(try String(contentsOf: url, encoding: .utf8)).plan)
        let first = try #require(WorkoutRecord(plan: plan).blocks.first?.exercises.first?.exercise)
        store.context.insert(Exercise(name: first))
        try store.context.save()
        _ = try planned(store)
        let used = try #require(try store.context.fetch(FetchDescriptor<Exercise>()).first { !($0.uses ?? []).isEmpty })
        #expect(try store.apply(change("library", .exerciseDef, used.uid.uuidString, .delete, before: ["doc": .object([:])])) == .skipped)
    }
}
#endif
