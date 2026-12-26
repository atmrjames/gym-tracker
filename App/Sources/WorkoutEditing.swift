import SwiftUI
import SwiftData
import GymCore
import GymStore

/// Changes to a finished (or hand-added) workout. Each one saves at once and refreshes the exports.
@MainActor
enum WorkoutEdit {
    static func newWorkout(_ context: ModelContext) -> Workout {
        let w = Workout(uid: UUID(), name: "Workout")
        w.sourceRaw = WorkoutSource.manual.rawValue
        w.statusRaw = WorkoutStatus.completed.rawValue
        w.endedAt = .now
        w.startedAt = Date.now.addingTimeInterval(-3600)
        context.insert(w)
        save(context)
        return w
    }

    /// A copy of the exercise's last set. In a finished workout it's already done; in a planned or active one
    /// it's a planned set with the same targets.
    static func addSet(to entry: WorkoutExercise, kind: SetType? = nil, _ context: ModelContext) {
        let finished = entry.block?.workout?.status == .completed
        let sets = entry.orderedSets
        let last = kind.flatMap { k in sets.last { $0.kind == k } } ?? sets.last
        let s = WorkoutSet(uid: UUID(), order: (sets.map(\.order).max() ?? -1) + 1)
        context.insert(s)
        s.workoutExercise = entry
        s.kindRaw = (kind ?? last?.kind ?? .working).rawValue
        s.roundNo = entry.block?.kindRaw == BlockType.single.rawValue || entry.block == nil
            ? 1 : (sets.filter { $0.kindRaw == s.kindRaw }.map(\.roundNo).max() ?? 0) + 1
        s.targetRepsMin = last?.targetRepsMin
        s.targetRepsMax = last?.targetRepsMax
        s.targetWeightKg = last?.targetWeightKg
        s.targetDurationS = last?.targetDurationS
        s.targetRIR = last?.targetRIR
        s.targetLevel = last?.nowLevel
        s.targetCadenceRpm = last?.targetCadenceRpm
        s.targetCadenceMaxRpm = last?.targetCadenceMaxRpm
        // A ride's first section: 5 min at last time's level.
        if last == nil, entry.isRide {
            s.targetDurationS = 300
            s.targetLevel = entry.lastTime(excluding: entry.block?.workout).sets.first?.resistanceLevel?.rounded()
        }
        s.restS = last?.restS
        // After the last set of its kind; a first ramp or warm-up goes before everything else.
        let k = s.kindRaw
        let at = sets.lastIndex { $0.kindRaw == k }.map { $0 + 1 }
            ?? (k == SetType.ramp.rawValue || k == SetType.warmup.rawValue ? 0 : sets.count)
        var all = sets
        all.insert(s, at: at)
        renumber(all) { $0.order = $1 }
        if finished {
            s.statusRaw = SetStatus.completed.rawValue
            s.reps = last?.reps ?? last?.targetRepsMin
            s.weightKg = last?.weightKg ?? last?.targetWeightKg
            s.durationS = last?.durationS ?? last?.targetDurationS
            s.distanceM = last?.distanceM
            s.loggedAt = .now
        } else {
            s.statusRaw = SetStatus.planned.rawValue
        }
        if let b = entry.block, b.kindRaw != BlockType.single.rawValue { b.rounds = max(b.rounds, s.roundNo) }
        save(context, entry.block?.workout)
    }

    static func delete(_ set: WorkoutSet, _ context: ModelContext) {
        let workout = set.workoutExercise?.block?.workout
        Background.delete {
            context.delete(set)
            save(context, workout)
        }
    }

