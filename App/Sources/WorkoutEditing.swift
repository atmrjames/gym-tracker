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

    /// A copy of the exercise's last set (its kind, targets and values), already done.
    static func addSet(to entry: WorkoutExercise, _ context: ModelContext) {
        let last = entry.orderedSets.last
        let s = WorkoutSet(uid: UUID(), order: (entry.orderedSets.map(\.order).max() ?? -1) + 1)
        context.insert(s)
        s.workoutExercise = entry
        s.roundNo = last?.roundNo ?? 1
        s.kindRaw = last?.kindRaw ?? SetType.working.rawValue
        s.statusRaw = SetStatus.completed.rawValue
        s.reps = last?.reps ?? last?.targetRepsMin
        s.weightKg = last?.weightKg ?? last?.targetWeightKg
        s.durationS = last?.durationS ?? last?.targetDurationS
        s.distanceM = last?.distanceM
        s.loggedAt = .now
        save(context)
    }

    static func delete(_ set: WorkoutSet, _ context: ModelContext) {
        context.delete(set)
        save(context)
    }

    /// A new single block at the end with one set to fill in.
    static func addExercise(_ name: String, to workout: Workout, _ context: ModelContext) {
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

    static func delete(_ entry: WorkoutExercise, _ context: ModelContext) {
        let block = entry.block
        context.delete(entry)
        if let block, (block.exercises ?? []).allSatisfy({ $0 === entry }) { context.delete(block) }
        save(context)
    }

    static func save(_ context: ModelContext) {
        try? context.save()
        Exporter.shared.schedule()
    }
}

/// Edits one set: values, kind, done or skipped, note.
struct SetEditor: View {
    @Bindable var set: WorkoutSet
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NumberField(label: "Reps", digits: 0, value: Binding(get: { set.reps.map(Double.init) }, set: { set.reps = $0.map { Int($0.rounded()) } }))
                    NumberField(label: "Weight (kg)", digits: 2, value: $set.weightKg)
                    NumberField(label: "Time (seconds)", digits: 0, value: $set.durationS)
                    NumberField(label: "Distance (km)", digits: 2, value: Binding(get: { set.distanceM.map { $0 / 1000 } }, set: { set.distanceM = $0.map { $0 * 1000 } }))
                }
                Section {
                    Picker("Kind", selection: $set.kindRaw) {
                        Text("Working").tag(SetType.working.rawValue)
                        Text("Ramp").tag(SetType.ramp.rawValue)
                        Text("Warm-up").tag(SetType.warmup.rawValue)
                        Text("Mobility").tag(SetType.mobility.rawValue)
                    }
                    Picker("Status", selection: $set.statusRaw) {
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
            .onDisappear { WorkoutEdit.save(context) }
        }
        .presentationDetents([.medium, .large])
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

    var body: some View {
        HStack {
            Text(label)
            // Fills the rest of the row, so a tap anywhere after the label brings up the keyboard.
            TextField("–", text: $text)
                .keyboardType(digits == 0 ? .numberPad : .decimalPad)
                .multilineTextAlignment(.trailing)
        }
        .onAppear { shown = value.map(Self.format(digits)) ?? ""; text = shown }
        .onChange(of: text) { _, new in
            guard new != shown else { return }   // only the rounded display: leave the stored value as it is
            let cleaned = new.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)
            if cleaned.isEmpty { value = nil } else if let v = Double(cleaned) { value = v }
        }
    }

    static func format(_ digits: Int) -> (Double) -> String {
        { $0.formatted(.number.precision(.fractionLength(0...digits)).grouping(.never).locale(Locale(identifier: "en_AU"))) }
    }
}

/// The edit form for a whole workout: name and times, then each exercise's sets.
struct WorkoutEditForm: View {
    @Bindable var workout: Workout
    @Environment(\.modelContext) private var context
    @State private var editingSet: WorkoutSet?
    @State private var addingExercise = false
    @State private var library = ExerciseLibrary()

    var body: some View {
        List {
            Section("Workout") {
                TextField("Name", text: $workout.name)
                DatePicker("Started", selection: Binding(get: { workout.startedAt ?? .now }, set: { workout.startedAt = $0 }))
                DatePicker("Ended", selection: Binding(get: { workout.endedAt ?? workout.startedAt ?? .now }, set: { workout.endedAt = $0 }),
                           in: (workout.startedAt ?? .distantPast)...)
            }
            ForEach(workout.orderedBlocks.flatMap(\.orderedExercises)) { entry in
                Section {
                    ForEach(entry.orderedSets) { set in
                        Button { editingSet = set } label: {
                            HStack {
                                Text(set.marker).font(.caption.bold()).frame(width: 16)
                                Text(set.statusRaw == SetStatus.skipped.rawValue ? "Skipped: \(set.summary)" : set.summary)
                                Spacer()
                                Image(systemName: "pencil").foregroundStyle(.secondary)
                            }
                        }
                        .foregroundStyle(.primary)
                    }
                    .onDelete { offsets in
                        let sets = entry.orderedSets
                        for i in offsets { context.delete(sets[i]) }
                        WorkoutEdit.save(context)
                    }
                    Button("Add set", systemImage: "plus") { WorkoutEdit.addSet(to: entry, context) }
                } header: {
                    HStack {
                        Text(entry.exerciseName)
                        Spacer()
                        Menu {
                            Button("Remove exercise", systemImage: "trash", role: .destructive) { WorkoutEdit.delete(entry, context) }
                        } label: { Image(systemName: "ellipsis") }
                    }
                }
            }
            Section {
                Button("Add exercise", systemImage: "plus.circle") { addingExercise = true }
            }
        }
        .sheet(item: $editingSet) { SetEditor(set: $0) }
        .sheet(isPresented: $addingExercise) {
            NavigationStack {
                ExercisePicker(title: "Add exercise", library: library) { WorkoutEdit.addExercise($0, to: workout, context) }
            }
        }
        .task { library = (try? GymStore(context).library()) ?? ExerciseLibrary() }
        .onDisappear { WorkoutEdit.save(context) }
    }
}
