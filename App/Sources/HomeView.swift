import SwiftUI
import SwiftData
import GymCore
import GymStore
import UniformTypeIdentifiers

struct HomeView: View {
    @Environment(AppRouter.self) private var router
    @Environment(\.modelContext) private var context
    @State private var pickingFile = false
    @State private var exporter = Exporter.shared
    @Query(filter: #Predicate<Workout> { $0.statusRaw == "planned" }, sort: [SortDescriptor(\Workout.plannedFor)]) private var planned: [Workout]
    @Query private var recent: [Workout]
    @Query(filter: #Predicate<Workout> { $0.statusRaw == "active" }) private var inProgress: [Workout]

    init() {
        var d = FetchDescriptor<Workout>(predicate: #Predicate { $0.statusRaw == "completed" },
                                         sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        d.fetchLimit = 5
        _recent = Query(d)
    }

    var body: some View {
        NavigationStack {
            List {
                if !inProgress.isEmpty {
                    Section("In progress") {
                        ForEach(inProgress) { w in
                            NavigationLink(value: w) { Label(w.title, systemImage: "figure.strengthtraining.traditional") }
                        }
                    }
                }
                Section("Planned") {
                    if planned.isEmpty {
                        Text("No planned workouts. Copy the CSV from ChatGPT, then tap +.").foregroundStyle(.secondary)
                    }
                    ForEach(planned) { w in
                        NavigationLink(value: w) { WorkoutRow(workout: w) }
                    }
                    .onDelete { offsets in
                        for i in offsets { context.delete(planned[i]) }
                        try? context.save()
                    }
                }
                Section {
                    if recent.isEmpty {
                        Text("Import your FitBod history from the Data tab.").foregroundStyle(.secondary)
                    }
                    ForEach(recent) { w in
                        NavigationLink(value: w) { WorkoutRow(workout: w) }
                    }
                } header: {
                    Text("Recent")
                } footer: {
                    if !exporter.problems.isEmpty {
                        Label("An export didn't go through. See the Data tab.", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    } else if let last = exporter.lastExport {
                        Text("Exported \(last.formatted(.relative(presentation: .named))).")
                    }
                }
            }
            .navigationTitle("Gym")
            .toolbar {
                Menu {
                    Button("Paste plan", systemImage: "doc.on.clipboard") {
                        if let text = UIPasteboard.general.string { router.pendingPlan = PendingPlan(text: text) }
                        else { router.notice = "The clipboard has no text. Copy the plan's CSV from ChatGPT first." }
                    }
                    Button("Open plan file", systemImage: "folder") { pickingFile = true }
                } label: { Image(systemName: "plus") }
            }
            .fileImporter(isPresented: $pickingFile, allowedContentTypes: [.commaSeparatedText, .plainText, .text]) { result in
                if case .success(let url) = result { router.open(url) }
            }
            .navigationDestination(for: Workout.self) { w in
                if w.statusRaw == WorkoutStatus.completed.rawValue { WorkoutDetailView(workout: w) } else { WorkoutSessionView(workout: w) }
            }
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
