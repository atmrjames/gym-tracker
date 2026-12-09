import SwiftUI
import SwiftData
import GymCore
import GymStore

struct HistoryView: View {
    @Environment(\.modelContext) private var context
    @State private var deleting: Workout?
    @Query(filter: #Predicate<Workout> { $0.statusRaw == "completed" }, sort: [SortDescriptor(\Workout.startedAt, order: .reverse)])
    private var workouts: [Workout]

    var body: some View {
        NavigationStack {
            List(workouts) { w in
                NavigationLink(value: w) { WorkoutRow(workout: w) }
                    .swipeActions(allowsFullSwipe: false) {
                        Button("Delete", systemImage: "trash", role: .destructive) { deleting = w }
                    }
            }
            .deleteConfirmation($deleting, fromList: true)
            .overlay {
                if workouts.isEmpty { ContentUnavailableView("No workouts yet", systemImage: "calendar") }
            }
            .navigationTitle("History (\(workouts.count))")
            .navigationDestination(for: Workout.self) { WorkoutDetailView(workout: $0) }
        }
    }
}

struct WorkoutDetailView: View {
    let workout: Workout
    @Environment(\.dismiss) private var dismiss
    @State private var deleting: Workout?

    var body: some View {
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
        .navigationTitle(workout.displayDate.map { $0.formatted(.dateTime.day().month().year()) } ?? workout.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            NavigationLink { WorkoutSummaryView(workout: workout) } label: { Label("Summary", systemImage: "list.bullet.clipboard") }
            Menu {
                Button("Delete workout", systemImage: "trash", role: .destructive) { deleting = workout }
            } label: { Image(systemName: "ellipsis") }
        }
        .deleteConfirmation($deleting) { dismiss() }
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
                    // Straight away and animated, so the list's row count changes in step with its animation.
                    withAnimation { try? GymStore(context).delete(w) }
                    Exporter.shared.schedule()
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
