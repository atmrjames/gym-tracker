#if canImport(SwiftData)
import Foundation
import SwiftData
import GymCore

/// Loads and reads the store through GymCore's value types, so the rules stay in tested, platform-free code.
/// Every write is an upsert keyed by stable IDs: running an import twice changes nothing the second time.
/// Use it on the actor that owns the context: the main context on the main actor, or inside a ModelActor.
public struct GymStore {
    public let context: ModelContext
    /// A ModelContext doesn't keep its container alive; holding it here stops the store crashing
    /// when the caller only keeps the GymStore (e.g. `let (_, store) = ...`).
    private let container: ModelContainer

    public init(_ context: ModelContext) {
        self.context = context
        self.container = context.container
    }

    public struct LoadResult: Equatable, Sendable {
        public var workoutsAdded = 0
        public var workoutsUpdated = 0
        public var setsAdded = 0
        public var setsUpdated = 0
        public var setsUnchanged = 0

        public static func + (a: LoadResult, b: LoadResult) -> LoadResult {
            LoadResult(workoutsAdded: a.workoutsAdded + b.workoutsAdded, workoutsUpdated: a.workoutsUpdated + b.workoutsUpdated,
                       setsAdded: a.setsAdded + b.setsAdded, setsUpdated: a.setsUpdated + b.setsUpdated,
                       setsUnchanged: a.setsUnchanged + b.setsUnchanged)
        }
    }

    // MARK: Gym

    /// The one gym with its real equipment (spec round 2). Existing equipment is left as the user edited it.
    @discardableResult
    public func seedGym(name: String = "My gym") throws -> Gym {
        let gym = try context.fetch(FetchDescriptor<Gym>()).first ?? { let g = Gym(name: name); context.insert(g); return g }()
        let have = Set((gym.equipment ?? []).map(\.name))
        for e in Equipment.gym where !have.contains(e.name) {
            let item = GymEquipment(name: e.name, kind: e.kind.rawValue, availableKg: e.availableKg, perSide: e.perSide)
            item.gym = gym
            context.insert(item)
        }
        try context.save()
        return gym
    }

    // MARK: Library

    /// Upserts every exercise by name (or alias), keeping user-only fields the library doesn't carry.
    public func upsert(library: ExerciseLibrary) throws {
        try seedGym()   // so exercises can link to the gym's equipment
        let existing = try context.fetch(FetchDescriptor<Exercise>())
        var equipment: [String: GymEquipment] = [:]
        for item in try context.fetch(FetchDescriptor<GymEquipment>()) { equipment[Self.key(item.name)] = item }
        var byKey: [String: Exercise] = [:]
        for e in existing { for n in [e.name] + e.aliases { byKey[Self.key(n)] = byKey[Self.key(n)] ?? e } }
        for ref in library.exercises {
            let model = ([ref.name] + ref.aliases).lazy.compactMap { byKey[Self.key($0)] }.first ?? {
                let m = Exercise(name: ref.name); context.insert(m); return m
            }()
            // Other stored exercises now named as this one's aliases were merged into it: move their history over.
            for n in ref.aliases {
                if let other = byKey[Self.key(n)], other !== model {
                    for use in other.uses ?? [] { use.exercise = model }
                    for k in byKey.keys where byKey[k] === other { byKey[k] = model }
                    context.delete(other)
                }
            }
            model.name = ref.name
            model.aliases = ref.aliases
            model.equipmentNames = ref.equipmentNames
            model.equipment = ref.equipmentNames.compactMap { equipment[Self.key($0)] }
            model.measurementRaw = ref.measurement.rawValue
            model.weightModeRaw = ref.weightMode?.rawValue
            model.sideModeRaw = ref.sideMode?.rawValue
            model.needsConfirmation = ref.needsConfirmation
            model.primaryMuscles = ref.primaryMuscles.map(\.rawValue)
            model.secondaryMuscles = ref.secondaryMuscles.map(\.rawValue)
            model.tertiaryMuscles = ref.tertiaryMuscles.map(\.rawValue)
            model.preferenceRaw = ref.preference?.rawValue
            model.defaultRestS = ref.defaultRestS
            model.precautions = ref.precautions
            model.notes = ref.notes
            model.link = ref.link
            for n in [ref.name] + ref.aliases { byKey[Self.key(n)] = model }
        }
        try context.save()
    }