    /// A new single block at the end with one set to fill in.
    /// A stretch: one timed mobility set, in the warm-up at the top (James, 15 Dec), or at the end like any other
    /// exercise once the workout's real sets are under way.
    static func addStretch(_ stretch: Stretch, to workout: Workout, _ context: ModelContext) {
        let blocks = workout.orderedBlocks
        // After the warm-up blocks already there, before the first real exercise.
        let working = blocks.flatMap(\.orderedExercises).flatMap(\.orderedSets).contains { $0.kind == .working && $0.status != .planned }
        let at = working ? blocks.count : blocks.firstIndex { b in
            !b.orderedExercises.flatMap(\.orderedSets).allSatisfy { $0.kind == .warmup || $0.kind == .mobility }
        } ?? blocks.count
        let block = WorkoutBlock(order: 0)
        context.insert(block)
        block.workout = workout
        var all = blocks
        all.insert(block, at: at)
        // Ramp-only blocks point at their superset by order: keep those links as the orders move.
        let moved = Dictionary(blocks.map { ($0.order, all.firstIndex(of: $0)!) }, uniquingKeysWith: { a, _ in a })
        for b in blocks { b.linkedToOrder = b.linkedToOrder.flatMap { moved[$0] } }
        for (i, b) in all.enumerated() where b.order != i { b.order = i }
        let entry = WorkoutExercise(order: 0, exerciseName: stretch.name)
        context.insert(entry)
        entry.block = block
        entry.cue = stretch.cue + (stretch.eachSide ? " Each side." : "")
        // Linked to the library, so it has its icon and history.
        let name = stretch.name
        var d = FetchDescriptor<Exercise>(predicate: #Predicate { $0.name == name })
        d.fetchLimit = 1
        entry.exercise = try? context.fetch(d).first
        let s = WorkoutSet(uid: UUID(), order: 0)
        context.insert(s)
        s.workoutExercise = entry
        s.kindRaw = SetType.mobility.rawValue
        s.targetDurationS = Double(stretch.eachSide ? stretch.seconds * 2 : stretch.seconds)
        s.restS = 0
        try? context.save()
    }

    /// The blocks a list shows: ramp-only ones drawn inside the superset after them aren't listed.
    static func visibleBlocks(_ workout: Workout) -> [WorkoutBlock] {
        let hidden = workout.carriedRamps.hidden
        return workout.orderedBlocks.filter { !hidden.contains($0.persistentModelID) }
    }

    /// Puts a dragged exercise (or, with `whole`, its superset) where it was let go: on its own between blocks, or
    /// into a superset (James, 14 and 17 Dec). Slots count the visible blocks.
    static func place(_ entry: WorkoutExercise, whole: Bool, at slot: ReorderLayout.Slot, in workout: Workout, _ context: ModelContext) {
        guard let source = entry.block else { return }
        let visible = visibleBlocks(workout)
        let single = source.orderedExercises.count == 1
        Background.delete {
            // An exercise leaving a superset takes its ramps along, as sets of its own.
            if !whole, !single { absorbRamps(of: entry, in: workout, context) }
            var blocks = workout.orderedBlocks
            switch slot {
            case .into(let b, let index):
                guard visible.indices.contains(b) else { return }
                let target = visible[b]
                var entries = target.orderedExercises
                let at = min(index, entries.count) - (entries.prefix(index).contains { $0 === entry } ? 1 : 0)
                entries.removeAll { $0 === entry }
                entries.insert(entry, at: max(0, min(at, entries.count)))
                if source !== target {
                    entry.block = target
                    if single {
                        blocks.removeAll { $0 === source }
                        context.delete(source)
                    }
                }
                renumber(entries) { $0.order = $1 }
                if target.kindRaw == BlockType.single.rawValue { target.kindRaw = BlockType.superset.rawValue }
                tidy(target)
                if source !== target, !single { settle(source, in: workout, context); blocks = workout.orderedBlocks }
            case .before(let b):
                // Ahead of the ramps that belong to the block it goes before.
                let hidden = workout.carriedRamps.hidden
                func start(_ block: WorkoutBlock, _ all: [WorkoutBlock]) -> Int {
                    var i = all.firstIndex { $0 === block } ?? all.count
                    while i > 0, hidden.contains(all[i - 1].persistentModelID) { i -= 1 }
                    return i
                }
                var group: [WorkoutBlock]
                if whole || single {
                    let end = blocks.firstIndex { $0 === source } ?? 0
                    group = Array(blocks[start(source, blocks)...end])
                    // Before itself: the same as before whatever follows it.
                    if visible.indices.contains(b), visible[b] === source { return }
                } else {
                    let block = WorkoutBlock(order: 0)
                    context.insert(block)
                    block.workout = workout
                    entry.block = block
                    entry.order = 0
                    tidy(block)
                    group = [block]
                }
                blocks.removeAll { x in group.contains { $0 === x } }
                let at = visible.indices.contains(b) ? start(visible[b], blocks) : blocks.count
                blocks.insert(contentsOf: group, at: at)
                arrange(blocks, workout)
                if !whole, !single { settle(source, in: workout, context); blocks = workout.orderedBlocks }
            }
            arrange(blocks, workout)
            save(context, workout)
        }
    }

    /// New block orders, with ramp blocks' links to their superset (kept by order) following.
    private static func arrange(_ blocks: [WorkoutBlock], _ workout: Workout) {
        let moved = Dictionary(blocks.enumerated().map { ($1.order, $0) }, uniquingKeysWith: { a, _ in a })
        for b in blocks { b.linkedToOrder = b.linkedToOrder.flatMap { moved[$0] } }
        for (i, b) in blocks.enumerated() where b.order != i { b.order = i }
    }

    /// A superset an exercise has left; down to one exercise, that takes its own ramps back too.
    private static func settle(_ block: WorkoutBlock, in workout: Workout, _ context: ModelContext) {
        if block.orderedExercises.count == 1, let last = block.orderedExercises.first { absorbRamps(of: last, in: workout, context) }
        tidy(block)
    }

    /// A superset exercise's ramps kept in a block of their own before it become its first sets.
    private static func absorbRamps(of entry: WorkoutExercise, in workout: Workout, _ context: ModelContext) {
        let ramps = workout.carriedRamps.extra[entry.persistentModelID] ?? []
        guard !ramps.isEmpty else { return }
        let sources = Set(ramps.compactMap { $0.workoutExercise?.block })
        let sets = ramps + entry.orderedSets
        for s in ramps { s.workoutExercise = entry }
        renumber(sets) { $0.order = $1 }
        for b in sources where b !== entry.block { context.delete(b) }
    }

    /// The stretches as exercises in the library, so they're found under Add exercise (James, 17 Dec).
    static func seedStretches(_ context: ModelContext) {
        // By name or other name, letters only, so a stretch merged into the library's own entry ("Cat Cow",
        // once "Cat-cow") isn't added again.
        func key(_ s: String) -> String { s.lowercased().filter(\.isLetter) }
        let have = Set(((try? context.fetch(FetchDescriptor<Exercise>())) ?? []).flatMap { [$0.name] + $0.aliases }.map(key))
        var added = false
        for s in Stretches.all where !have.contains(key(s.name)) {
            let e = Exercise(name: s.name)
            e.measurementRaw = GymCore.Measurement.duration.rawValue
            e.weightModeRaw = WeightMode.bodyweight.rawValue
            e.primaryMuscles = s.muscles.map(\.rawValue)
            // No equipment: the category says what it is (Claude, 20 Dec: "Mobility" isn't gear).
            e.categoryRaw = (s.strength ? ExerciseCategory.strength : .mobility).rawValue
            e.notes = s.cue + (s.eachSide ? " Each side." : "")
            if s.eachSide { e.sideModeRaw = SideMode.eachSide.rawValue }
            e.defaultRestS = 0
            context.insert(e)
            added = true
        }
        if added { try? context.save() }
    }

    static func addExercise(_ name: String, to workout: Workout, _ context: ModelContext) {
        // A stretch is one timed set.
        if let stretch = Stretches.named(name) { addStretch(stretch, to: workout, context); return }
        let block = WorkoutBlock(order: (workout.orderedBlocks.map(\.order).max() ?? -1) + 1)
        context.insert(block)
        block.workout = workout
        let entry = WorkoutExercise(order: 0, exerciseName: name)
        context.insert(entry)
        entry.block = block
        var d = FetchDescriptor<Exercise>(predicate: #Predicate { $0.name == name })
        d.fetchLimit = 1
        entry.exercise = try? context.fetch(d).first
        entry.weightModeRaw = entry.exercise?.weightModeRaw
        entry.sideModeRaw = entry.exercise?.sideModeRaw
        addSet(to: entry, context)
    }

    /// Swaps an exercise for another (James, 12 Dec: a machine is taken, or something doesn't feel right).
    /// Nothing done yet: it's renamed in place. Some sets done: those stay logged under the old exercise and the
    /// sets still to do move to the new one, just after it (its own block for a single exercise, the same
    /// superset round otherwise). The sets keep their reps, rest and effort targets; weights come from the new
    /// exercise's last time, as the old exercise's loads don't carry over.
    static func swap(_ entry: WorkoutExercise, to name: String, _ context: ModelContext) {
        guard name != entry.exerciseName, let block = entry.block, let workout = block.workout else { return }
        let old = entry.exerciseName
        let ramps = rampBlocks(before: block, named: old)
        let target: WorkoutExercise
        if entry.orderedSets.allSatisfy({ $0.status == .planned }) {
            target = entry
        } else {
            target = WorkoutExercise(order: 0, exerciseName: name)
            context.insert(target)
            if block.kindRaw == BlockType.single.rawValue {
                for b in workout.orderedBlocks where b.order > block.order { b.order += 1 }
                let single = WorkoutBlock(order: block.order + 1)
                context.insert(single)
                single.workout = workout
                target.block = single
            } else {
                for e in block.orderedExercises where e.order > entry.order { e.order += 1 }
                target.order = entry.order + 1
                target.block = block
            }
            for s in entry.orderedSets where s.status == .planned { s.workoutExercise = target }
            target.notes = entry.notes
        }
        var d = FetchDescriptor<Exercise>(predicate: #Predicate { $0.name == name })
        d.fetchLimit = 1
        let exercise = try? context.fetch(d).first
        target.exerciseName = name
        target.exercise = exercise
        target.weightModeRaw = exercise?.weightModeRaw
        target.sideModeRaw = exercise?.sideModeRaw
        // Its equipment as last done, and the weight mode that goes with it (James, 19 Dec).
        target.equipment = nil
        if let label = GymStore.pickEquipment(for: target), let o = exercise?.options.first(where: { $0.label == label }) {
            target.equipment = label
            if let m = o.weightMode { target.weightModeRaw = m.rawValue }
        }
        // Ramps planned as their own block just before (they're done with the superset, matched by name): not
        // started yet, they become the new exercise's warm-ups; part done, the rest are skipped, as they were
        // building up to the old exercise.
        for r in ramps {
            let sets = r.orderedSets
            if sets.allSatisfy({ $0.status == .planned }) {
                r.exerciseName = name
                r.exercise = exercise
                r.weightModeRaw = exercise?.weightModeRaw
                r.sideModeRaw = exercise?.sideModeRaw
                r.cue = nil
                for s in sets { s.targetWeightKg = nil }
            } else {
                for s in sets where s.status == .planned { s.statusRaw = SetStatus.skipped.rawValue }
            }
        }
        target.logsEachSide = false
        target.cue = nil
        target.progression = nil
        target.notes = [target.notes, "Swapped from \(old)."].compactMap { $0 }.joined(separator: " ")
        let last = target.lastTime(excluding: workout).sets
        for (i, s) in target.orderedSets.filter({ $0.status == .planned }).enumerated() {
            s.targetWeightKg = s.kind == .working ? (last.indices.contains(i) ? last[i] : last.last)?.weightKg : nil
        }
        save(context, workout)
    }

    /// The ramp-only single blocks straight before a block whose exercise has this name.
    private static func rampBlocks(before block: WorkoutBlock, named name: String) -> [WorkoutExercise] {
        guard let blocks = block.workout?.orderedBlocks, let i = blocks.firstIndex(where: { $0 === block }) else { return [] }
        var out: [WorkoutExercise] = []
        for b in blocks[..<i].reversed() {
            let entries = b.orderedExercises
            guard b.kindRaw == BlockType.single.rawValue, entries.count == 1, !entries[0].orderedSets.isEmpty,
                  entries[0].orderedSets.allSatisfy({ $0.kind == .ramp || $0.kind == .warmup }) else { break }
            if entries[0].exerciseName.lowercased() == name.lowercased() { out.append(entries[0]) }
        }
        return out
    }

    static func delete(_ entry: WorkoutExercise, _ context: ModelContext) {
        let block = entry.block
        let workout = block?.workout
        Background.delete {
            context.delete(entry)
            if let block, (block.exercises ?? []).allSatisfy({ $0 === entry }) { context.delete(block) }
            else if let block { tidy(block) }
            save(context, workout)
        }
    }

    // MARK: Routine changes (planned or active workouts)

    /// Up or down one place: within a superset among its exercises, else the whole block among the blocks.
    static func move(_ entry: WorkoutExercise, by step: Int, _ context: ModelContext) {
        guard let block = entry.block, let workout = block.workout else { return }
        let entries = block.orderedExercises
        if entries.count > 1, let i = entries.firstIndex(where: { $0 === entry }), entries.indices.contains(i + step) {
            renumber(entries.swappedAt(i, i + step)) { $0.order = $1 }
        } else {
            let blocks = workout.orderedBlocks
            guard let i = blocks.firstIndex(where: { $0 === block }), blocks.indices.contains(i + step) else { return }
            renumber(blocks.swappedAt(i, i + step)) { $0.order = $1 }
        }
        save(context, workout)
    }

    static func canMove(_ entry: WorkoutExercise, by step: Int) -> Bool {
        guard let block = entry.block else { return false }
        let entries = block.orderedExercises
        if entries.count > 1, let i = entries.firstIndex(where: { $0 === entry }), entries.indices.contains(i + step) { return true }
        let blocks = block.workout?.orderedBlocks ?? []
        return blocks.firstIndex(where: { $0 === block }).map { blocks.indices.contains($0 + step) } ?? false
    }

    /// The next block's exercises join this one as a superset.
    static func supersetWithNext(_ entry: WorkoutExercise, _ context: ModelContext) {
        guard let block = entry.block, let workout = block.workout else { return }
        let blocks = workout.orderedBlocks
        guard let i = blocks.firstIndex(where: { $0 === block }), blocks.indices.contains(i + 1) else { return }
        let next = blocks[i + 1]
        var order = block.orderedExercises.count
        Background.delete {
            for e in next.orderedExercises { e.block = block; e.order = order; order += 1 }
            context.delete(next)
            block.kindRaw = BlockType.superset.rawValue
            tidy(block)
            save(context, workout)
        }
    }

    /// Takes an exercise out of its superset into its own block just after it.
    static func split(_ entry: WorkoutExercise, _ context: ModelContext) {
        guard let block = entry.block, let workout = block.workout else { return }
        for b in workout.orderedBlocks where b.order > block.order { b.order += 1 }
        let single = WorkoutBlock(order: block.order + 1)
        context.insert(single)
        single.workout = workout
        entry.block = single
        entry.order = 0
        tidy(single)
        tidy(block)
        save(context, workout)
    }

    /// The exercise just before this one's block, when this is the first in its block: "Superset with previous".
    /// Never a warm-up, either way round (James, 16 Dec).
    static func previousEntry(_ entry: WorkoutExercise) -> WorkoutExercise? {
        guard !isWarmUp(entry), let block = entry.block, entry === block.orderedExercises.first, let blocks = block.workout?.orderedBlocks,
              let i = blocks.firstIndex(where: { $0 === block }), i > 0,
              let previous = blocks[i - 1].orderedExercises.last, !isWarmUp(previous) else { return nil }
        return previous
    }

    static func canSupersetWithNext(_ entry: WorkoutExercise) -> Bool {
        guard !isWarmUp(entry), let block = entry.block, let blocks = block.workout?.orderedBlocks,
              let i = blocks.firstIndex(where: { $0 === block }) else { return false }
        return entry === block.orderedExercises.last && blocks.indices.contains(i + 1)
            && !blocks[i + 1].orderedExercises.contains(where: isWarmUp)
    }

    /// Only warm-up or mobility sets: these stay on their own and are never supersetted (James, 16 Dec).
    static func isWarmUp(_ entry: WorkoutExercise) -> Bool {
        let sets = entry.orderedSets
        return !sets.isEmpty && sets.allSatisfy { $0.kind == .warmup || $0.kind == .mobility }
    }

    /// Kind, rounds and round numbers after a change: a block of one exercise is single (round 1); in a superset
    /// each exercise's ramps and working sets are numbered 1, 2, 3 (ExecutionOrder lines them up).
    static func tidy(_ block: WorkoutBlock) {
        let entries = block.orderedExercises
        renumber(entries) { $0.order = $1 }
        if entries.count <= 1 {
            block.kindRaw = BlockType.single.rawValue
            block.rounds = 1
            for s in entries.flatMap(\.orderedSets) { s.roundNo = 1 }
            return
        }
        var rounds = 1
        for e in entries {
            for kind in Set(e.orderedSets.map(\.kindRaw)) {
                for (n, s) in e.orderedSets.filter({ $0.kindRaw == kind }).enumerated() { s.roundNo = n + 1; rounds = max(rounds, n + 1) }
            }
        }
        block.rounds = rounds
    }

    private static func renumber<T>(_ items: [T], _ set: (T, Int) -> Void) {
        for (i, item) in items.enumerated() { set(item, i) }
    }

    static func save(_ context: ModelContext, _ workout: Workout? = nil) {
        try? context.save()
        if let workout, workout.status != .completed {
            LiveWorkout.update(workout)   // also refreshes the Watch
        } else {
            Exporter.shared.schedule()
            // Tells the cycle and library to rebuild (a date or exercise may have changed).
            UserDefaults.standard.set(UserDefaults.standard.integer(forKey: "workouts.edits") + 1, forKey: "workouts.edits")
            let container = context.container
            Task { await ActivityLog.shared.refresh(container) }
        }
    }
}

extension Array {
    func swappedAt(_ i: Int, _ j: Int) -> [Element] { var a = self; a.swapAt(i, j); return a }
}

/// Edits one set: values, kind, done or skipped, note.
struct SetEditor: View {
    @Bindable var set: WorkoutSet
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    private var finished: Bool { self.set.workoutExercise?.block?.workout?.status == .completed }
    private var planned: Bool { self.set.status == .planned }
    private var eachSide: Bool { self.set.workoutExercise?.logsEachSide == true || self.set.repsRight != nil }
    private var inGroup: Bool { self.set.workoutExercise?.block.map { $0.kindRaw != BlockType.single.rawValue } ?? false }

    /// 0:00 to 5:00 in 15 s steps, plus whatever the plan already gave.
    private var restChoices: [Int] {
        let steps = Array(stride(from: 0, through: 300, by: 15))
        guard let r = set.restS, !steps.contains(r) else { return steps }
        return (steps + [r]).sorted()
    }

    private func int(_ path: ReferenceWritableKeyPath<WorkoutSet, Int?>) -> Binding<Double?> {
        Binding(get: { set[keyPath: path].map(Double.init) }, set: { set[keyPath: path] = $0.map { Int($0.rounded()) } })
    }

    var body: some View {
        NavigationStack {
            Form {
                if planned {
                    Section("Target") {
                        NumberField(label: "Reps (low)", digits: 0, value: int(\.targetRepsMin))
                        NumberField(label: "Reps (high)", digits: 0, value: int(\.targetRepsMax))
                        NumberField(label: "Weight (kg)", digits: 2, value: $set.targetWeightKg)
                        DurationField(label: "Time", value: $set.targetDurationS)
                        if set.isRide {
                            NumberField(label: "Level", digits: 1, value: $set.targetLevel)
                            NumberField(label: "RPM (low)", digits: 0, value: $set.targetCadenceRpm)
                            NumberField(label: "RPM (high)", digits: 0, value: $set.targetCadenceMaxRpm)
                        }
                        NumberField(label: "RIR", digits: 0, value: int(\.targetRIR))
                    }
                } else {
                Section {
                    NumberField(label: eachSide ? "Reps left" : "Reps", digits: 0, value: Binding(get: { set.reps.map(Double.init) }, set: { set.reps = $0.map { Int($0.rounded()) } }))
                    NumberField(label: eachSide ? "Weight left (kg)" : "Weight (kg)", digits: 2, value: $set.weightKg)
                    if eachSide {
                        NumberField(label: "Reps right", digits: 0, value: int(\.repsRight))
                        NumberField(label: "Weight right (kg)", digits: 2, value: $set.weightKgRight)
                    }
                    DurationField(label: "Time", value: $set.durationS)
                    NumberField(label: "Distance (km)", digits: 2, value: Binding(get: { set.distanceM.map { $0 / 1000 } }, set: { set.distanceM = $0.map { $0 * 1000 } }))
                }
                }
                Section {
                    // m:ss like everywhere else, not a count of seconds (James, 14 Dec).
                    Picker("Rest after", selection: $set.restS) {
                        Text("Usual").tag(Int?.none)
                        ForEach(restChoices, id: \.self) { Text(Fmt.duration(Double($0))).tag(Int?.some($0)) }
                    }
                } footer: {
                    Text(inGroup ? "Blank uses the usual rest. Mid-round in a superset, blank or 0 means straight on to the next exercise; a number gives a rest between exercises."
                                 : "Blank uses the exercise's usual rest; 0 means no rest timer.")
                }
                Section {
                    Picker("Kind", selection: $set.kindRaw) {
                        Text("Working").tag(SetType.working.rawValue)
                        Text("Ramp").tag(SetType.ramp.rawValue)
                        Text("Warm-up").tag(SetType.warmup.rawValue)
                        Text("Mobility").tag(SetType.mobility.rawValue)
                    }
                    Picker("Status", selection: $set.statusRaw) {
                        if !finished { Text("To do").tag(SetStatus.planned.rawValue) }
                        Text("Done").tag(SetStatus.completed.rawValue)
                        Text("Skipped").tag(SetStatus.skipped.rawValue)
                    }
                    TextField("Note", text: Binding(get: { set.note ?? "" }, set: { set.note = $0.isEmpty ? nil : $0 }), axis: .vertical)
                }
                Section {
                    Button("Delete set", role: .destructive) {
                        let doomed = set
                        dismiss()
                        // After the sheet has gone, so nothing on screen still reads the deleted set.
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(500))
                            WorkoutEdit.delete(doomed, context)
                        }
                    }
                }
            }
            .navigationTitle(set.workoutExercise?.exerciseName ?? "Set")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onDisappear { WorkoutEdit.save(context, set.workoutExercise?.block?.workout) }
        }
        .presentationDetents([.medium, .large])
    }

}

/// A set's time as m:ss, changed on the same wheels as in the workout, not typed seconds (James, 16 Dec). Kept as
/// the wheels turn; tap away to close.
struct DurationField: View {
    let label: String
    @Binding var value: Double?
    @State private var picking = false
    /// A time already over the limit (a long ride) still shows and keeps its length.
    @State private var most = Limits.durationS

