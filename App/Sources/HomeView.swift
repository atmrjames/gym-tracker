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
    @State private var pickingFile = false
    // A NavigationPath, not [Workout]: a typed path silently ignores links of any other type, so Health rows (Activity) never opened.
    @State private var path = NavigationPath()
    @State private var exporter = Exporter.shared
    @State private var activity = ActivityLog.shared
    @Query(filter: #Predicate<Workout> { $0.statusRaw == "planned" }, sort: [SortDescriptor(\Workout.plannedFor)]) private var planned: [Workout]
    @Query(filter: #Predicate<Workout> { $0.statusRaw == "active" }) private var inProgress: [Workout]

    @State private var added: UUID?
    @State private var showingSettings = false

    var body: some View {
        NavigationStack(path: $path) {
            List {
                ClaudePlanSection()
                CycleSection(log: activity)
                RecoverySection(log: activity)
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
                            let doomed = offsets.map { planned[$0] }
                            Background.delete {
                                for w in doomed { context.delete(w) }
                                try? context.save()
                            }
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
            .refreshable { await activity.loadHealth() }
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
            .onAppear(perform: openRequested)
        }
        // Outside the stack: presented from inside it, Settings' own stack pushed its pages twice (James, 12 Dec).
        .sheet(isPresented: $showingSettings) { DataView() }
    }

    /// Resume what's under way; else Claude's plan for today; else the plan on the clipboard (straight in when nothing needs deciding); else
    /// an empty workout. A plan already done or under way isn't started again.
    private func startTapped() {
        if let live = inProgress.first { path = NavigationPath([live]); return }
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
        guard let uid = router.openWorkout, let w = try? GymStore(context).workout(uid: uid) else { return }
        router.openWorkout = nil
        path = NavigationPath([w])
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
                VStack(spacing: 6) {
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
                            Image(systemName: "moon.zzz.fill").foregroundStyle(isToday ? AnyShapeStyle(ActivityStyle.rest.colour) : AnyShapeStyle(.tertiary))
                                .frame(maxWidth: .infinity, minHeight: 52)
                                .background(isToday ? AnyShapeStyle(ActivityStyle.rest.colour.opacity(0.16)) : AnyShapeStyle(.quaternary.opacity(0.5)), in: .rect(cornerRadius: 12))
                        }
                    }
                    .font(.title2)
                    Text(isToday ? "Today" : date.formatted(.dateTime.weekday(.abbreviated)))
                        .font(.caption.weight(isToday ? .semibold : .regular)).foregroundStyle(isToday ? .primary : .secondary)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(status.summary)
    }
}

/// The next four days, each a menu to plan it (James, 14 Dec: plan from here as well as the calendar). Dashed
/// tiles in the plan's colour, as today's plan is above; a plus when nothing is planned.
struct NextDaysPlanner: View {
    @State private var store = PlanStore.shared

    var body: some View {
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        VStack(alignment: .leading, spacing: 6) {
            Text("Next 4 days").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                ForEach(1...4, id: \.self) { i in
                    let day = cal.date(byAdding: .day, value: i, to: today)!
                    let plan = store.plan(for: day)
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
                            Text(day.formatted(.dateTime.weekday(.abbreviated)))
                                .font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .accessibilityLabel("\(day.formatted(.dateTime.weekday(.wide))): \(plan?.label ?? "nothing planned")")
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
        let style = kind == .run && avgHR != nil ? DayPlan.run(avgHR: avgHR).style : ActivityStyle(kind: kind, name: name)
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

/// What can be planned for a day, as menu items: from the next-days tiles and a second tap on a calendar day.
struct DayPlanMenuItems: View {
    let day: Date
    @State private var store = PlanStore.shared

    var body: some View {
        ForEach(DayPlan.offered, id: \.self) { p in
            Button { withAnimation { store.set(p, for: day) } } label: { Label(p.label, systemImage: p.style.symbol) }
        }
        // Days off for a reason, tucked into a submenu so the list stays short (James, 15 Dec).
        Menu("Day off", systemImage: "moon.zzz") {
            ForEach(DayPlan.reasons, id: \.self) { p in
                Button { withAnimation { store.set(p, for: day) } } label: { Label(p.label, systemImage: p.style.symbol) }
            }
        }
        if store.plan(for: day) != nil {
            Divider()
            Button("Clear plan", systemImage: "xmark", role: .destructive) { withAnimation { store.set(nil, for: day) } }
        }
    }
}

/// The next workout Claude has lined up (James, 16 Dec), above the streak: what it is at a glance, with View to
/// see it all and change it before saving (the plan preview), and Start to go now.
struct ClaudePlanSection: View {
    @State private var sync = CloudSync.shared
    @Environment(AppRouter.self) private var router

    var body: some View {
        if let offer = sync.nextPlan() {
            let summary = Self.summary(offer)
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("FROM CLAUDE · " + Self.when(offer).uppercased())
                                .font(.caption.weight(.heavy)).foregroundStyle(.tint)
                            Text(summary.name ?? offer.name ?? "Next workout").font(.title3.bold())
                        }
                        Spacer()
                        if let m = summary.minutes { Text("~\(m) min").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary) }
                    }
                    if !summary.exercises.isEmpty {
                        Text("\(summary.exercises.count) exercises · \(summary.workingSets) working sets").font(.subheadline.weight(.semibold))
                        Text(summary.exercises.joined(separator: ", ")).font(.subheadline).foregroundStyle(.secondary).lineLimit(3)
                    }
                    if let note = offer.note, !note.isEmpty {
                        Text(note).font(.footnote).foregroundStyle(.secondary).lineLimit(3)
                    }
                    HStack(spacing: 10) {
                        Button {
                            router.pendingPlan = PendingPlan(text: offer.csv, cloudPlanID: offer.planId)
                        } label: {
                            Label("View and edit", systemImage: "list.bullet.rectangle").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        Button {
                            router.pendingPlan = PendingPlan(text: offer.csv, autoStart: true, cloudPlanID: offer.planId)
                        } label: {
                            Label("Start now", systemImage: "play.fill").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .font(.headline)
                }
                .padding(.vertical, 4)
            }
        }
    }

    static func when(_ offer: SyncPlanOffer) -> String {
        let cal = Calendar.current
        let parts = (offer.workoutDate ?? "").split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, let date = cal.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return "Next" }
        if cal.isDateInToday(date) { return "Today" }
        if cal.isDateInTomorrow(date) { return "Tomorrow" }
        return date.formatted(.dateTime.weekday(.wide).day().month())
    }

    /// Name, exercises in order (warm-ups left out), working sets and minutes, from the plan's CSV.
    static func summary(_ offer: SyncPlanOffer) -> (name: String?, exercises: [String], workingSets: Int, minutes: Int?) {
        guard let plan = PlanParser.parse(offer.csv).plan else { return (nil, [], 0, nil) }
        var seen: [String] = []
        for r in plan.rows where r.setType == .working || r.setType == .ramp {
            if !seen.contains(r.exercise) { seen.append(r.exercise) }
        }
        return (plan.workoutName, seen, plan.rows.filter { $0.setType == .working }.count, plan.estMinutes)
    }
}
