import SwiftUI
import Charts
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
                CycleSection(log: activity, next: planned.first) {
                    if let next = planned.first { path = [next] } else { startEmpty() }
                }
                if !inProgress.isEmpty {
                    Section("In progress") {
                        ForEach(inProgress) { w in
                            NavigationLink(value: w) { Label(w.title, systemImage: "figure.strengthtraining.traditional") }
                        }
                    }
                }
                if !planned.isEmpty {
                    Section("Planned") {
                        ForEach(planned) { w in
                            NavigationLink(value: w) { WorkoutRow(workout: w) }
                        }
                        .onDelete { offsets in
                            for i in offsets { context.delete(planned[i]) }
                            try? context.save()
                        }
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
                    Button("Start empty workout", systemImage: "play", action: startEmpty)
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

    /// Paste a plan or add exercises once it's going.
    private func startEmpty() {
        let w = Workout(uid: UUID(), name: "Workout")
        w.sourceRaw = WorkoutSource.app.rawValue
        context.insert(w)
        Session.start(w, context)
        path.append(w)
    }

    private func openRequested() {
        guard let uid = router.openWorkout, let w = try? GymStore(context).workout(uid: uid) else { return }
        router.openWorkout = nil
        path = [w]
    }
}

/// Today at a glance (James, 11 Dec): the last four days against 3-on/1-off, whether today is a rest day or an
/// active day, the streak, a way to start, and the last eight weeks.
struct CycleSection: View {
    let log: ActivityLog
    /// The next planned workout, if any: Start opens it.
    var next: Workout?
    var start: () -> Void = {}

    var body: some View {
        let status = log.status
        Section {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(status.restDue ? "Rest day" : status.today ? "Done for today" : "Active day")
                            .font(.title2.bold())
                            .foregroundStyle(status.restDue ? Color.indigo : Color.accentColor)
                            .contentTransition(.interpolate)
                        Text(status.restDue ? "Three days on. Recover today." : status.today ? "\(status.lastFour) of the last 4 days active." : "\(status.active) of the last 3 days active.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 0) {
                        HStack(spacing: 4) {
                            Image(systemName: "flame.fill").foregroundStyle(.orange).symbolEffect(.bounce, value: status.streak)
                            Text("\(status.streak)").font(.title.bold().monospacedDigit()).contentTransition(.numericText())
                        }
                        Text("day streak · best \(status.longest)").font(.caption).foregroundStyle(.secondary)
                    }
                }
                lastFourDays(status)
                if !status.today {
                    Button(action: start) {
                        Label(next.map { "Start " + $0.title } ?? "Start workout", systemImage: "play.fill")
                            .font(.headline).lineLimit(1).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                }
            }
            .padding(.vertical, 6)
            WeeksChart(activities: log.all)
            if !log.healthConnected {
                Button("Count runs, swims and football from Apple Health", systemImage: "heart.text.square") {
                    Task { await log.connectHealth() }
                }
            }
            if let problem = log.healthProblem { Text(problem).font(.caption).foregroundStyle(.orange) }
        } header: {
            Text("Today")
        }
    }

    /// Four columns: the three days before today, then today.
    private func lastFourDays(_ status: CycleStatus) -> some View {
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        let days = status.recent + [status.today]
        return HStack(spacing: 0) {
            ForEach(0..<4, id: \.self) { i in
                let date = cal.date(byAdding: .day, value: i - 3, to: today)!
                VStack(spacing: 6) {
                    Group {
                        if i == 3 && status.restDue {
                            Image(systemName: "moon.zzz.fill").foregroundStyle(.indigo)
                        } else if days[i] {
                            Image(systemName: i == 3 ? "checkmark.circle.fill" : "circle.fill").foregroundStyle(.tint)
                        } else {
                            Image(systemName: i == 3 ? "circle.dashed" : "circle").foregroundStyle(i == 3 ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                        }
                    }
                    .font(.title)
                    .symbolEffect(.pulse, isActive: i == 3 && !days[3] && !status.restDue)
                    Text(i == 3 ? "Today" : date.formatted(.dateTime.weekday(.abbreviated)))
                        .font(.caption.weight(i == 3 ? .semibold : .regular)).foregroundStyle(i == 3 ? .primary : .secondary)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(status.summary)
    }
}

/// Active days per week for the last eight weeks, gym and other activity stacked, against the 3-on/1-off pace
/// (about five days a week).
struct WeeksChart: View {
    let activities: [Activity]

    private struct Bar: Identifiable { var week: Date; var kind: String; var days: Int; var id: String { "\(week)\(kind)" } }

    private var bars: [Bar] {
        let cal = Calendar.current
        let thisWeek = cal.dateInterval(of: .weekOfYear, for: .now)!.start
        let first = cal.date(byAdding: .weekOfYear, value: -7, to: thisWeek)!
        var gymDays: [Date: Set<Date>] = [:], otherDays: [Date: Set<Date>] = [:]
        for a in activities where a.counts && a.date >= first {
            let week = cal.dateInterval(of: .weekOfYear, for: a.date)!.start
            let day = cal.startOfDay(for: a.date)
            if a.kind == .gym { gymDays[week, default: []].insert(day) } else { otherDays[week, default: []].insert(day) }
        }
        return (0..<8).flatMap { i -> [Bar] in
            let week = cal.date(byAdding: .weekOfYear, value: i, to: first)!
            let gym = gymDays[week] ?? []
            let other = (otherDays[week] ?? []).subtracting(gym)
            return [Bar(week: week, kind: "Gym", days: gym.count), Bar(week: week, kind: "Other", days: other.count)]
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Active days, last 8 weeks").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Chart {
                ForEach(bars) { b in
                    BarMark(x: .value("Week", b.week, unit: .weekOfYear), y: .value("Days", b.days))
                        .foregroundStyle(by: .value("Type", b.kind))
                        .cornerRadius(3)
                }
                RuleMark(y: .value("Pace", 5.25))
                    .foregroundStyle(.secondary.opacity(0.6))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
            .chartForegroundStyleScale(["Gym": Color.teal, "Other": Color.green])
            .chartYScale(domain: 0...7)
            .chartYAxis { AxisMarks(values: [0, 3, 5, 7]) }
            .chartXAxis { AxisMarks(values: .stride(by: .weekOfYear, count: 2)) { _ in AxisValueLabel(format: .dateTime.day().month(.abbreviated)) } }
            .chartLegend(position: .top, alignment: .trailing)
            .frame(height: 120)
        }
        .padding(.vertical, 4)
    }
}

struct WorkoutRow: View {
    let workout: Workout

    var body: some View {
        // Finished workouts come from the background build; planned and active ones are few and change as you go.
        let info = workout.statusRaw == WorkoutStatus.completed.rawValue ? ActivityLog.shared.rows[workout.persistentModelID] : nil
        let title = info?.title ?? workout.title
        ActivityRowLayout(style: ActivityStyle(kind: info?.kind ?? .gym, name: title), title: title, date: workout.displayDate,
                          plannedFor: workout.plannedFor,
                          detail: info?.minutes.map { "\(Int($0.rounded())) min" } ?? "",
                          effort: workout.sessionRPE, avgHR: workout.avgHeartRate ?? info?.avgHR,
                          temperatureC: workout.temperatureC, weatherSymbol: workout.weatherSymbol)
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
