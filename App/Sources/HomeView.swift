import SwiftUI
import Charts
import SwiftData
import GymCore
import GymStore
import UniformTypeIdentifiers

struct HomeView: View {
    @State private var countdown = Countdown.shared
    @Environment(AppRouter.self) private var router
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var phase
    @State private var pickingFile = false
    // A NavigationPath, not [Workout]: a typed path silently ignores links of any other type, so Health rows (Activity) never opened.
    @State private var path = NavigationPath()
    @State private var exporter = Exporter.shared
    @State private var activity = ActivityLog.shared
    @Query(filter: #Predicate<Workout> { $0.statusRaw == "planned" }, sort: [SortDescriptor(\Workout.plannedFor)]) private var planned: [Workout]
    @Query(filter: #Predicate<Workout> { $0.statusRaw == "active" }) private var inProgress: [Workout]

    @State private var added: UUID?
    @State private var showingSettings = false
    @State private var showingLibrary = false

    var body: some View {
        NavigationStack(path: $path) {
            List {
                RingsSection()
                PainCheckIn()
                NextPlanSection(planned: planned, live: inProgress.first)
                NextSwimSection()
                CycleSection(log: activity)
                RecoverySection(log: activity)
                if !inProgress.isEmpty {
                    Section("In progress") {
                        ForEach(inProgress) { w in
                            NavigationLink(value: w) { Label(w.title, systemImage: "figure.strengthtraining.traditional") }
                        }
                    }
                }
                HistorySections()
            }
            // Start floats at the bottom of Home, over the list (James, 12 Dec).
            .safeAreaBar(edge: .bottom) {
                // Away from the workout screen, the same floating bar as in it (James, 14 Dec); tap it to go back.
                // Paused and a running countdown show here too, as on the workout page: it kept offering Start.
                if let live = inProgress.first, live.status == .active, live.pausedAt != nil {
                    PausedBanner(workout: live)
                } else if let live = inProgress.first, live.status == .active, let set = countdown.running(in: live) {
                    CountdownBanner(set: set, workout: live)
                } else if let live = inProgress.first, live.status == .active {
                    WorkoutBar(workout: live, open: startTapped)
                } else {
                    StartBar(live: inProgress.first, start: startTapped)
                }
            }
            // The app's icon by the title, Settings beside the + menu (James, 12 Dec).
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .task { await activity.refresh(context.container) }
            .task(id: phase) { if phase == .active { await ActivityRings.shared.follow() } }
            .refreshable { await activity.loadHealth(); await ActivityRings.shared.load() }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    HStack(spacing: 10) {
                        // The dumbbell symbol rather than the app icon (James, 12 Dec).
                        // The app icon's barbell, in the icon's gradient (James, 12 Dec: one logo everywhere).
                        HeaderLogo()
                        Text("Gym").font(.title.bold())
                    }
                    .fixedSize()
                    .accessibilityElement(children: .combine)
                }
                .sharedBackgroundVisibility(.hidden)
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Search", systemImage: "magnifyingglass") { router.search = SearchRequest() }
                }
                // The exercises and equipment, by Settings (James, 18 Dec).
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Library", systemImage: "square.grid.2x2") { showingLibrary = true }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Settings", systemImage: "gearshape") { showingSettings = true }
                }
                ToolbarItem(placement: .topBarTrailing) {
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
                    // A short made-up plan to try the app with (James, 15 Dec): warm-up, ramps, a superset, a timed hold.
                    Button("Start test workout", systemImage: "testtube.2") {
                        router.pendingPlan = PendingPlan(text: TestPlan.csv())   // through the plan preview, as a real plan
                    }
                } label: { Image(systemName: "plus") }
                }
            }
            .fileImporter(isPresented: $pickingFile, allowedContentTypes: [.commaSeparatedText, .plainText, .text]) { result in
                if case .success(let url) = result { router.open(url) }
            }
            .navigationDestination(for: Workout.self) { WorkoutPage(workout: $0, startEditing: $0.uid == added) }
            .navigationDestination(for: Activity.self) { HealthActivityView(activity: $0) }
            .navigationDestination(for: Exercise.self) { ExerciseDetailView(exercise: $0) }
            .navigationDestination(for: RecoverySection.Route.self) { _ in BodyMapsView(log: activity) }
            .onChange(of: path.count) { _, count in
                // A past workout added and left without any exercises isn't kept.
                guard count == 0, let uid = added else { return }
                added = nil
                if let w = try? GymStore(context).workout(uid: uid), (w.blocks ?? []).isEmpty {
                    Background.delete {
                        context.delete(w)
                        try? context.save()
                    }
                }
            }
            // A plan started straight from its preview, or a workout started from the widget or Shortcuts.
            .onChange(of: router.openWorkout) { openRequested() }
            .onChange(of: router.openExercise) { openRequested() }
            // Siri can ask for a search with Settings or the Library open: those make way for it.
            .onChange(of: router.search?.id) { _, id in if id != nil { showingSettings = false; showingLibrary = false } }
            .onAppear(perform: openRequested)
        }
        // Outside the stack: presented from inside it, Settings' own stack pushed its pages twice (James, 12 Dec).
        .sheet(isPresented: $showingSettings) { DataView() }
        .sheet(isPresented: $showingLibrary) { LibraryHome() }
        .sheet(item: Binding(get: { router.search }, set: { router.search = $0 })) { SearchView(request: $0) }
    }

    /// Resume what's under way; else Claude's plan for today; else the plan on the clipboard (straight in when nothing needs deciding); else
    /// an empty workout. A plan already done or under way isn't started again.
    private func startTapped() {
        if let live = inProgress.first { path = NavigationPath([live]); return }
        // Today's plan already opened or changed here: its card is at the top of Home, so Start means that one.
        if let w = planned.first(where: { PlanDay($0.plannedFor) == .today }) { path = NavigationPath([w]); return }
        // A plan Claude sent for today (or undated) comes first: it's newer than anything left on the clipboard.
        if let offer = CloudSync.shared.planForToday() {
            if alreadyStarted(offer.csv) {
                CloudSync.shared.mark(planID: offer.planId, "imported")
            } else {
                router.pendingPlan = PendingPlan(text: offer.csv, cloudPlanID: offer.planId)   // always via the preview (James, 15 Dec)
                return
            }
        }
        // hasStrings doesn't ask for paste permission; reading does, unless Settings › Gym › Paste from Other Apps
        // is set to Allow.
        if UIPasteboard.general.hasStrings, let text = UIPasteboard.general.string, CSVKind.detect(text) == .plan,
           !alreadyStarted(text) {
            router.pendingPlan = PendingPlan(text: text)
            return
        }
        startEmpty()
    }

    /// A plan already done or under way isn't started again.
    private func alreadyStarted(_ text: String) -> Bool {
        let store = GymStore(context)
        let plan = PlanParser.parse(text, library: (try? store.library()) ?? ExerciseLibrary()).plan
        return plan.flatMap { try? store.workout(uid: WorkoutRecord(plan: $0).id) }
            .map { $0.statusRaw != WorkoutStatus.planned.rawValue } ?? false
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
        if let uid = router.openExercise {
            router.openExercise = nil
            guard let x = SearchCatalogue.exercise(uid, context) else { return }
            closeSheets()
            path = NavigationPath([x])
            return
        }
        guard let uid = router.openWorkout, let w = try? GymStore(context).workout(uid: uid) else { return }
        router.openWorkout = nil
        closeSheets()
        path = NavigationPath([w])
    }

    /// Something asked for from outside the app (Siri, Spotlight, the widget) opens on Home, not under a sheet.
    private func closeSheets() {
        showingSettings = false
        showingLibrary = false
        router.search = nil
    }
}

