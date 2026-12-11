import SwiftUI
import SwiftData
import GymCore
import GymStore
import UniformTypeIdentifiers

struct HomeView: View {
    @Environment(AppRouter.self) private var router
    @Environment(\.modelContext) private var context
    @State private var pickingFile = false
    @State private var path: [Workout] = []
    @State private var exporter = Exporter.shared
    @State private var activity = ActivityLog.shared
    @Query(filter: #Predicate<Workout> { $0.statusRaw == "completed" }) private var done: [Workout]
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
        NavigationStack(path: $path) {
            List {
                CycleSection(log: activity)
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
            .task(id: done.count) { await activity.refresh(context.container) }
            .refreshable { await activity.loadHealth() }
            .toolbar {
                Menu {
                    Button("Paste plan", systemImage: "doc.on.clipboard") {
                        if let text = UIPasteboard.general.string { router.pendingPlan = PendingPlan(text: text) }
                        else { router.notice = "The clipboard has no text. Copy the plan's CSV from ChatGPT first." }
                    }
                    Button("Open plan file", systemImage: "folder") { pickingFile = true }
                    Divider()
                    Button("Start empty workout", systemImage: "play") {
                        // Paste a plan or add exercises once it's going.
                        let w = Workout(uid: UUID(), name: "Workout")
                        w.sourceRaw = WorkoutSource.app.rawValue
                        context.insert(w)
                        Session.start(w, context)
                        path.append(w)
                    }
                } label: { Image(systemName: "plus") }
            }
            .fileImporter(isPresented: $pickingFile, allowedContentTypes: [.commaSeparatedText, .plainText, .text]) { result in
                if case .success(let url) = result { router.open(url) }
            }
            .navigationDestination(for: Workout.self) { WorkoutPage(workout: $0) }
        }
    }
}

/// Where the 3-on/1-off cycle is, and the streak of complete cycles.
struct CycleSection: View {
    let log: ActivityLog

    var body: some View {
        let status = log.status
        Section {
            HStack(spacing: 6) {
                ForEach(0..<3, id: \.self) { i in
                    Image(systemName: i < status.active ? "circle.fill" : "circle")
                }
                Image(systemName: status.restDue ? "moon.zzz.fill" : "moon.zzz").foregroundStyle(status.restDue ? .indigo : .secondary)
                Spacer()
                VStack(alignment: .trailing) {
                    Text("\(status.streak)").font(.title2.bold().monospacedDigit())
                    Text(status.streak == 1 ? "cycle" : "cycles").font(.caption).foregroundStyle(.secondary)
                }
            }
            .foregroundStyle(.tint)
            Text(status.summary.prefix(1).uppercased() + status.summary.dropFirst() + ". Longest streak \(status.longest).")
                .font(.subheadline).foregroundStyle(.secondary)
            if !log.healthConnected {
                Button("Count runs, swims and football from Apple Health", systemImage: "heart.text.square") {
                    Task { await log.connectHealth() }
                }
            }
            if let problem = log.healthProblem { Text(problem).font(.caption).foregroundStyle(.orange) }
        } header: {
            Text("3-on/1-off cycle")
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

/// Opens a workout as it was when tapped: a planned or active one stays on the session screen after End, so its
/// summary shows (choosing by the current status swapped in the plain detail page the moment it ended).
struct WorkoutPage: View {
    let workout: Workout
    @State private var live: Bool

    init(workout: Workout) {
        self.workout = workout
        _live = State(initialValue: workout.statusRaw != WorkoutStatus.completed.rawValue)
    }

    var body: some View {
        if live { WorkoutSessionView(workout: workout) } else { WorkoutDetailView(workout: workout) }
    }
}
