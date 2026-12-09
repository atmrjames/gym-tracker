import SwiftUI
import SwiftData
import GymCore
import GymStore

struct HomeView: View {
    @Query(filter: #Predicate<Workout> { $0.statusRaw == "planned" }, sort: [SortDescriptor(\Workout.plannedFor)]) private var planned: [Workout]
    @Query private var recent: [Workout]

    init() {
        var d = FetchDescriptor<Workout>(predicate: #Predicate { $0.statusRaw == "completed" },
                                         sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        d.fetchLimit = 5
        _recent = Query(d)
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Planned") {
                    if planned.isEmpty {
                        Text("No planned workouts. Plan import arrives in the next update.").foregroundStyle(.secondary)
                    }
                    ForEach(planned) { w in
                        NavigationLink(value: w) { WorkoutRow(workout: w) }
                    }
                }
                Section("Recent") {
                    if recent.isEmpty {
                        Text("Import your FitBod history from the Data tab.").foregroundStyle(.secondary)
                    }
                    ForEach(recent) { w in
                        NavigationLink(value: w) { WorkoutRow(workout: w) }
                    }
                }
            }
            .navigationTitle("Gym")
            .navigationDestination(for: Workout.self) { WorkoutDetailView(workout: $0) }
        }
    }
}

struct WorkoutRow: View {
    let workout: Workout

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(workout.title).lineLimit(2)
            HStack {
                if let date = workout.displayDate {
                    Text(date, format: .dateTime.weekday(.abbreviated).day().month().year())
                } else if let planned = workout.plannedFor {
                    Text(planned)
                }
                Text("· \(workout.completedSets.count) sets")
            }
            .font(.caption).foregroundStyle(.secondary)
        }
    }
}