/// The main thing the app is for, on its own at the top of Home (James, 12 Dec): resume a workout under way,
/// else start the plan on the clipboard, else an empty workout.
/// The floating Start (or Resume) button at the bottom of Home.
struct StartBar: View {
    var live: Workout?
    var start: () -> Void

    var body: some View {
        Button(action: start) {
            // Taller, with the app's barbell (James, 14 Dec).
            HStack(spacing: 10) {
                if live == nil { BarbellLogo(height: 18) } else { Image(systemName: "arrow.uturn.forward") }
                Text(live == nil ? "Start workout" : "Resume workout")
            }
            .font(.title3.bold())
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
        }
        .buttonStyle(.glassProminent)
        .controlSize(.extraLarge)
        .buttonBorderShape(.capsule)
        .padding(.horizontal, 20)
        .padding(.bottom, 4)
        .sensoryFeedback(.impact, trigger: live == nil)
    }
}

/// Today at a glance (James, 11 Dec): the last four days against 3-on/1-off, whether today is a rest day or an
/// active day, the streak, and the last eight weeks.
struct CycleSection: View {
    let log: ActivityLog

    var body: some View {
        let _ = DayClock.shared.today   // redrawn when the day changes
        let status = log.status
        Section {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        let resting = status.restDue || (!status.today && PlanStore.shared.plan(for: .now)?.isRestLike == true)
                        Text(resting ? "Rest day" : status.today ? "Done for today" : "Active day")
                            .font(.title2.bold())
                            .foregroundStyle(resting ? ActivityStyle.rest.colour : Color.accentColor)
                            .contentTransition(.interpolate)
                        Text(status.restDue ? "Three days on. Recover today." : resting ? "Resting today." : status.today ? "\(status.lastFour) of the last 4 days active." : "\(status.active) of the last 3 days active.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 0) {
                        HStack(spacing: 4) {
                            Image(systemName: "flame.fill").foregroundStyle(.orange).symbolEffect(.bounce, value: status.streak)
                            Text("\(status.streak)").font(.title.bold().monospacedDigit()).contentTransition(.numericText())
                        }
                    }
                }
                lastFourDays(status)
                NextDaysPlanner()
            }
            .padding(.vertical, 6)
            WeeksChart(activities: log.days)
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
    /// The last four days as tiles with each day's activity (James, 12 Dec: like the widget), a rest tile for a
    /// day off, and today dashed until it's done (or the rest day after three on).
    private func lastFourDays(_ status: CycleStatus) -> some View {
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        return HStack(spacing: 8) {
            ForEach(0..<4, id: \.self) { i in
                let date = cal.date(byAdding: .day, value: i - 3, to: today)!
                let style: ActivityStyle? = switch log.marks[date] {
                case .gym: .gym
                case .other: log.dayStyles[date] ?? .other
                default: nil
                }
                let isToday = i == 3
                // Set by hand to something that isn't active (a walk, sick): its own icon in the grey rest tile.
                let idle = PlanStore.shared.edits[DayPlan.key(date)].flatMap { $0.active ? nil : $0.style.symbol } ?? "moon.zzz.fill"
                let tile = VStack(spacing: 6) {
                    Group {
                        if let style {
                            Image(systemName: style.symbol).foregroundStyle(style.colour)
                                .frame(maxWidth: .infinity, minHeight: 52)
                                .background(style.colour.opacity(0.16), in: .rect(cornerRadius: 12))
                                .runBadge(style)
                        } else if isToday, PlanStore.shared.plan(for: date)?.isRestLike == true {
                            // Rest planned for today is confirmed straight away: nothing to do for it.
                            Image(systemName: "moon.zzz.fill").foregroundStyle(ActivityStyle.rest.colour)
                                .frame(maxWidth: .infinity, minHeight: 52)
                                .background(ActivityStyle.rest.colour.opacity(0.16), in: .rect(cornerRadius: 12))
                        } else if isToday, let plan = PlanStore.shared.plan(for: date) {
                            // Anything else stays planned (dashed) until it's been done.
                            // Today's plan from the calendar, dashed until it's done.
                            Image(systemName: plan.style.symbol).foregroundStyle(plan.style.colour)
                                .frame(maxWidth: .infinity, minHeight: 52)
                                .background(plan.style.colour.opacity(0.08), in: .rect(cornerRadius: 12))
                                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(plan.style.colour, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])))
                                .runBadge(plan.style)
                        } else if isToday && !status.restDue {
                            Image(systemName: "plus").foregroundStyle(.tint)
                                .symbolEffect(.pulse)
                                .frame(maxWidth: .infinity, minHeight: 52)
                                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.tint, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3])))
                        } else {
                            Image(systemName: idle).foregroundStyle(isToday ? AnyShapeStyle(ActivityStyle.rest.colour) : AnyShapeStyle(.tertiary))
                                .frame(maxWidth: .infinity, minHeight: 52)
                                .background(isToday ? AnyShapeStyle(ActivityStyle.rest.colour.opacity(0.16)) : AnyShapeStyle(.quaternary.opacity(0.5)), in: .rect(cornerRadius: 12))
                        }
                    }
                    .font(.title2)
                    // Day of the month too, "Tue 24" (James, 20 Dec).
                    Text(isToday ? "Today" : date.formatted(.dateTime.weekday(.abbreviated)) + " " + date.formatted(.dateTime.day()))
                        .font(.caption.weight(isToday ? .semibold : .regular)).foregroundStyle(isToday ? .primary : .secondary)
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
                .frame(maxWidth: .infinity)
                // A past day's tile is a menu to say what he did that day (James, 23 Dec), as the next days' plan theirs.
                if isToday, log.types(on: date).count > 1 {
                    Menu { MainActivityItems(day: date) } label: { tile }
                        .accessibilityLabel("Today: \(log.style(on: date)?.tag ?? "") · \(status.summary)")
                        .accessibilityHint("Picks today's main activity")
                } else if isToday {
                    tile.accessibilityElement(children: .ignore).accessibilityLabel("Today: \(status.summary)")
                } else {
                    Menu { DayPlanMenuItems(day: date) } label: { tile }
                        .accessibilityLabel("\(date.formatted(.dateTime.weekday(.wide))): \(log.style(on: date)?.tag ?? "Rest")")
                        .accessibilityHint("Changes what you did that day")
                }
            }
        }
        .sensoryFeedback(.selection, trigger: PlanStore.shared.edits)
    }
}

