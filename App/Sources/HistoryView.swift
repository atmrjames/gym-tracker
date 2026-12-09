import SwiftUI
import SwiftData
import GymCore
import GymStore

struct HistoryView: View {
    @Query(filter: #Predicate<Workout> { $0.statusRaw == "completed" }, sort: [SortDescriptor(\Workout.startedAt, order: .reverse)])
    private var workouts: [Workout]

    var body: some View {
        NavigationStack {
            List(workouts) { w in
                NavigationLink(value: w) { WorkoutRow(workout: w) }
            }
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
        }
    }
}