    var body: some View {
        LabeledContent(label) {
            Button(value.map { Fmt.duration($0) } ?? "–") {
                hideKeyboard()
                most = max(Limits.durationS, Int(value ?? 0))
                picking = true
            }
            .monospacedDigit()
            .popover(isPresented: $picking) {
                DurationWheels(seconds: Binding(get: { Int(value ?? 0) }, set: { value = $0 > 0 ? Double($0) : nil }),
                               step: 1, maxSeconds: most)
                    .padding(20)
                    .frame(width: 250)
                    .presentationCompactAdaptation(.popover)
            }
        }
    }
}

/// A number typed as text and written back on every keystroke. TextField(value:format:) only writes back when
/// the field loses focus, which a decimal pad (no return key) and a dismissed sheet can skip, losing the edit.
struct NumberField: View {
    let label: String
    let digits: Int
    @Binding var value: Double?
    @State private var text = ""
    @State private var shown = ""
    @State private var before = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack {
            Text(label)
            // Fills the rest of the row, so a tap anywhere after the label brings up the keyboard. A tap starts a
            // fresh number (the old one shows faintly); leaving it empty keeps the old value.
            TextField(before.isEmpty ? "–" : before, text: $text)
                .keyboardType(digits == 0 ? .numberPad : .decimalPad)
                .multilineTextAlignment(.trailing)
                .focused($focused)
        }
        .onAppear { shown = value.map(Self.format(digits)) ?? ""; text = shown }
        .onChange(of: focused) { _, isFocused in
            if isFocused { before = text; shown = ""; text = "" }
            else if text.isEmpty { shown = before; text = before; before = "" }
            else { before = "" }
        }
        .onChange(of: text) { _, new in
            guard new != shown else { return }   // only the rounded display: leave the stored value as it is
            let cleaned = new.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)
            if let v = Double(cleaned) {
                if v > most {   // sensible ceilings (James, 16 Dec)
                    text = Self.format(digits)(most)
                    UINotificationFeedbackGenerator().notificationOccurred(.warning)
                    return
                }
                value = v
            }
        }
    }

    private var most: Double {
        let l = label.lowercased()
        if l.contains("reps") { return Double(Limits.reps) }
        if l.contains("kg") { return Limits.weightKg }
        if l == "rir" { return 10 }
        return .greatestFiniteMagnitude
    }

    static func format(_ digits: Int) -> (Double) -> String {
        { $0.formatted(.number.precision(.fractionLength(0...digits)).grouping(.never).locale(Locale(identifier: "en_AU"))) }
    }
}