/// The next four days, each a menu to plan it (James, 14 Dec: plan from here as well as the calendar). Dashed
/// tiles in the plan's colour, as today's plan is above; a plus when nothing is planned.
struct NextDaysPlanner: View {
    @State private var store = PlanStore.shared
    /// Planned workouts fill their day too, as on the widget (20 Dec).
    @Query(filter: #Predicate<Workout> { $0.statusRaw == "planned" }) private var planned: [Workout]

    var body: some View {
        let cal = Calendar.current
        let today = DayClock.shared.today
        VStack(alignment: .leading, spacing: 6) {
            Text("Next 4 days").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                ForEach(1...4, id: \.self) { i in
                    let day = cal.date(byAdding: .day, value: i, to: today)!
                    let workout = planned.first { $0.plannedFor == DayPlan.key(day) }
                    let plan = store.plan(for: day) ?? (workout == nil ? nil : DayPlan.gym)
                    Menu {
                        DayPlanMenuItems(day: day)
                    } label: {
                        VStack(spacing: 4) {
                            let colour = plan?.style.colour ?? .secondary
                            Image(systemName: plan?.style.symbol ?? "plus").font(.title3).foregroundStyle(colour)
                                .frame(maxWidth: .infinity, minHeight: 40)
                                .background(colour.opacity(plan == nil ? 0 : 0.1), in: .rect(cornerRadius: 10))
                                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(colour.opacity(plan == nil ? 0.4 : 1),
                                                                                     style: StrokeStyle(lineWidth: 1.2, dash: [4, 3])))
                                .runBadge(plan?.style)
                            Text(day.formatted(.dateTime.weekday(.abbreviated)) + " " + day.formatted(.dateTime.day()))
                                .font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .accessibilityLabel("\(day.formatted(.dateTime.weekday(.wide))): \(workout?.name ?? plan?.label ?? "nothing planned")")
                }
            }
        }
        .sensoryFeedback(.selection, trigger: store.plans)
    }
}

/// Active days per week for the last eight weeks, each day in its type's colour (gym first), against the
/// 3-on/1-off pace (about five days a week).
struct WeeksChart: View {
    let activities: [Activity]

