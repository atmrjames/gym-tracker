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
        if change.isLibrary { return try applyLibrary(change) }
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
                case "sideRestS": entry.sideRestS = v.int
                default: break
                }
            }
        case (.set, .update):
            guard let setUID = UUID(uuidString: change.targetKey),
                  let set = workout.orderedBlocks.flatMap({ $0.orderedExercises.flatMap(\.orderedSets) }).first(where: { $0.uid == setUID })
            else { return .skipped }
            // Moved to another exercise (James, 18 Dec): "exercise" is the key it goes to, "order" its place there.
            if let to = after["exercise"]?.string {
                guard let entry = exercise(in: workout, key: to) else { return .skipped }
                var list = entry.orderedSets.filter { $0 !== set }
                list.insert(set, at: min(max((after["order"]?.int ?? list.count + 1) - 1, 0), list.count))
                set.workoutExercise = entry
                for (i, x) in list.enumerated() { x.order = i }
                try context.save()
                return .applied
            }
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
        case (.exercise, .delete):
            // Taken out of a plan that hasn't started (James, 18 Dec); the block's later exercises move up.
            guard let entry = exercise(in: workout, key: change.targetKey), let block = entry.block else { return .skipped }
            if let name = change.before?["exercise"]?.object?["name"]?.string, Self.key(name) != Self.key(entry.exerciseName) { return .skipped }
            context.delete(entry)
            for (i, e) in block.orderedExercises.filter({ $0 !== entry }).enumerated() { e.order = i }
        case (.exercise, .insert):
            guard let v = change.after, let b = v["blockOrder"]?.int, let e = v["exerciseOrder"]?.int, let ex = v["exercise"],
                  let data = try? JSONEncoder().encode(ex), let doc = try? JSONDecoder().decode(SyncExercise.self, from: data)
            else { return .skipped }
            let blocks = workout.orderedBlocks
            guard blocks.indices.contains(b - 1) else { return .skipped }
            let block = blocks[b - 1]
            var list = block.orderedExercises
            let entry = WorkoutExercise(order: 0, exerciseName: doc.name)
            context.insert(entry)
            entry.exercise = try context.fetch(FetchDescriptor<Exercise>())
                .first { ([$0.name] + $0.aliases).contains { Self.key($0) == Self.key(doc.name) } }
            entry.weightModeRaw = doc.weightMode; entry.sideModeRaw = doc.sideMode
            entry.cue = doc.cue; entry.progression = doc.progression; entry.notes = doc.notes
            entry.effortRPE = doc.effortRPE; entry.effortRPERight = doc.effortRPERight; entry.feedbackTags = doc.feedbackTags
            entry.sideRestS = doc.sideRestS
            for (si, sd) in doc.sets.sorted(by: { $0.order < $1.order }).enumerated() {
                let set = WorkoutSet(uid: sd.record.id, order: si)
                context.insert(set)
                _ = Self.apply(sd.record, order: si, to: set)
                set.workoutExercise = entry
            }
            list.insert(entry, at: min(max(e - 1, 0), list.count))
            entry.block = block
            for (i, x) in list.enumerated() { x.order = i }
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

    // MARK: The library (James, 18 Dec: Claude can change almost anything in the app)

    /// Exercises and equipment as uploaded for Claude. Days and settings live outside the store: the app adds them.
    func libraryItems() throws -> [SyncLibraryItem] {
        func text(_ s: String?) -> JSONValue { s.map(JSONValue.string) ?? .null }
        func list(_ a: [String]) -> JSONValue { .array(a.map(JSONValue.string)) }
        let exercises = try context.fetch(FetchDescriptor<Exercise>()).map { m -> SyncLibraryItem in
            SyncLibraryItem(kind: "exercise", key: m.uid.uuidString, doc: [
                "name": .string(m.name), "aliases": list(m.aliases), "equipmentNames": list(m.equipmentNames),
                "measurement": .string(m.measurementRaw), "weightMode": text(m.weightModeRaw), "sideMode": text(m.sideModeRaw),
                "primaryMuscles": list(m.primaryMuscles), "secondaryMuscles": list(m.secondaryMuscles),
                "tertiaryMuscles": list(m.tertiaryMuscles), "preference": text(m.preferenceRaw),
                "defaultRestS": m.defaultRestS.map { .number(Double($0)) } ?? .null, "precautions": text(m.precautions),
                "notes": text(m.notes), "link": text(m.link), "symbol": text(m.symbol), "uses": .number(Double(m.uses?.count ?? 0)),
            ])
        }
        let equipment = try context.fetch(FetchDescriptor<GymEquipment>()).map { q in
            SyncLibraryItem(kind: "equipment", key: q.uid.uuidString, doc: [
                "name": .string(q.name), "kind": .string(q.kind), "availableKg": .array(q.availableKg.map(JSONValue.number)),
                "perSide": .bool(q.perSide), "notes": text(q.notes), "exercises": .number(Double(q.exercises?.count ?? 0)),
            ])
        }
        return exercises + equipment
    }

    /// What a library change is about, for the list of Claude's edits: the exercise or equipment's name.
    func libraryName(_ change: SyncChange) -> String {
        if let n = (change.after?["doc"] ?? change.before?["doc"])?.object?["name"]?.string { return n }
        guard let uid = UUID(uuidString: change.targetKey) else { return change.target == .day ? "Calendar" : "Settings" }
        if change.target == .exerciseDef { return (try? context.fetch(FetchDescriptor<Exercise>(predicate: #Predicate { $0.uid == uid })).first?.name) ?? "Exercise" }
        return (try? context.fetch(FetchDescriptor<GymEquipment>(predicate: #Predicate { $0.uid == uid })).first?.name) ?? "Equipment"
    }

    /// An exercise or equipment change. Days and settings are the app's: skipped here.
    private func applyLibrary(_ change: SyncChange) throws -> ApplyResult {
        guard change.target == .exerciseDef || change.target == .equipment else { return .skipped }
        let uid = UUID(uuidString: change.targetKey)
        let fields: [String: JSONValue]
        switch change.op {
        case .insert: fields = change.after?["doc"]?.object ?? [:]
        case .update: fields = change.after ?? [:]
        case .delete:
            guard let uid else { return .skipped }
            if change.target == .exerciseDef {
                guard let m = try context.fetch(FetchDescriptor<Exercise>(predicate: #Predicate { $0.uid == uid })).first else { return .skipped }
                // Never take history with it: the Worker refuses this too.
                if !(m.uses ?? []).isEmpty { return .skipped }
                context.delete(m)
            } else {
                guard let q = try context.fetch(FetchDescriptor<GymEquipment>(predicate: #Predicate { $0.uid == uid })).first else { return .skipped }
                context.delete(q)
            }
            try context.save()
            return .applied
        case .unknown: return .skipped
        }

        if change.target == .exerciseDef {
            var m = try uid.flatMap { u in try context.fetch(FetchDescriptor<Exercise>(predicate: #Predicate { $0.uid == u })).first }
            if m == nil {
                guard change.op == .insert, let name = fields["name"]?.string else { return .skipped }
                let n = Exercise(name: name); if let uid { n.uid = uid }; context.insert(n); m = n
            }
            let x = m!
            for (k, v) in fields {
                switch k {
                case "name": if let s = v.string, !s.isEmpty { x.name = s }
                case "aliases": x.aliases = v.strings ?? []
                case "equipmentNames":
                    x.equipmentNames = v.strings ?? []
                    let all = try context.fetch(FetchDescriptor<GymEquipment>())
                    x.equipment = x.equipmentNames.compactMap { n in all.first { Self.key($0.name) == Self.key(n) } }
                case "measurement": if let s = v.string, GymCore.Measurement(rawValue: s) != nil { x.measurementRaw = s }
                case "weightMode": x.weightModeRaw = v.string.flatMap { WeightMode(rawValue: $0)?.rawValue }
                case "sideMode": x.sideModeRaw = v.string.flatMap { SideMode(rawValue: $0)?.rawValue }
                case "primaryMuscles": x.primaryMuscles = (v.strings ?? []).filter { Muscle(rawValue: $0) != nil }
                case "secondaryMuscles": x.secondaryMuscles = (v.strings ?? []).filter { Muscle(rawValue: $0) != nil }
                case "tertiaryMuscles": x.tertiaryMuscles = (v.strings ?? []).filter { Muscle(rawValue: $0) != nil }
                case "preference": x.preferenceRaw = v.string.flatMap { ExercisePreference(rawValue: $0)?.rawValue }
                case "defaultRestS": x.defaultRestS = v.int
                case "precautions": x.precautions = v.string
                case "notes": x.notes = v.string
                case "link": x.link = v.string
                case "symbol": x.symbol = v.string
                default: break
                }
            }
        } else {
            var q = try uid.flatMap { u in try context.fetch(FetchDescriptor<GymEquipment>(predicate: #Predicate { $0.uid == u })).first }
            if q == nil {
                guard change.op == .insert, let name = fields["name"]?.string else { return .skipped }
                let n = GymEquipment(name: name, kind: fields["kind"]?.string ?? EquipmentKind.accessory.rawValue, availableKg: [], perSide: false)
                if let uid { n.uid = uid }
                context.insert(n)
                n.gym = try context.fetch(FetchDescriptor<Gym>()).first
                q = n
            }
            let x = q!
            for (k, v) in fields {
                switch k {
                case "name": if let s = v.string, !s.isEmpty { x.name = s }
                case "kind": if let s = v.string, EquipmentKind(rawValue: s) != nil { x.kind = s }
                case "availableKg":
                    if case .array(let a) = v { x.availableKg = a.compactMap(\.double).sorted() }
                case "perSide": if let b = v.bool { x.perSide = b }
                case "notes": x.notes = v.string
                default: break
                }
            }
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