/// The edit form for a whole workout: name and times, then each exercise's sets. For a planned or active
/// workout it's the routine editor: targets instead of results, and exercises can be moved and grouped.
struct WorkoutEditForm: View {
    @Bindable var workout: Workout
    @Environment(\.modelContext) private var context
    @State private var editingSet: WorkoutSet?
    @State private var addingExercise = false
    @State private var swapping: WorkoutExercise?
    @State private var library = ExerciseLibrary()

    private var finished: Bool { workout.status == .completed }

    var body: some View {
        List {
            Section("Workout") {
                TextField("Name", text: $workout.name)
                if finished {
                    DatePicker("Started", selection: Binding(get: { workout.startedAt ?? .now }, set: { workout.startedAt = $0 }))
                    DatePicker("Ended", selection: Binding(get: { workout.endedAt ?? workout.startedAt ?? .now }, set: { workout.endedAt = $0 }),
                               in: (workout.startedAt ?? .distantPast)...)
                }
            }
            // One section per block, as in the workout: a superset's exercises together, with the ramps done
            // inside it shown under their exercise rather than as blocks of their own (James, 14 Dec).
            let ramps = workout.carriedRamps
            ForEach(Array(workout.orderedBlocks.enumerated()).filter { !ramps.hidden.contains($0.element.persistentModelID) },
                    id: \.element.id) { index, block in
                Section {
                    ForEach(block.orderedExercises) { entry in
                        exerciseRows(entry, block: block, extra: ramps.extra[entry.persistentModelID] ?? [])
                    }
                } header: {
                    if block.kindRaw != BlockType.single.rawValue {
                        Text("\(block.kindRaw.capitalized) \(index + 1) · \(block.rounds) round\(block.rounds == 1 ? "" : "s")")
                    }
                }
            }
            Section {
                Button("Add exercise", systemImage: "plus.circle") { addingExercise = true }
            }
        }
        .workoutPage()
        .sheet(item: $editingSet) { SetEditor(set: $0) }
        .sheet(isPresented: $addingExercise) {
            NavigationStack {
                ExercisePicker(title: "Add exercise", library: library) { WorkoutEdit.addExercise($0, to: workout, context) }
            }
        }
        .sheet(item: $swapping) { entry in
            NavigationStack { SwapExercisePicker(entry: entry, library: library) }
        }
        .task { library = (try? GymStore(context).library()) ?? ExerciseLibrary() }
        .onDisappear { WorkoutEdit.save(context, workout) }
    }