    private struct Bar: Identifiable { var week: Date; var style: ActivityStyle; var days: Int; var id: String { "\(week)\(style.tag)" } }

    private var bars: [Bar] {
        let cal = Calendar.current
        guard let thisWeek = cal.dateInterval(of: .weekOfYear, for: .now)?.start,
              let first = cal.date(byAdding: .weekOfYear, value: -7, to: thisWeek) else { return [] }
        // Each active day once, as its main type: gym if there was a gym session, else the longest activity.
        var days: [Date: Activity] = [:]
        for a in activities where a.counts && a.date >= first {
            let day = cal.startOfDay(for: a.date)
            if let have = days[day], have.kind == .gym || (a.kind != .gym && have.minutes >= a.minutes) { continue }
            days[day] = a
        }
        var counts: [Date: [ActivityStyle: Int]] = [:]
        for (day, a) in days {
            guard let week = cal.dateInterval(of: .weekOfYear, for: day)?.start else { continue }
            counts[week, default: [:]][ActivityStyle(kind: a.kind, name: a.name), default: 0] += 1
        }
        return counts.flatMap { week, styles in
            styles.sorted { ($0.key == .gym ? 0 : 1, $0.key.tag) < ($1.key == .gym ? 0 : 1, $1.key.tag) }
                .map { Bar(week: week, style: $0.key, days: $0.value) }
        }
    }

