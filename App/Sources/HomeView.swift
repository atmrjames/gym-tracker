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
    @Query(filter: #Predicate<Workout> { $0.statusRaw == "planned" }, sort: [SortDescriptor(\Workout.plannedFor)]) private var planned: [Workout]
    @Query(filter: #Predicate<Workout> { $0.statusRaw == "active" }) private var inProgress: [Workout]

    @State private var added: UUID?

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
                HistorySections()
            }
            .navigationTitle("Gym")
            .task { await activity.refresh(context.container) }
            .refreshable { await activity.loadHealth() }
            .toolbar {
                Menu {
                    Button("Paste plan", systemImage: "doc.on.clipboard") {
                        if let text = UIPasteboard.general.string { router.pendingPlan = PendingPlan(text: text) }
                        else { router.notice = "The clipboard has no text. Copy the plan's CSV from ChatGPT first." }
                    }
                    Button("Open plan file", systemImage: "folder") { pickingFile = true }
                    Divider()
                    Button("Add a past workout", systemImage: "calendar.badge.plus") {
                        let w = WorkoutEdit.newWorkout(context)
                        added = w.uid
                        path.append(w)
                    }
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
            .navigationDestination(for: Workout.self) { WorkoutPage(workout: $0, startEditing: $0.uid == added) }
            .onChange(of: path.count) { _, count in
                // A past workout added and left without any exercises isn't kept.
                guard count == 0, let uid = added else { return }
                added = nil
                if let w = try? GymStore(context).workout(uid: uid), (w.blocks ?? []).isEmpty {
                    context.delete(w)
                    try? context.save()
                }
            }
            // A plan started straight from its preview, or a workout started from the widget or Shortcuts.
            .onChange(of: router.openWorkout) { openRequested() }
            .onAppear(perform: openRequested)
        }
    }

    private func openRequested() {
        guard let uid = router.openWorkout, let w = try? GymStore(context).workout(uid: uid) else { return }
        router.openWorkout = nil
        path = [w]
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
        // Finished workouts come from the background build; planned and active ones are few and change as you go.
        let info = workout.statusRaw == WorkoutStatus.completed.rawValue ? ActivityLog.shared.rows[workout.persistentModelID] : nil
        VStack(alignment: .leading, spacing: 2) {
            Text(info?.title ?? workout.title).lineLimit(2)
            HStack {
                if let date = workout.displayDate {
                    Text(date, format: .dateTime.weekday(.abbreviated).day().month().year())
                } else if let planned = workout.plannedFor {
                    Text(planned)
                }
                Text("· \(info?.sets ?? workout.completedSets.count) sets")
                if workout.weatherSymbol != nil || workout.temperatureC != nil {
                    Text("·")
                    WeatherIcon(symbol: workout.weatherSymbol)
                    if let t = workout.temperatureC { Text("\(Int(t.rounded()))°") }
                }
            }
            .font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// Opens a workout as it was when tapped: a planned or active one stays on the session screen after End, so its
/// summary shows (choosing by the current status swapped in the plain detail page the moment it ended).
struct WorkoutPage: View {
    let workout: Workout
    var startEditing = false
    @State private var live: Bool

    init(workout: Workout, startEditing: Bool = false) {
        self.workout = workout
        self.startEditing = startEditing
        _live = State(initialValue: workout.statusRaw != WorkoutStatus.completed.rawValue)
    }

    var body: some View {
        if live { WorkoutSessionView(workout: workout) } else { WorkoutDetailView(workout: workout, startEditing: startEditing) }
    }
}