    @ViewBuilder
    private func exerciseRows(_ entry: WorkoutExercise, block: WorkoutBlock, extra: [WorkoutSet]) -> some View {
        let grouped = block.kindRaw != BlockType.single.rawValue
            HStack {
                Label { Text(entry.exerciseName).font(.headline) } icon: { ExerciseIcon(exercise: entry.exercise, name: entry.exerciseName, size: .caption) }
                Spacer()
                menu(entry, grouped: grouped)
            }
            ForEach(extra + entry.orderedSets) { set in
                Button { editingSet = set } label: {
                    HStack {
                        Text(set.marker).font(.caption.bold()).frame(width: 16)
                        Text(line(set))
                        Spacer()
                        if set.status == .completed && !finished { Image(systemName: "checkmark").foregroundStyle(.green) }
                        Image(systemName: "pencil").foregroundStyle(.secondary)
                    }
                }
                // Ramps and warm-ups sit back here as in the workout (James, 24 Dec).
                .font(set.kind != .working ? .subheadline : .body)
                .foregroundStyle(set.kind != .working ? .secondary : .primary)
                .quietCell(set.kind != .working)
            }
            .onDelete { offsets in
                let sets = extra + entry.orderedSets
                let doomed = offsets.map { sets[$0] }
                Background.delete {
                    for s in doomed { context.delete(s) }
                    WorkoutEdit.save(context, workout)
                }
            }
            Button(entry.isRide ? "Add section" : "Add set", systemImage: "plus") { WorkoutEdit.addSet(to: entry, kind: .working, context) }
    }