    public func library() throws -> ExerciseLibrary {
        ExerciseLibrary(try context.fetch(FetchDescriptor<Exercise>(sortBy: [SortDescriptor(\.name)])).map { m in
            var r = ExerciseRef(name: m.name, aliases: m.aliases,
                                equipment: m.equipmentNames.compactMap(Equipment.named).first { !$0.availableKg.isEmpty },
                                measurement: GymCore.Measurement(rawValue: m.measurementRaw) ?? .repsWeight,
                                weightMode: m.weightModeRaw.flatMap(WeightMode.init), needsConfirmation: m.needsConfirmation)
            r.equipmentNames = m.equipmentNames
            r.sideMode = m.sideModeRaw.flatMap(SideMode.init)
            r.primaryMuscles = m.primaryMuscles.compactMap(Muscle.init(rawValue:))
            r.secondaryMuscles = m.secondaryMuscles.compactMap(Muscle.init(rawValue:))
            r.tertiaryMuscles = m.tertiaryMuscles.compactMap(Muscle.init(rawValue:))
            r.preference = m.preferenceRaw.flatMap(ExercisePreference.init)
            r.defaultRestS = m.defaultRestS
            r.precautions = m.precautions
            r.notes = m.notes
            r.link = m.link
            return r
        })
    }

    // MARK: Workouts

