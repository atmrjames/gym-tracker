#if canImport(SwiftData)
import Foundation
import SwiftData
import GymCore

/// Applies Claude's edits (pulled from the Worker) to the store, the same way worker/src/edits.ts applies them to
/// its copy. Positions in exercise keys are 1-based places in the sorted workout, as SyncWorkout writes them.
public extension GymStore {
    enum ApplyResult: Equatable, Sendable {
        case applied
        /// Its target is gone (deleted in the app since): nothing to do.
        case skipped
        /// Claude restored a workout it had deleted: the caller fetches the Worker's copy and calls `restore(_:)`.
        case needsRestore
    }

    /// Applies one change and saves. `deletedCopy` receives a workout's doc before Claude's delete removes it,
    /// so the app can undo the delete without the Worker.
    @discardableResult
    func apply(_ change: SyncChange, deletedCopy: ((SyncWorkout) -> Void)? = nil) throws -> ApplyResult {
        guard let uid = UUID(uuidString: change.workoutUid), let workout = try workout(uid: uid) else {
            if change.target == .workout, change.after?["deleted"]?.bool == false { return .needsRestore }
            return .skipped
        }
        let after = change.after ?? [:]
        switch (change.target, change.op) {
        case (.workout, .update):
            if after["deleted"]?.bool == true {
                deletedCopy?(SyncWorkout(Self.record(workout)))
                context.delete(workout)
                try context.save()
                return .applied
            }
            for (key, v) in after {
                switch key {
                case "name": if let s = v.string { workout.name = s }
                case "notes": workout.notes = v.string
                case "sessionRPE": workout.sessionRPE = v.double
                case "startedAt": workout.startedAt = SyncDate.date(v.string)
                case "endedAt": workout.endedAt = SyncDate.date(v.string)
                case "plannedFor": workout.plannedFor = v.string
                default: break
                }
            }
        case (.exercise, .update):
            guard let entry = exercise(in: workout, key: change.targetKey) else { return .skipped }
            for (key, v) in after {
                switch key {
                case "name":
                    if let s = v.string {
                        entry.exerciseName = s
                        entry.exercise = try context.fetch(FetchDescriptor<Exercise>())
                            .first { ([$0.name] + $0.aliases).contains { Self.key($0) == Self.key(s) } }
                    }
                case "effortRPE": entry.effortRPE = v.double
                case "effortRPERight": entry.effortRPERight = v.double
                case "notes": entry.notes = v.string
                case "feedbackTags": entry.feedbackTags = v.strings ?? []
                default: break
                }
            }
        case (.set, .update):
            guard let setUID = UUID(uuidString: change.targetKey),
                  let set = workout.orderedBlocks.flatMap({ $0.orderedExercises.flatMap(\.orderedSets) }).first(where: { $0.uid == setUID })
            else { return .skipped }
            for (key, v) in after {
                switch key {
                case "reps": set.reps = v.int
                case "weightKg": set.weightKg = v.double
                case "repsRight": set.repsRight = v.int
                case "weightKgRight": set.weightKgRight = v.double
                case "durationS": set.durationS = v.double
                case "distanceM": set.distanceM = v.double
                case "note": set.note = v.string
                case "status": if let s = v.string, SetStatus(rawValue: s) != nil { set.statusRaw = s }
                case "kind": if let s = v.string, SetType(rawValue: s) != nil { set.kindRaw = s }
                case "roundNo": if let n = v.int { set.roundNo = n }
                // A planned set's targets (James, 18 Dec: Claude can change a planned workout).
                case "targetRepsMin": set.targetRepsMin = v.int
                case "targetRepsMax": set.targetRepsMax = v.int
                case "targetWeightKg": set.targetWeightKg = v.double
                case "targetDurationS": set.targetDurationS = v.double
                case "targetRIR": set.targetRIR = v.int
                case "restS": set.restS = v.int
                default: break
                }
            }
        case (.set, .insert):
            guard let placed = change.placedSet,
                  let entry = exercise(in: workout, key: "b\(placed.block)e\(placed.exercise)") else { return .skipped }
            let record = placed.set.record
            if entry.orderedSets.contains(where: { $0.uid == record.id }) { return .applied }
            let order = (entry.orderedSets.map(\.order).max() ?? -1) + 1
            let set = WorkoutSet(uid: record.id, order: order)
            context.insert(set)
            _ = Self.apply(record, order: order, to: set)
            set.workoutExercise = entry
        case (.set, .delete):
            guard let setUID = UUID(uuidString: change.targetKey),
                  let set = workout.orderedBlocks.flatMap({ $0.orderedExercises.flatMap(\.orderedSets) }).first(where: { $0.uid == setUID })
            else { return .skipped }
            context.delete(set)
        default:
            return .skipped
        }
        try context.save()
        return .applied
    }

    /// Puts back a workout from its synced copy (Claude undid its delete, or the app's Undo).
    func restore(_ doc: SyncWorkout) throws {
        try upsert([doc.record])
    }

    private func exercise(in workout: Workout, key: String) -> WorkoutExercise? {
        guard let p = SyncChange.exercisePosition(key) else { return nil }
        let blocks = workout.orderedBlocks
        guard blocks.indices.contains(p.block - 1) else { return nil }
        let entries = blocks[p.block - 1].orderedExercises
        return entries.indices.contains(p.exercise - 1) ? entries[p.exercise - 1] : nil
    }
}
#endif