    private func menu(_ entry: WorkoutExercise, grouped: Bool) -> some View {
                Menu {
                    if !finished {
                        Button("Move up", systemImage: "arrow.up") { WorkoutEdit.move(entry, by: -1, context) }
                            .disabled(!WorkoutEdit.canMove(entry, by: -1))
                        Button("Move down", systemImage: "arrow.down") { WorkoutEdit.move(entry, by: 1, context) }
                            .disabled(!WorkoutEdit.canMove(entry, by: 1))
                        if WorkoutEdit.canSupersetWithNext(entry) {
                            Button("Superset with next", systemImage: "link") { WorkoutEdit.supersetWithNext(entry, context) }
                        }
                        if grouped {
                            Button("Take out of superset", systemImage: "link.badge.minus") { WorkoutEdit.split(entry, context) }
                        }
                        Button("Add ramp set", systemImage: "stairs") { WorkoutEdit.addSet(to: entry, kind: .ramp, context) }
                        if entry.orderedSets.contains(where: { $0.status == .planned }) {
                            Button("Swap exercise", systemImage: "arrow.triangle.2.circlepath") { swapping = entry }
                        }
                    }
                    Button("Remove exercise", systemImage: "trash", role: .destructive) { WorkoutEdit.delete(entry, context) }
                } label: { Image(systemName: "ellipsis.circle").font(.title3) }
                .buttonStyle(.borderless)
    }