    /// Upserts workouts by uid and sets by uid. Sets the record doesn't mention are left alone (never deleted here).
    @discardableResult
    public func upsert(_ records: [WorkoutRecord], progress: ((Double) -> Void)? = nil) throws -> LoadResult {
        var result = LoadResult()
        var workouts: [UUID: Workout] = [:]
        var sets: [UUID: WorkoutSet] = [:]
        // A plan or one workout looks up just its own rows: loading every set ever logged to save a plan held up
        // the main thread (0.6 s on a Mac with 840 workouts). An import matches against everything.
        let setIDs = records.count <= 5 ? records.flatMap { $0.allSets.map(\.id) } : []
        if !setIDs.isEmpty, setIDs.count <= 500 {
            let ids = records.map(\.id)
            for w in try context.fetch(FetchDescriptor<Workout>(predicate: #Predicate { ids.contains($0.uid) })) { workouts[w.uid] = w }
            for s in try context.fetch(FetchDescriptor<WorkoutSet>(predicate: #Predicate { setIDs.contains($0.uid) })) { sets[s.uid] = s }
        } else {
            for w in try context.fetch(FetchDescriptor<Workout>()) { workouts[w.uid] = w }
            for s in try context.fetch(FetchDescriptor<WorkoutSet>()) { sets[s.uid] = s }
        }
        var exercises: [String: Exercise] = [:]
        for e in try context.fetch(FetchDescriptor<Exercise>()) { for n in [e.name] + e.aliases { exercises[Self.key(n)] = exercises[Self.key(n)] ?? e } }

        for (index, record) in records.enumerated() {
            if index > 0 && index % 50 == 0 {
                try context.save()
                progress?(Double(index) / Double(records.count))
            }
            let workout: Workout
            if let w = workouts[record.id] { workout = w; result.workoutsUpdated += 1 } else {
                workout = Workout(uid: record.id, name: record.name)
                context.insert(workout)
                workouts[record.id] = workout
                result.workoutsAdded += 1
            }
            workout.name = record.name
            workout.planID = record.planID
            workout.statusRaw = record.status.rawValue
            workout.sourceRaw = record.source.rawValue
            workout.plannedFor = record.plannedFor
            workout.startedAt = record.startedAt
            workout.estimatedMinutes = record.estimatedMinutes
            workout.legacyDate = record.legacyDate
            // Extras only a backup carries: filled in, never cleared (a FitBod re-import mustn't wipe notes).
            if let v = record.endedAt { workout.endedAt = v }
            if let v = record.sessionRPE { workout.sessionRPE = v }
            if let v = record.notes { workout.notes = v }
            if let v = record.healthKitWorkoutID { workout.healthKitWorkoutID = v }
            if let v = record.temperatureC { workout.temperatureC = v }
            if let v = record.humidity { workout.humidity = v }
            if let v = record.weatherCondition { workout.weatherCondition = v }
            if let v = record.weatherSymbol { workout.weatherSymbol = v }

            let blocks = workout.orderedBlocks
            for (bi, b) in record.blocks.enumerated() {
                let block = blocks.first { $0.order == bi } ?? {
                    let nb = WorkoutBlock(order: bi); context.insert(nb); nb.workout = workout; return nb
                }()
                block.kindRaw = b.kind.rawValue
                block.rounds = b.rounds
                block.linkedToOrder = b.linkedTo
                let entries = block.orderedExercises
                for (ei, e) in b.exercises.enumerated() {
                    let we = entries.first { $0.order == ei } ?? {
                        let n = WorkoutExercise(order: ei, exerciseName: e.exercise); context.insert(n); n.block = block; return n
                    }()
                    we.exerciseName = e.exercise
                    we.exercise = exercises[Self.key(e.exercise)]
                    we.weightModeRaw = e.weightMode?.rawValue
                    we.sideModeRaw = e.sideMode?.rawValue
                    we.cue = e.cue
                    we.progression = e.progression
                    we.sideRestS = e.sideRestS
                    if let v = e.effortRPE { we.effortRPE = v }
                    if let v = e.effortRPERight { we.effortRPERight = v; we.logsEachSide = true }
                    if !e.feedbackTags.isEmpty { we.feedbackTags = e.feedbackTags }
                    if let v = e.notes { we.notes = v }
                    for (si, s) in e.sets.enumerated() {
                        if let existing = sets[s.id] {
                            if Self.apply(s, order: si, to: existing) { result.setsUpdated += 1 } else { result.setsUnchanged += 1 }
                            if existing.workoutExercise !== we { existing.workoutExercise = we }
                        } else {
                            let n = WorkoutSet(uid: s.id, order: si)
                            context.insert(n)
                            _ = Self.apply(s, order: si, to: n)
                            n.workoutExercise = we
                            sets[s.id] = n
                            result.setsAdded += 1
                        }
                    }
                }
            }
        }
        try context.save()
        progress?(1)
        return result
    }

    /// Restores a backup: library first (so workouts link to it), then workouts. Adds what's missing and updates
    /// what changed, matched by ID; nothing already here is deleted.
    @discardableResult
    public func restore(_ backup: Backup, progress: ((Double) -> Void)? = nil) throws -> LoadResult {
        try upsert(library: ExerciseLibrary(backup.library))
        return try upsert(backup.workouts, progress: progress)
    }

    /// FitBod history into the store: library seeded from it first (existing entries keep their edits), then workouts.
    @discardableResult
    public func importFitBod(_ rows: [FitBodRow], progress: ((Double) -> Void)? = nil) throws -> LoadResult {
        var library = try library()
        for e in ExerciseLibrary.seed(fromFitBod: rows).exercises where library.match(e.name) == nil { library.add(e) }
        try upsert(library: library)
        return try upsert(WorkoutRecord.fromFitBod(rows, library: library), progress: progress)
    }

    public enum StoreError: Error, Equatable, LocalizedError {
        case planAlreadyStarted(String)
        public var errorDescription: String? {
            switch self {
            case .planAlreadyStarted(let name): "\(name) has already been started, so it can't be replaced."
            }
        }
    }

    public func workout(uid: UUID) throws -> Workout? {
        var d = FetchDescriptor<Workout>(predicate: #Predicate { $0.uid == uid })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }

    /// Saves a plan. Re-importing the same PlanID replaces the unstarted plan (rows removed from the CSV go too);
    /// a plan already started or done is never replaced.
    public func savePlan(_ record: WorkoutRecord) throws {
        if let existing = try workout(uid: record.id) {
            guard existing.statusRaw == WorkoutStatus.planned.rawValue else { throw StoreError.planAlreadyStarted(existing.name) }
            context.delete(existing)
            try context.save()
        }
        try upsert([record])
    }

    /// Adds a plan's blocks after a workout's own: a workout started with no plan, or one that needs more. Sets
    /// get fresh IDs, so the same plan saved on its own (or pasted twice) is never disturbed.
    public func append(_ plan: WorkoutRecord, to workout: Workout) throws {
        var exercises: [String: Exercise] = [:]
        for e in try context.fetch(FetchDescriptor<Exercise>()) { for n in [e.name] + e.aliases { exercises[Self.key(n)] = exercises[Self.key(n)] ?? e } }
        let first = (workout.orderedBlocks.map(\.order).max() ?? -1) + 1
        if workout.orderedBlocks.isEmpty || workout.planID == nil {
            workout.planID = workout.planID ?? plan.planID
            if workout.name == "Workout" || workout.name.isEmpty { workout.name = plan.name }
        }
        if workout.estimatedMinutes == nil { workout.estimatedMinutes = plan.estimatedMinutes }
        for (bi, b) in plan.blocks.enumerated() {
            let block = WorkoutBlock(order: first + bi)
            context.insert(block)
            block.workout = workout
            block.kindRaw = b.kind.rawValue
            block.rounds = b.rounds
            block.linkedToOrder = b.linkedTo.map { $0 + first }
            for (ei, e) in b.exercises.enumerated() {
                let we = WorkoutExercise(order: ei, exerciseName: e.exercise)
                context.insert(we)
                we.block = block
                we.exercise = exercises[Self.key(e.exercise)]
                we.weightModeRaw = e.weightMode?.rawValue ?? we.exercise?.weightModeRaw
                we.sideModeRaw = e.sideMode?.rawValue ?? we.exercise?.sideModeRaw
                we.cue = e.cue
                we.progression = e.progression
                we.sideRestS = e.sideRestS
                for (si, var s) in e.sets.enumerated() {
                    s.id = UUID()
                    let n = WorkoutSet(uid: s.id, order: si)
                    context.insert(n)
                    _ = Self.apply(s, order: si, to: n)
                    n.workoutExercise = we
                }
            }
        }
        try context.save()
    }

    /// Workouts back as records, oldest first, for exports and the legacy WorkoutExport.csv.
    public func records(source: WorkoutSource? = nil) throws -> [WorkoutRecord] {
        try context.fetch(FetchDescriptor<Workout>())
            .filter { source == nil || $0.sourceRaw == source!.rawValue }
            .sorted { ($0.startedAt ?? .distantFuture, $0.legacyDate ?? "") < ($1.startedAt ?? .distantFuture, $1.legacyDate ?? "") }
            .map(Self.record)
    }

    /// Finished workouts started since a date, for the recovery map (a week's worth, not all 840).
    public func completedRecords(since date: Date) throws -> [WorkoutRecord] {
        let done = WorkoutStatus.completed.rawValue
        let recent = #Predicate<Workout> { $0.statusRaw == done && $0.startedAt != nil && $0.startedAt! >= date }
        return try context.fetch(FetchDescriptor(predicate: recent, sortBy: [SortDescriptor(\.startedAt)])).map(Self.record)
    }

    public static func record(_ w: Workout) -> WorkoutRecord {
        var r = WorkoutRecord(id: w.uid, planID: w.planID, name: w.name, status: WorkoutStatus(rawValue: w.statusRaw) ?? .completed,
                              source: WorkoutSource(rawValue: w.sourceRaw) ?? .app, plannedFor: w.plannedFor, startedAt: w.startedAt,
                              estimatedMinutes: w.estimatedMinutes, legacyDate: w.legacyDate,
                              blocks: w.orderedBlocks.map { b in
            BlockRecord(kind: BlockType(rawValue: b.kindRaw) ?? .single, rounds: b.rounds, linkedTo: b.linkedToOrder,
                        exercises: b.orderedExercises.map { e in
                var entry = ExerciseEntry(exercise: e.exerciseName, weightMode: e.weightModeRaw.flatMap(WeightMode.init),
                                          sideMode: e.sideModeRaw.flatMap(SideMode.init), cue: e.cue, progression: e.progression,
                                          sets: e.orderedSets.map(\.record))
                entry.exerciseID = e.exercise?.uid
                entry.sideRestS = e.sideRestS
                entry.effortRPE = e.effortRPE
                entry.effortRPERight = e.effortRPERight
                entry.feedbackTags = e.feedbackTags
                entry.notes = e.notes
                return entry
            })
        })
        r.endedAt = w.endedAt
        r.sessionRPE = w.sessionRPE
        r.notes = w.notes
        r.healthKitWorkoutID = w.healthKitWorkoutID
        r.temperatureC = w.temperatureC
        r.humidity = w.humidity
        r.weatherCondition = w.weatherCondition
        r.weatherSymbol = w.weatherSymbol
        return r
    }

    /// Deletes a workout with its blocks and sets (exercises and their other history stay).
    public func delete(_ workout: Workout) throws {
        context.delete(workout)
        try context.save()
    }

    /// Copies a record's values onto a stored set; true if anything changed.
    static func apply(_ s: SetRecord, order: Int, to m: WorkoutSet) -> Bool {
        var changed = false
        func update<T: Equatable>(_ path: ReferenceWritableKeyPath<WorkoutSet, T>, _ value: T) {
            if m[keyPath: path] != value { m[keyPath: path] = value; changed = true }
        }
        update(\.order, order)
        update(\.roundNo, s.roundNo)
        update(\.kindRaw, s.kind.rawValue)
        update(\.statusRaw, s.status.rawValue)
        update(\.targetRepsMin, s.targetReps?.min)
        update(\.targetRepsMax, s.targetReps?.max)
        update(\.targetWeightKg, s.targetWeightKg)
        update(\.targetDurationS, s.targetDurationS)
        update(\.targetRIR, s.targetRIR)
        update(\.restS, s.restS)
        update(\.reps, s.reps)
        update(\.weightKg, s.weightKg)
        update(\.durationS, s.durationS)
        update(\.distanceM, s.distanceM)
        update(\.note, s.note)
        update(\.legacyMultiplier, s.legacyMultiplier)
        update(\.legacyIncline, s.legacyIncline)
        update(\.legacyResistance, s.legacyResistance)
        if let v = s.loggedAt { update(\.loggedAt, v) }
        if let v = s.avgHR { update(\.avgHR, v) }
        if let v = s.maxHR { update(\.maxHR, v) }
        if let v = s.repsRight { update(\.repsRight, v) }
        if let v = s.weightKgRight { update(\.weightKgRight, v) }
        return changed
    }

    static func key(_ name: String) -> String {
        name.lowercased().split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
}
#endif
