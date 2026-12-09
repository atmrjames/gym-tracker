import SwiftUI
import SwiftData
import GymCore
import GymStore

struct HistoryView: View {
    @Environment(\.modelContext) private var context
    @State private var deleting: Workout?
    @State private var path = NavigationPath()
    @State private var added: UUID?
    @Query(filter: #Predicate<Workout> { $0.statusRaw == "completed" }, sort: [SortDescriptor(\Workout.startedAt, order: .reverse)])
    private var workouts: [Workout]

    var body: some View {
        NavigationStack(path: $path) {
            List {
                ForEach(workouts) { w in
                    NavigationLink(value: w) { WorkoutRow(workout: w) }
                        // Not .onDelete or a .destructive swipe button: both remove the row from the list at once
                        // and expect the data to go with it, so a confirmation first leaves the list a row short
                        // and UICollectionView crashes ("invalid number of items"). A plain red button just asks.
                        .swipeActions(allowsFullSwipe: false) {
                            Button("Delete", systemImage: "trash") { deleting = w }.tint(.red)
                        }
                }
            }
            .deleteConfirmation($deleting, fromList: true)
            .overlay {
                if workouts.isEmpty { ContentUnavailableView("No workouts yet", systemImage: "calendar") }
            }
            .navigationTitle("History (\(workouts.count))")
            .toolbar {
                Button("Add a past workout", systemImage: "plus") {
                    let w = WorkoutEdit.newWorkout(context)
                    added = w.uid
                    path.append(w)
                }
            }
            .navigationDestination(for: Workout.self) { WorkoutDetailView(workout: $0, startEditing: $0.uid == added) }
        }
    }
}

struct WorkoutDetailView: View {
    let workout: Workout
    var startEditing = false
    @Environment(\.dismiss) private var dismiss
    @State private var deleting: Workout?
    @State private var editing = false

    var body: some View {
        Group {
            if editing { WorkoutEditForm(workout: workout) } else { details }
        }
        .onAppear { if startEditing { editing = true } }
        .navigationTitle(workout.displayDate.map { $0.formatted(.dateTime.day().month().year()) } ?? workout.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button(editing ? "Done" : "Edit") { editing.toggle() }
            if !editing {
                NavigationLink { WorkoutSummaryView(workout: workout) } label: { Label("Summary", systemImage: "list.bullet.clipboard") }
            }
            Menu {
                Button("Delete workout", systemImage: "trash", role: .destructive) { deleting = workout }
            } label: { Image(systemName: "ellipsis") }
        }
        .deleteConfirmation($deleting) { dismiss() }
    }

    private var details: some View {
        List {
            ForEach(workout.orderedBlocks) { block in
                Section(block.kindRaw == BlockType.single.rawValue ? "" : "\(block.kindRaw.capitalized) · \(block.rounds) rounds") {
                    ForEach(block.orderedExercises) { entry in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(entry.exerciseName).font(.headline)
                            if let cue = entry.cue { Text(cue).font(.caption).foregroundStyle(.secondary) }
                            ForEach(entry.orderedSets) { set in
                                HStack {
                                    Text(set.marker).font(.caption.bold()).frame(width: 16)
                                    Text(set.summary)
                                    if let note = set.note { Text(note).font(.caption).foregroundStyle(.secondary) }
                                }
                                .foregroundStyle(set.statusRaw == SetStatus.skipped.rawValue ? .secondary : .primary)
                            }
                        }
                    }
                }
            }
        }
    }
}

extension View {
    /// Asks before deleting a workout, then deletes it and refreshes the exports.
    func deleteConfirmation(_ workout: Binding<Workout?>, fromList: Bool = false, then done: @escaping () -> Void = {}) -> some View {
        modifier(DeleteWorkout(workout: workout, fromList: fromList, done: done))
    }
}

private struct DeleteWorkout: ViewModifier {
    @Binding var workout: Workout?
    let fromList: Bool
    let done: () -> Void
    @Environment(\.modelContext) private var context

    func body(content: Content) -> some View {
        content.confirmationDialog("Delete this workout?", isPresented: Binding(get: { workout != nil }, set: { if !$0 { workout = nil } }),
                                   titleVisibility: .visible, presenting: workout) { w in
            Button("Delete workout", role: .destructive) {
                workout = nil
                if fromList {
                    // As in Apple's SwiftData template: delete in an animation, and save a moment later, so the
                    // list sees one change rather than two overlapping updates.
                    withAnimation { context.delete(w) }
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(1))
                        try? context.save()
                        Exporter.shared.schedule()
                    }
                } else {
                    done()
                    // Let the detail screen close before its workout disappears.
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(600))
                        try? GymStore(context).delete(w)
                        Exporter.shared.schedule()
                    }
                }
            }
        } message: { w in
            Text("\(w.title), \(w.completedSets.count) sets. This can't be undone, and the exports will drop it too.")
        }
    }
}