    /// The types in the chart, gym first, then by name.
    private var legend: [ActivityStyle] {
        let styles: [ActivityStyle] = Array(Set(bars.map(\.style)))
        func key(_ st: ActivityStyle) -> String { st == .gym ? "" : st.tag }
        return styles.sorted { key($0) < key($1) }
    }

    var body: some View {
        let _ = DayClock.shared.today   // redrawn when the day changes
        let bars = self.bars
        VStack(alignment: .leading, spacing: 6) {
            Text("Active days, last 8 weeks").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Chart {
                ForEach(bars) { b in
                    BarMark(x: .value("Week", b.week, unit: .weekOfYear), y: .value("Days", b.days))
                        .foregroundStyle(b.style.colour)
                        .cornerRadius(3)
                }
                RuleMark(y: .value("Pace", 5.25))
                    .foregroundStyle(.secondary.opacity(0.6))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
            .chartYScale(domain: 0...7)
            .chartYAxis { AxisMarks(values: [0, 3, 5, 7]) }
            .chartXAxis { AxisMarks(values: .stride(by: .weekOfYear, count: 2)) { _ in AxisValueLabel(format: .dateTime.day().month(.abbreviated)) } }
            .frame(height: 120)
            HStack(spacing: 10) {
                ForEach(legend, id: \.self) { st in
                    HStack(spacing: 3) { Circle().fill(st.colour).frame(width: 7, height: 7); Text(st.tag) }
                }
            }
            .font(.caption2).foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }
}

struct WorkoutRow: View {
    let workout: Workout
    /// The same session from Apple Health, folded in: its time, distance, heart rate and calories fill the gaps.
    var health: Activity?

    var body: some View {
        // Finished workouts come from the background build; planned and active ones are few and change as you go.
        let info = workout.statusRaw == WorkoutStatus.completed.rawValue ? ActivityLog.shared.rows[workout.persistentModelID] : nil
        let kind = info?.kind ?? .gym
        let name = info?.title ?? workout.title
        let km = health?.km ?? 0
        let minutes = info?.minutes ?? health?.minutes
        let calories = workout.activeCalories ?? health?.calories
        // A run or walk reads by its distance, as in Health; a gym session by its name.
        let title = kind != .gym && km > 0 ? String(format: "%.1f km", km) : name
        let avgHR = workout.avgHeartRate ?? info?.avgHR ?? health?.avgHR
        // A run is tagged and shaded by its intensity (James, 14 Dec), FitBod's copy of it too.
        let style = kind == .run && avgHR != nil ? DayPlan.run(avgHR: avgHR).style
            : ActivityStyle(kind: kind, name: kind == .other ? "Cycling" : name)   // the only other an app workout can be
        ActivityRowLayout(style: style, title: title, date: workout.displayDate,
                          plannedFor: workout.plannedFor, detail: minutes.map { "\(Int($0.rounded())) min" } ?? "",
                          effort: workout.sessionRPE ?? health?.effort,
                          avgHR: avgHR, calories: calories,
                          temperatureC: workout.temperatureC ?? health?.temperatureC, weatherSymbol: workout.weatherSymbol, pr: info?.pr ?? false)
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

/// The icon's barbell by the Gym title: the icon's gradient in light mode, the brighter teal accent in dark mode,
/// where the gradient's navy end disappears into black.
struct HeaderLogo: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        if scheme == .dark { BarbellLogo(height: 22).foregroundStyle(Color.accentColor) }
        else { BarbellLogo(height: 22).foregroundStyle(GymBrand.background) }
    }
}

/// A quick plan for trying things out: short rests and holds, so a run-through takes a few minutes.
enum TestPlan {
    static func csv(now: Date = .now) -> String {
        let local = Date.ISO8601FormatStyle(timeZone: .current)   // the default is UTC: yesterday, in a Sydney morning
        let day = now.formatted(local.year().month().day())
        let id = "test-" + now.formatted(local.year().month().day().time(includingFractionalSeconds: false)).replacingOccurrences(of: ":", with: "")
        let head = "FormatVersion,PlanID,WorkoutName,WorkoutDate,EstMinutes,Block,BlockType,RoundNo,Order,Exercise,ExerciseID,WeightMode,SideMode,SetType,SetNo,TargetReps,TargetWeightKg,TargetDurationS,TargetRIR,RestS,Cue,Progression,PlanNote"
        let rows = [
            "1,single,1,1,Cycling - Stationary,,,,warmup,1,,,20,,10",
            "2,single,1,1,Wall Slide Stretch,,bodyweight,bilateral,mobility,1,5,,,,10",
            "3,single,1,1,Cable Row,,stack,bilateral,ramp,1,6,85,,,15",
            "3,single,1,1,Cable Row,,stack,bilateral,working,1,10-12,125,,2,20",
            "3,single,1,1,Cable Row,,stack,bilateral,working,2,10-12,125,,1,20",
            "4,superset,1,1,Isometric Leg Extension,,stack,bilateral,working,1,,45,15,2,0",
            "4,superset,1,2,Dead Bug,,bodyweight,eachSide,working,1,10,,,2,20",
            "4,superset,2,1,Isometric Leg Extension,,stack,bilateral,working,2,,45,15,2,0",
            "4,superset,2,2,Dead Bug,,bodyweight,eachSide,working,2,10,,,1,0",
        ]
        return ([head] + rows.map { "1,\(id),Test workout,\(day),5,\($0),,," }).joined(separator: "\n")
    }
}

/// What can be planned for a day, or for a past day what was done, as menu items: from the streak and next-days
/// tiles and a second tap on a calendar day.
struct DayPlanMenuItems: View {
    let day: Date
    @State private var store = PlanStore.shared

    var body: some View {
        if ActivityLog.shared.types(on: day).count > 1 {
            MainActivityItems(day: day)
            Divider()
        }
        // Runs and rides in their own submenus, so the list stays short (James, 18 Dec).
        ForEach(DayPlan.offered.filter { !$0.isRun && !$0.isRide }, id: \.self) { p in
            if p == .swim {
                group("Run", "figure.run", [.runZ2, .runZ3, .runAllOut])
                group("Cycle", "figure.outdoor.cycle", [.cycleIndoor, .cycleOutdoor])
            }
            item(p)
        }
        // Days off for a reason, tucked into a submenu so the list stays short (James, 15 Dec).
        Menu("Day off", systemImage: "moon.zzz") {
            ForEach(DayPlan.reasons, id: \.self) { p in
                Button { withAnimation { store.choose(p, for: day) } } label: { Label(p.label, systemImage: p.style.symbol) }
            }
        }
        if store.choice(for: day) != nil {
            Divider()
            if PlanStore.isPast(day) {
                Button("Use what's logged", systemImage: "arrow.uturn.backward") { withAnimation { store.choose(nil, for: day) } }
            } else {
                Button("Clear plan", systemImage: "xmark", role: .destructive) { withAnimation { store.choose(nil, for: day) } }
            }
        }
    }

    private func item(_ p: DayPlan) -> some View {
        Button { withAnimation { store.choose(p, for: day) } } label: { Label(p.label, systemImage: p.style.symbol) }
    }

    private func group(_ title: String, _ symbol: String, _ plans: [DayPlan]) -> some View {
        Menu(title, systemImage: symbol) { ForEach(plans, id: \.self) { item($0) } }
    }
}


/// The morning after an exercise he tagged with pain: how it feels today, 0-10 (Claude, 20 Dec). Shown on the day
/// after the workout, all that day (so a mis-tap can be fixed).
struct PainCheckIn: View {
    @Query(filter: #Predicate<Workout> { $0.statusRaw == "completed" }, sort: [SortDescriptor(\Workout.startedAt, order: .reverse)])
    private var done: [Workout]

    var body: some View {
        let cal = Calendar.current
        let yesterday = cal.date(byAdding: .day, value: -1, to: DayClock.shared.today)!
        let due = done.prefix(10).filter { w in w.startedAt.map { cal.isDate($0, inSameDayAs: yesterday) } ?? false }
            .flatMap { $0.orderedBlocks.flatMap(\.orderedExercises) }
            .filter { $0.feedbackTags.contains("Pain") || $0.painScore != nil || $0.exercise?.painTracked == true }
        if !due.isEmpty {
            Section {
                ForEach(due, id: \.persistentModelID) { e in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(e.exerciseName).font(.headline)
                        if let s = e.painScore { Text("Yesterday: \(s)/10 during").font(.caption).foregroundStyle(.secondary) }
                        PainScale(entry: e, onPanel: false, nextDay: true)
                    }
                    .padding(.vertical, 4)
                }
            } header: { Text("Pain check-in") } footer: {
                Text("From exercises you tagged with pain yesterday. Claude reads these.")
            }
        }
    }
}