    private func line(_ set: WorkoutSet) -> String {
        switch set.status {
        case .skipped: "Skipped: \(SetRow.target(set))"
        case .planned: SetRow.target(set)
        case .completed: set.summary
        }
    }
}

/// Picks the exercise to swap in: ones that work the same muscles first, then everything (searchable).
struct SwapExercisePicker: View {
    let entry: WorkoutExercise
    let library: ExerciseLibrary
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    /// Times each exercise was done in the last six months: what you do often comes first (James, 14 Dec).
    @State private var done: [String: Int] = [:]

    var body: some View {
        let similar = library.alternatives(to: entry.exerciseName, limit: 12).sorted(by: often)
        let all = library.exercises.filter {
            $0.name != entry.exerciseName && $0.preference != .avoid
                && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search))
        }.sorted(by: often)
        List {
            if search.isEmpty && !similar.isEmpty {
                Section("Same muscles") { ForEach(similar, id: \.name) { row($0) } }
            }
            Section(search.isEmpty ? "All exercises" : "Results") { ForEach(all, id: \.name) { row($0) } }
        }
        .searchable(text: $search)
        .task {
            let since = Date.now.addingTimeInterval(-182 * 86400)
            let exercises = (try? context.fetch(FetchDescriptor<Exercise>())) ?? []
            var counts: [String: Int] = [:]
            for e in exercises {
                let n = (e.uses ?? []).filter { ($0.block?.workout?.startedAt ?? .distantPast) > since }.count
                if n > 0 { counts[e.name] = n }
            }
            done = counts
        }
        .navigationTitle("Swap \(entry.exerciseName)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
    }

    private func often(_ a: ExerciseRef, _ b: ExerciseRef) -> Bool {
        let x = done[a.name] ?? 0, y = done[b.name] ?? 0
        return x != y ? x > y : a.name < b.name
    }

    private func row(_ e: ExerciseRef) -> some View {
        Button {
            WorkoutEdit.swap(entry, to: e.name, context)
            dismiss()
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(e.name).foregroundStyle(.primary)
                    if !e.primaryMuscles.isEmpty {
                        Text(e.primaryMuscles.map(\.displayName).joined(separator: ", ")).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                // Times done in the last six months, in a little box on the right (James, 14 Dec).
                if let n = done[e.name] {
                    Text("\(n)").font(.caption.bold().monospacedDigit()).foregroundStyle(.secondary)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(.fill.tertiary, in: .capsule)
                        .accessibilityLabel("\(n) times in 6 months")
                }
            }
        }
    }
}
