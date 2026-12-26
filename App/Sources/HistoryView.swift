import SwiftUI
import SwiftData
import GymCore
import GymStore

/// The history, shown on Home under Planned: a month calendar, then the workouts (that month's, or a tapped day's).
struct HistorySections: View {
    @Environment(\.modelContext) private var context
    @State private var deleting: Workout?
    @State private var activity = ActivityLog.shared
    @State private var month = HistorySections.thisMonth
    @State private var selectedDay: Date?
    @State private var recentDays = 14
    @State private var filter: String?
    @State private var exporter = Exporter.shared
    @State private var plans = PlanStore.shared
    @State private var swims = SwimStore.shared

    var body: some View {
        let _ = DayClock.shared.today   // redrawn when the day changes
        Section {
            MonthCalendar(month: $month, selected: $selectedDay, marks: activity.marks, light: activity.lightDays, styles: activity.dayStyles,
                          lightStyles: activity.lightStyles, planned: plans.plans, edits: plans.edits)
        } header: {
            Text("History")
        }
        let total = activity.rows.count
        // A month that hasn't started yet has nothing to list, so no header or filter either (James, 12 Dec).
        let futureMonth = selectedDay == nil && month > Calendar.current.startOfDay(for: .now)
        Section {
            // Today or a later day: what's planned for it (James, 12 Dec).
            if let day = selectedDay, day >= Calendar.current.startOfDay(for: .now) {
                // Once it's done, the workout below stands for it (James, 23 Dec); only the day's note stays.
                if plans.plan(for: day)?.isDone(on: day, in: activity.all) == true {
                    if let note = plans.note(for: day) { Label(note, systemImage: "note.text").font(.subheadline).foregroundStyle(.secondary) }
                } else {
                    DayPlanRow(day: day)
                }
                if plans.plan(for: day) == .swim || swims.plan(for: day) != nil, !DayPlan.swim.isDone(on: day, in: activity.all) {
                    SwimPlanRow(day: day, full: true)
                }
            } else if let day = selectedDay {
                // An earlier day: what it counts as, to correct (James, 23 Dec).
                DayEditRow(day: day)
            }
            // More than one type today: which stands for the day (James, 26 Dec). A past day's row above has the same choice.
            if let day = selectedDay, Calendar.current.isDateInToday(day), activity.types(on: day).count > 1 { MainActivityRow(day: day) }
            if !futureMonth && !(selectedDay.map { $0 > Calendar.current.startOfDay(for: .now) } ?? false) {
                WorkoutListRows(range: range, health: activity.health, filter: filter, deleting: $deleting)
            }
            if selectedDay == nil && showingThisMonth && !reachedStart {
                // More loads as the end of the list comes into view (James, 12 Dec: no Show more button). The task
                // runs again each time the window grows, so while this row is still on screen (a filter that
                // leaves few rows) it keeps going until the screen is full or history runs out.
                HStack { Spacer(); ProgressView(); Spacer() }
                    .listRowSeparator(.hidden)
                    .task(id: "\(recentDays)|\(filter ?? "")") {
                        try? await Task.sleep(for: .milliseconds(120))
                        guard !Task.isCancelled, !reachedStart else { return }
                        recentDays += filter == nil ? 14 : max(28, recentDays / 2)
                    }
            }
        } header: {
            if !futureMonth { HStack {
                Text(selectedDay.map { $0.formatted(Date.FormatStyle.dateTime.weekday(.wide).day().month().withYear(unlessThisYear: $0)) }
                     ?? (showingThisMonth ? "Recent" : month.formatted(.dateTime.month(.wide).year())))
                // Back to everything, as a tap on today's planning menu can't deselect it (James, 17 Dec).
                if selectedDay != nil {
                    Button { withAnimation { selectedDay = nil } } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .accessibilityLabel("Clear the selected day")
                }
                Spacer()
                // Filter by type (James, 11 Dec).
                Menu {
                    Picker("Type", selection: $filter) {
                        Text("All").tag(String?.none)
                        ForEach(filters, id: \.label) { f in
                            Label(f.label, systemImage: f.style.symbol).tag(String?.some(f.label))
                        }
                    }
                } label: {
                    let style = filter.flatMap { l in filters.first { $0.label == l }?.style }
                    Label(filter ?? "All",
                          systemImage: filter == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(style?.colour ?? .accentColor)
                        .textCase(nil)
                }
            } }
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if selectedDay != nil || !showingThisMonth {
                    Button("Show recent workouts") { selectedDay = nil; month = Self.thisMonth }.font(.footnote)
                }
                if !exporter.problems.isEmpty {
                    Label("An export didn't go through. See Settings.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                } else if let last = exporter.lastExport, total > 0 {
                    Text("\(total) workouts · exported \(last.formatted(.relative(presentation: .named))).")
                }
            }
        }
        // Blank room below the list, so a short or empty one (a quiet day, a new month) never shrinks the page
        // and makes it jump while you're scrolling the calendar (James, 14 Dec).
        Section { Color.clear.frame(height: 480).listRowBackground(Color.clear).listRowSeparator(.hidden) }
        .task { await activity.refresh(context.container) }
        .onChange(of: filter) { recentDays = 14 }
        // Into a new month while showing the old one as the current: move on with it.
        .onChange(of: DayClock.shared.today) { old, _ in
            if selectedDay == nil, month == Calendar.current.dateInterval(of: .month, for: old)?.start { month = Self.thisMonth }
        }
    }

    private var filters: [(label: String, style: ActivityStyle)] { ActivityStyle.filters(health: activity.health, keeping: filter) }

    /// The window already goes back past the first workout, so there's nothing more to load.
    private var reachedStart: Bool {
        guard let first = activity.firstDate else { return true }
        return range.start <= first
    }

    static var thisMonth: Date { Calendar.current.dateInterval(of: .month, for: .now)!.start }
    private var showingThisMonth: Bool { month == Self.thisMonth }

    /// The tapped day's workouts; else, when browsing an earlier month, that month's; else the latest (newest first).
    private var range: DateInterval {
        let cal = Calendar.current
        if let day = selectedDay { return cal.dateInterval(of: .day, for: day) ?? DateInterval(start: day, duration: 86_400) }
        if showingThisMonth {
            let end = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: .now))!
            return DateInterval(start: cal.date(byAdding: .day, value: -recentDays, to: end)!, end: end)
        }
        return cal.dateInterval(of: .month, for: month) ?? DateInterval(start: month, duration: 31 * 86_400)
    }
}

/// Fetches only the rows shown: a query of all 840-odd workouts made SwiftData fault them in on the main thread
/// each time Home redrew, which was the stutter left after the first round of fixes. Health's runs, walks and
/// swims for the same days sit in among them, and a Health workout that is plainly the same session as one in
/// the app (FitBod also logged runs and walks) is folded into it rather than shown twice (James, 11 Dec).
private struct WorkoutListRows: View {
    @Query private var workouts: [Workout]
    let health: [Activity]
    let range: DateInterval
    let filter: String?
    @Binding var deleting: Workout?

    init(range: DateInterval, health: [Activity], filter: String?, deleting: Binding<Workout?>) {
        let done = WorkoutStatus.completed.rawValue
        let start = range.start, end = range.end
        let predicate = #Predicate<Workout> { $0.statusRaw == done && $0.startedAt != nil && $0.startedAt! >= start && $0.startedAt! < end }
        _workouts = Query(FetchDescriptor(predicate: predicate, sortBy: [SortDescriptor(\Workout.startedAt, order: .reverse)]))
        self.health = health
        self.range = range
        self.filter = filter
        _deleting = deleting
    }

    private enum Item: Identifiable {
        case workout(Workout, Activity.Kind, Activity?)
        case health(Activity)
        var id: String {
            switch self {
            case .workout(let w, _, _): "w\(w.uid)"
            case .health(let a): "h\(a.healthID?.uuidString ?? "\(a.date.timeIntervalSince1970)\(a.kind)")"
            }
        }
        var date: Date {
            switch self {
            case .workout(let w, _, _): w.startedAt ?? .distantPast
            case .health(let a): a.date
            }
        }
        var kind: Activity.Kind {
            switch self {
            case .workout(_, let k, _): k
            case .health(let a): a.kind
            }
        }
        var filterLabel: String {
            switch self {
            case .workout(_, let k, let extra): ActivityStyle.filterLabel(kind: k, name: extra?.name ?? (k == .other ? "Cycling" : ""))
            case .health(let a): ActivityStyle.filterLabel(kind: a.kind, name: a.name)
            }
        }
    }

    /// Two copies of one Health session (the Watch's and FitBod's) become one, keeping what each has.
    static func merged(_ a: Activity, _ b: Activity) -> Activity {
        var m = (a.avgHR != nil || b.avgHR == nil) ? a : b
        let o = m == a ? b : a
        if m.km == 0 { m.km = o.km }
        if m.minutes == 0 { m.minutes = o.minutes }
        m.effort = m.effort ?? o.effort
        m.avgHR = m.avgHR ?? o.avgHR
        m.maxHR = m.maxHR ?? o.maxHR
        m.calories = m.calories ?? o.calories
        m.temperatureC = m.temperatureC ?? o.temperatureC
        m.humidity = m.humidity ?? o.humidity
        m.weatherCondition = m.weatherCondition ?? o.weatherCondition
        return m
    }

    private var items: [Item] {
        let rows = ActivityLog.shared.rows
        var others: [Activity] = []
        for a in health.filter({ range.contains($0.date) }).sorted(by: { $0.date < $1.date }) {
            if let i = others.firstIndex(where: { $0.kind == a.kind && Activity.sameSession($0.date, $0.end, a.date, a.end) }) {
                others[i] = Self.merged(others[i], a)
            } else {
                others.append(a)
            }
        }
        var list: [Item] = []
        for w in workouts where !PendingDeletes.shared.ids.contains(w.persistentModelID) {
            let k = rows[w.persistentModelID]?.kind ?? .gym
            let start = w.startedAt ?? .distantPast
            let end = w.endedAt ?? start.addingTimeInterval(3600)
            var extra: Activity?
            // Its own copy in Health, when that isn't strength training (an indoor cycle): one row, not two.
            if let id = w.healthKitWorkoutID, let i = others.firstIndex(where: { $0.healthID == id }) {
                extra = others.remove(at: i)
            } else if k != .gym, let i = others.firstIndex(where: { $0.kind == k && Activity.sameSession(start, end, $0.date, $0.end) }) {
                extra = others.remove(at: i)
            }
            list.append(.workout(w, k, extra))
        }
        list += others.map(Item.health)
        return list.filter { filter == nil || $0.filterLabel == filter }.sorted { $0.date > $1.date }
    }

    var body: some View {
        let items = self.items
        if items.isEmpty && ActivityLog.shared.rows.isEmpty {
            Text("Import your FitBod history in Settings.").foregroundStyle(.secondary)
        }
        ForEach(items) { item in
            switch item {
            case .workout(let w, _, let extra):
                NavigationLink(value: w) { WorkoutRow(workout: w, health: extra) }
                    // Not .onDelete or a .destructive swipe button: both remove the row from the list at once
                    // and expect the data to go with it, so a confirmation first leaves the list a row short
                    // and UICollectionView crashes ("invalid number of items"). A plain red button just asks,
                    // from the row itself so the question appears next to what it deletes.
                    .swipeActions(allowsFullSwipe: false) {
                        Button("Delete", systemImage: "trash") { deleting = w }.tint(.red)
                    }
                    .deleteConfirmation(Binding(get: { deleting === w ? w : nil }, set: { deleting = $0 }), fromList: true)
            case .health(let a):
                // A detail page too, so every row has the same chevron and the right edge lines up.
                NavigationLink(value: a) { HealthActivityRow(activity: a) }
            }
        }
    }
}

/// A run, walk or swim from Apple Health.
struct HealthActivityRow: View {
    let activity: Activity
    var body: some View {
        ActivityRowLayout(style: ActivityStyle(activity: activity), title: activity.title, date: activity.date,
                          detail: activity.metrics, effort: activity.effort, effortEstimated: activity.effortEstimated,
                          avgHR: activity.avgHR, calories: activity.calories, temperatureC: activity.temperatureC, weatherSymbol: nil)
    }
}

extension Activity {
    /// "9.9 km" for a run, walk or swim, else the activity's name.
    var title: String { km > 0 ? String(format: "%.1f km", km) : name }

    /// "65 min · light"
    var metrics: String {
        ([minutes > 0 ? "\(Int(minutes.rounded())) min" : nil, counts ? nil : "light"].compactMap { $0 }).joined(separator: " · ")
    }
}

/// One row of the recent list: type badge and tag, title, then date, time, calories and weather; effort and
/// average heart rate on the right, in a fixed-width column so rows line up.
struct ActivityRowLayout: View {
    let style: ActivityStyle
    let title: String
    let date: Date?
    var plannedFor: String? = nil
    var detail: String = ""
    let effort: Double?
    var effortEstimated = false
    let avgHR: Double?
    var calories: Double? = nil
    let temperatureC: Double?
    let weatherSymbol: String?
    var pr = false

    var body: some View {
        let _ = DayClock.shared.today   // redrawn when the day changes
        HStack(spacing: 10) {
            ActivityBadge(style: style)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(style.tag.uppercased()).font(.caption2.weight(.heavy)).foregroundStyle(style.colour).fixedSize()
                    Text(title).font(.body.weight(.semibold)).lineLimit(1)
                    if pr {
                        Image(systemName: "trophy.fill").font(.caption).foregroundStyle(.yellow)
                            .accessibilityLabel("Personal record")
                    }
                }
                HStack(spacing: 6) {
                    if let date {
                        // Today and Yesterday where they apply (James, 15 Dec).
                        Group {
                            if Calendar.current.isDateInToday(date) { Text("Today") }
                            else if Calendar.current.isDateInYesterday(date) { Text("Yesterday") }
                            else { Text(date, format: Date.FormatStyle.dateTime.weekday(.abbreviated).day().month().withYear(unlessThisYear: date)) }
                        }
                    } else if let plannedFor {
                        Text(plannedFor)
                    }
                    if !detail.isEmpty { Text("· " + detail) }
                    if let t = temperatureC {
                        HStack(spacing: 2) {
                            if let weatherSymbol { WeatherIcon(symbol: weatherSymbol) }
                            Text("\(Int(t.rounded()))°")
                        }
                        .fixedSize()
                    }
                }
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 4) {
                if let e = effort {
                    let n = Int(e.rounded())
                    Text("\(n)").font(.subheadline.weight(.bold).monospacedDigit())
                        .foregroundStyle(EffortScale.colour(n))
                        .frame(minWidth: 26, minHeight: 22)
                        .background(EffortScale.colour(n).opacity(effortEstimated ? 0.1 : 0.2), in: .rect(cornerRadius: 6))
                        .accessibilityLabel("Effort \(n), \(EffortScale.label(n))")
                }
                if let hr = avgHR {
                    // The average, then its zone in the zone colour (James, 12 Dec).
                    let zone = HeartZones.mine.zone(for: hr)
                    HStack(spacing: 4) {
                        HStack(spacing: 2) {
                            Image(systemName: "heart.fill").font(.caption2)
                            Text("\(Int(hr.rounded()))").font(.caption.monospacedDigit())
                        }
                        .foregroundStyle(.red)
                        Text("Z\(zone)").font(.caption2.weight(.heavy))
                            // Dark text on the light cyan and lime of zones 2 and 3, white on the rest.
                            .foregroundStyle(zone == 2 || zone == 3 ? Color.black.opacity(0.75) : .white)
                            .padding(.horizontal, 4).padding(.vertical, 1)
                            .background(HeartZones.colour(zone), in: .rect(cornerRadius: 4))
                    }
                    .fixedSize()
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Average heart rate \(Int(hr.rounded())), zone \(zone)")
                }
                if let kcal = calories {
                    HStack(spacing: 2) {
                        Image(systemName: "flame.fill").font(.caption2)
                        Text("\(Int(kcal.rounded()))").font(.caption.monospacedDigit())
                    }
                    .foregroundStyle(.orange)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(Int(kcal.rounded())) active calories")
                }
            }
            // As wide as its contents, right-aligned, so the title runs up to it (James, 12 Dec).
            .fixedSize()
            .layoutPriority(1)
        }
        .padding(.vertical, 2)
    }
}

/// A Health workout's page: its numbers and heart rate.
struct HealthActivityView: View {
    let activity: Activity
    @State private var details: HealthDetails?
    @Environment(\.modelContext) private var context
    @State private var madeWorkout = false
    @State private var swims = SwimStore.shared
    @State private var swimSheet: SwimSheet?

    var body: some View {
        let style = ActivityStyle(activity: activity)
        let swimLog = activity.kind == .swim ? swims.log(activity.healthID) : nil
        List {
            Section {
                HStack(spacing: 14) {
                    ActivityBadge(style: style, size: 56)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(style.tag.uppercased()).font(.caption.weight(.heavy)).foregroundStyle(style.colour)
                        Text(activity.title).font(.title3.bold())
                        Text(activity.date.formatted(date: .abbreviated, time: .shortened)).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }
            Section {
                stat("Duration", "clock", Fmt.minutes(activity.minutes * 60))
                if activity.km > 0 {
                    // A swim with a length split has its corrected distance; Health keeps the Watch's.
                    let km = swimLog.flatMap { $0.splits == nil ? nil : $0.total.distanceM / 1000 } ?? activity.km
                    stat("Distance", "point.topleft.down.to.point.bottomright.curvepath", String(format: "%.2f km", km))
                    if activity.kind == .run || activity.kind == .walk {
                        let pace = activity.minutes / activity.km
                        stat("Pace", "speedometer", String(format: "%d:%02d /km", Int(pace), Int((pace - pace.rounded(.down)) * 60)))
                    }
                }
                if let c = activity.calories { stat("Active calories", "flame.fill", "\(Int(c.rounded())) kcal") }
                // On foot, when Health has them (James, 19 Dec).
                if let n = details?.metrics?.steps { stat("Steps", "shoeprints.fill", n.formatted(.number.precision(.fractionLength(0)))) }
                if let t = activity.temperatureC {
                    stat("Weather", "thermometer.medium", WorkoutSummary.weatherText(temperatureC: t, humidity: activity.humidity, condition: activity.weatherCondition))
                    if let h = activity.humidity { stat("Sweatiness", "humidity", Comfort.short(temperatureC: t, humidity: h), detail: Comfort.detail(temperatureC: t, humidity: h)) }
                }
                // The muscles it works, as Recovery counts it: quads on a ride (James, 19 Dec).
                if let load = Recovery.load(for: activity), !load.isEmpty {
                    stat("Muscles", "figure.strengthtraining.traditional",
                         load.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key.displayName < $1.key.displayName }
                            .map(\.key.displayName).joined(separator: ", "))
                    MuscleLoadMap(load: load)
                }
                // Where it started, from its route (James, 16 Dec). Indoor and pool workouts have no route.
                if let c = details?.coordinate {
                    LabeledContent {
                        if let url = WorkoutPlace.mapsURL(latitude: c.latitude, longitude: c.longitude, name: details?.placeName) {
                            Link(details?.placeName ?? String(format: "%.4f, %.4f", c.latitude, c.longitude), destination: url)
                        }
                    } label: { Label("Location", systemImage: "mappin.and.ellipse") }
                }
            }
            Section("Heart rate") { HeartRateChart(start: activity.date, end: activity.end, swim: swimLog) }
            // The same effort row as a gym workout's, in the same place: below the heart rate (James, 16 and 18 Dec).
            if let e = activity.effort {
                let n = Int(e.rounded())
                Section {
                    EffortRow(score: n).listRowBackground(EffortScale.colour(n).opacity(0.15))
                } header: { Text("Effort") } footer: {
                    if activity.effortEstimated { Text("Estimated by Apple Watch.") }
                }
            }
            // A swim's pool and lengths after the heart rate and effort, as other summaries have their details (James, 18 Dec).
            if let swim = details?.swim { SwimSections(swim: swim, showsSets: swimLog == nil) }
            // Its sections from start to end, against the plan (James, 23 Dec).
            if let swimLog { SwimLogSections(log: swimLog, sheet: $swimSheet) }
            if activity.kind != .swim {
                RunSections(track: details?.track, metrics: details?.metrics ?? activity.measured, onFoot: activity.kind == .run || activity.kind == .walk)
            }
            // A Health session into the gym log (Claude, 20 Dec): one timed set of the matching exercise, so a
            // ride done on the gym's bike counts as gym work with its time, distance and heart rate.
            if activity.kind != .gym {
                Section {
                    Button(madeWorkout ? "Added to the gym log" : "Add to the gym log as a workout", systemImage: madeWorkout ? "checkmark" : "plus.circle") {
                        madeWorkout = HealthToWorkout.add(activity, context)
                    }
                    .disabled(madeWorkout)
                } footer: { Text("Makes a workout in the app from this session: one timed set with its time, distance and heart rate. Edit it there to add the level and cadence.") }
            }
        }
        .swimSheets($swimSheet, log: swimLog)
        .navigationTitle(activity.date.formatted(.dateTime.day().month().year()))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: activity.healthID) {
            if let id = activity.healthID { details = await HealthDetails.load(id) }
        }
    }

    private func stat(_ title: String, _ icon: String, _ value: String, detail: String? = nil) -> some View {
        InfoRow(title: title, icon: icon, value: value, detail: detail)
    }
}

/// A month of days: filled = gym, green = other active day, black ring = a light workout (doesn't count towards
/// the cycle), also around an active day that had one. Tap a day to
/// show only its workouts.
struct MonthCalendar: View {
    @Binding var month: Date
    @Binding var selected: Date?
    let marks: [Date: ActivityCalendar.Mark]
    /// Days with a workout that doesn't count towards the cycle, even if something else that day did.
    var light: Set<Date> = []
    /// A non-gym active day's type, so a run day is orange as runs are everywhere else.
    var styles: [Date: ActivityStyle] = [:]
    /// A light workout's type: its ring in that colour (James, 12 Dec: a walk's ring is yellow, golf's mint).
    var lightStyles: [Date: ActivityStyle] = [:]
    /// Planned days by day key: a dashed ring in the plan's colour on today and later days.
    var planned: [String: DayPlan] = [:]
    /// Past days set by hand, by day key: a rest or day off is shaded, as today's is.
    var edits: [String: DayPlan] = [:]
    private let cal = Calendar.current
    /// The month the pager shows: follows swipes, and is moved by the chevrons.
    @State private var visible: Date?
    /// Each month's grid height (4 to 6 rows), so the card's bottom edge moves to fit the month (James, 14 Dec).
    @State private var heights: [Date: CGFloat] = [:]

    /// Watched, so the highlight moves on with the day (James, 24 Dec).
    private var today: Date { DayClock.shared.today }

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Button { shift(-1) } label: { Image(systemName: "chevron.left") }
                Spacer()
                // Tap the month to come back to today (James, 23 Dec).
                Button { go(to: HistorySections.thisMonth) } label: {
                    Text(month, format: .dateTime.month(.wide).year()).font(.headline).foregroundStyle(Color.primary)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .contentShape(.rect)
                }
                .accessibilityHint("Goes back to this month")
                Spacer()
                Button { shift(1) } label: { Image(systemName: "chevron.right") }
            }
            .buttonStyle(.borderless)
            // The system's paging scroll view (James, 12 Dec: the hand-made drag sometimes grabbed a day instead
            // of swiping). It tells a tap on a day from a swipe, and slides the next month in with the finger.
            // The top stays put; the bottom edge slides up or down to the month's rows and legend (James, 14 Dec).
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 0) {
                    ForEach(months, id: \.self) { m in
                        grid(m).containerRelativeFrame(.horizontal)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heights[m] = $0 }
                    }
                }
                .scrollTargetLayout()
            }
            .frame(height: heights[month], alignment: .top)
            .clipped()
            .animation(.smooth(duration: 0.3), value: heights[month])
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $visible)
            .scrollIndicators(.hidden)
            .onAppear { visible = month }
            .onChange(of: visible) { _, v in
                guard let v, v != month else { return }
                month = v
                selected = nil
            }
            .onChange(of: month) { _, m in
                if visible != m { withAnimation(.smooth(duration: 0.3)) { visible = m } }
            }
            if hasLegend { legendRow.transition(.opacity) }
        }
        .animation(.smooth(duration: 0.3), value: hasLegend)
        .padding(.vertical, 4)
        .sensoryFeedback(.selection, trigger: month)
    }

    private var hasLegend: Bool {
        days(of: month).contains { marks[$0] != nil || light.contains($0) }
    }

    /// The types this month has: filled for active days (gym first), rings for light ones.
    private var legendRow: some View {
        let days = days(of: month)
        let active = Array(Set(days.compactMap { marks[$0] == .other ? styles[$0] ?? .other : nil })).sorted { $0.tag < $1.tag }
        let lights = Array(Set(days.compactMap { light.contains($0) ? lightStyles[$0] : nil })).sorted { $0.tag < $1.tag }
        let gym = days.contains { marks[$0] == .gym }
        // Nothing marked this month: the legend hides (James, 12 Dec), keeping its space so the card doesn't
        // change height as months slide past.
        return ViewThatFits {
            HStack(spacing: 10) { legendItems(gym: gym, active: active, lights: lights) }
            VStack(spacing: 4) {
                HStack(spacing: 10) { if gym { legend(Circle().fill(ActivityStyle.gym.colour), "Gym") }; ForEach(active, id: \.self) { legend(Circle().fill($0.colour), $0.tag) } }
                HStack(spacing: 10) { ForEach(lights, id: \.self) { legend(Circle().stroke($0.colour, lineWidth: 1.5), $0.tag) } }
            }
        }
        .font(.caption2).foregroundStyle(.secondary)
        .frame(minHeight: 14)
    }

    @ViewBuilder
    private func legendItems(gym: Bool, active: [ActivityStyle], lights: [ActivityStyle]) -> some View {
        if gym { legend(Circle().fill(ActivityStyle.gym.colour), "Gym") }
        ForEach(active, id: \.self) { legend(Circle().fill($0.colour), $0.tag) }
        ForEach(lights, id: \.self) { legend(Circle().stroke($0.colour, lineWidth: 1.5), $0.tag) }
    }

    @ViewBuilder
    private func dayCell(_ day: Date) -> some View {
        let isSelected = selected.map { cal.isDate($0, inSameDayAs: day) } ?? false
        if isSelected {
            // Already selected: a second tap opens what to plan for it (James, 16 Dec), or on a past day what he
            // did (James, 23 Dec).
            Menu {
                DayPlanMenuItems(day: day)
                Divider()
                Button("Show all days", systemImage: "xmark") { selected = nil }
            } label: { dayLabel(day, isSelected: true) }
            .buttonStyle(.plain)
        } else {
            Button {
                selected = day
            } label: { dayLabel(day, isSelected: false) }
            .buttonStyle(.plain)
        }
    }

    /// A day of the month before or after, in this month's first or last week: greyed out; tap to go to its month
    /// (James, 23 Dec).
    private func neighbourCell(_ day: Date) -> some View {
        Button { go(to: cal.dateInterval(of: .month, for: day)!.start) } label: {
            dayLabel(day, isSelected: false).opacity(0.3).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(day.formatted(.dateTime.day().month(.wide)))
        .accessibilityHint("Goes to \(day.formatted(.dateTime.month(.wide)))")
    }

    private func dayLabel(_ day: Date, isSelected: Bool) -> some View {
        let mark = marks[day]
        return Group {
            Text("\(cal.component(.day, from: day))")
                .font(day == today ? .callout.monospacedDigit().weight(.heavy) : .callout.monospacedDigit())
                .frame(maxWidth: .infinity, minHeight: 32)
                .foregroundStyle(mark == .gym || mark == .other ? Color.white : day == today ? Color.accentColor : Color.primary)
                .background {
                    switch mark {
                    case .gym: Circle().fill(ActivityStyle.gym.colour)
                    case .other: Circle().fill((styles[day] ?? .other).colour)
                    case .notCounted: Circle().stroke(lightStyles[day]?.colour ?? Color.primary, lineWidth: 2)
                    case nil:
                        if let edit = edits[DayPlan.key(day)], edit.isRestLike, day < today {
                            Circle().fill(edit.style.colour.opacity(0.35))
                        } else if let plan = planned[DayPlan.key(day)], day >= today {
                            if plan.isRestLike && day == today {
                                // Today's rest is confirmed, not just planned: solid.
                                Circle().fill(plan.style.colour.opacity(0.35))
                            } else {
                                Circle().fill(plan.style.colour.opacity(0.15))
                                    .overlay(Circle().strokeBorder(plan.style.colour, style: StrokeStyle(lineWidth: 1.5, dash: [3, 2])))
                            }
                        }
                    }
                }
                .overlay {
                    // An active day that also had a light workout: a ring outside the filled circle.
                    if light.contains(day), mark == .gym || mark == .other {
                        Circle().stroke(lightStyles[day]?.colour ?? Color.primary, lineWidth: 2).padding(-3)
                    }
                }
                // Selection: a soft grey rounded square behind the day, so it never reads as the light-workout ring.
                // Today: the same square in the accent teal, stronger (James, 12 Dec: no outline), and stronger
                // still when it's also the selected day.
                .background {
                    if day == today {
                        RoundedRectangle(cornerRadius: 10).fill(Color.accentColor.opacity(isSelected ? 0.55 : 0.32))
                            .padding(.horizontal, 2).padding(.vertical, -3)
                    } else if isSelected {
                        RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.35)).padding(.horizontal, 2).padding(.vertical, -3)
                    }
                }
        }
    }

    private func legend(_ dot: some View, _ text: String) -> some View {
        HStack(spacing: 4) { dot.frame(width: 8, height: 8); Text(text) }
    }

    private var weekdays: [String] {
        let symbols = cal.veryShortStandaloneWeekdaySymbols
        return Array(symbols[(cal.firstWeekday - 1)...] + symbols[..<(cal.firstWeekday - 1)])
    }

    /// Each day of the month, at the start of the day.
    private func days(of month: Date) -> [Date] {
        cal.range(of: .day, in: .month, for: month)!.map { cal.date(byAdding: .day, value: $0 - 1, to: month)! }
    }

    /// The month's own rows as whole weeks: its first and last weeks filled out with the neighbouring months' days.
    private func cells(_ month: Date) -> [Date] {
        let count = days(of: month).count
        let lead = (cal.component(.weekday, from: month) - cal.firstWeekday + 7) % 7
        let trail = (7 - (lead + count) % 7) % 7
        return (-lead..<(count + trail)).map { cal.date(byAdding: .day, value: $0, to: month)! }
    }

    /// One month's days, for its own month so the one sliding out keeps its days.
    private func grid(_ month: Date) -> some View {
        let cells = cells(month)
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 6) {
            ForEach(weekdays.indices, id: \.self) { i in
                Text(weekdays[i]).font(.caption2).foregroundStyle(.secondary)
            }
            ForEach(cells.indices, id: \.self) { i in
                if cal.isDate(cells[i], equalTo: month, toGranularity: .month) { dayCell(cells[i]) } else { neighbourCell(cells[i]) }
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// Slides the strip one month over, then makes that month the middle one without moving anything on screen.
    private func shift(_ months: Int) {
        go(to: cal.date(byAdding: .month, value: months, to: month)!)
    }

    /// Shows another month with nothing selected; the pager slides to it. Not past the last month it has.
    private func go(to target: Date) {
        selected = nil
        if let last = months.last, target <= last { month = target }
    }

    /// Every month from the first with a workout (or two years back) to a year ahead, for the pager.
    private var months: [Date] {
        let thisMonth = cal.dateInterval(of: .month, for: .now)!.start
        let first = marks.keys.min().flatMap { cal.dateInterval(of: .month, for: $0)?.start }
            ?? cal.date(byAdding: .year, value: -2, to: thisMonth)!
        let start = min(first, cal.dateInterval(of: .month, for: month)?.start ?? month)
        var out: [Date] = []
        var m = start
        let end = cal.date(byAdding: .month, value: 12, to: thisMonth)!
        while m <= end { out.append(m); m = cal.date(byAdding: .month, value: 1, to: m)! }
        return out
    }
}

struct WorkoutDetailView: View {
    let workout: Workout
    var startEditing = false
    /// Straight after End: a Done button back to Home.
    var showsDone = false
    @Environment(\.dismiss) private var dismiss
    @State private var deleting: Workout?
    @State private var editing = false
    /// Worked out off the main thread: walking every earlier use of each exercise took 150 ms on the phone.
    @State private var summary: WorkoutSummary?
    @Environment(\.modelContext) private var context

    /// The Apple Health session this workout was made from with "Add to the gym log as a workout", if any.
    private var healthSession: Activity? {
        guard let id = workout.healthSessionID else { return nil }
        return ActivityLog.shared.health.first { $0.healthID == id }
    }

    var body: some View {
        Group {
            if editing { WorkoutEditForm(workout: workout) } else { details }
        }
        .task(id: editing) {
            guard !editing else { return }
            try? context.save()   // the background context reads what's saved
            let id = workout.persistentModelID
            summary = try? await Background.run(context.container) { ($0.model(for: id) as? Workout)?.summary }
        }
        .onAppear { if startEditing { editing = true } }
        .navigationTitle(workout.displayDate.map { $0.formatted(.dateTime.day().month().year()) } ?? workout.name)
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(showsDone && !editing)
        .toolbar {
            if showsDone && !editing {
                ToolbarItem(placement: .topBarLeading) { Button("Done") { dismiss() }.bold().buttonStyle(.borderedProminent).tint(.accentColor) }
            }
            ToolbarItem(placement: .primaryAction) { Button(editing ? "Done" : "Edit") { editing.toggle() } }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Delete workout", systemImage: "trash", role: .destructive) { deleting = workout }
                } label: { Image(systemName: "ellipsis") }
                    // Attached to the menu, so the question opens from it rather than at the foot of the screen.
                    .deleteConfirmation($deleting) { dismiss() }
            }
        }
    }

    private var details: some View {
        let entries = workout.orderedBlocks.flatMap(\.orderedExercises)
        // The summary's exercises are in the same order as the entries: match them up for each "vs last" line.
        let lines = Dictionary(zip(entries.map(\.persistentModelID), summary?.exercises ?? []), uniquingKeysWith: { a, _ in a })
        return List {
            if workout.status == .completed {
                SummarySections(workout: workout, summary: summary) { blocks(lines) }
            } else {
                blocks(lines)
            }
        }
        .listSectionSpacing(10)
    }

    @ViewBuilder
    private func blocks(_ lines: [PersistentIdentifier: WorkoutSummary.Exercise]) -> some View {
        // Each exercise its own card with a small gap; a superset or circuit shares one card (James, 11 Dec).
        // A finished workout reads as a summary: no plan cues or "vs last" lines, a time for each card.
        let finished = workout.status == .completed
        let blocks = workout.orderedBlocks
        let times = finished ? BlockTimes.durations(blocks, start: workout.startedAt) : [:]
        // Ramps done inside a superset show in its card, under their exercise (James, 14 Dec), as in the workout.
        let ramps = workout.carriedRamps
        let records = finished ? (summary?.records ?? []) : []
        // A finished workout's warm-ups (cards with no working sets, in a row) share one card, as a superset does
        // (James, 20 Dec).
        let cards = Self.cards(blocks.filter { !ramps.hidden.contains($0.persistentModelID) }, warmUpsTogether: finished)
        ForEach(Array(cards.enumerated()), id: \.element[0].persistentModelID) { i, card in
            let warmUps = card.count > 1
            let grouped = warmUps || card[0].orderedExercises.count > 1
            Section {
              ForEach(card) { block in
                // A superset's time sits in its heading (James, 15 Dec); a single exercise's on its own line.
                let firstID = grouped ? nil : block.orderedExercises.first?.persistentModelID
                ForEach(block.orderedExercises) { entry in
                    // Two columns (James, 16 Dec): icon and set letters centred in a narrow gutter; the name, sets,
                    // RIR and notes all start on one line beside it.
                    // A workout made from a Health session: tap the exercise for the session's own stats (James, 20 Dec).
                    HealthSessionLink(session: healthSession) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: Self.gap) {
                            ExerciseIcon(exercise: entry.exercise, name: entry.exerciseName, box: Self.gutter)
                                .frame(width: Self.gutter)
                            Text(entry.exerciseName).font(.headline)
                            if entry.persistentModelID == firstID, let t = times[block.persistentModelID] {
                                Spacer()
                                Text(Fmt.minutes(t)).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                            }
                        }
                        ForEach((ramps.extra[entry.persistentModelID] ?? []) + entry.orderedSets) { set in
                            HStack(spacing: Self.gap) {
                                Text(set.marker).font(.caption.bold()).frame(width: Self.gutter)
                                Text(set.summary.isEmpty ? "–" : set.summary)
                                if Self.isRecord(set, entry.exerciseName, records) {
                                    Image(systemName: "trophy.fill").font(.caption).foregroundStyle(.orange)
                                        .accessibilityLabel("Personal record")
                                }
                                if !finished, let note = set.note { Text(note).font(.caption).foregroundStyle(.secondary) }
                                if let avg = set.avgHR {
                                    Spacer()
                                    Text("♥ \(Int(avg))" + (set.maxHR.map { "/\(Int($0))" } ?? "")).font(.caption.monospacedDigit()).foregroundStyle(.red)
                                }
                            }
                            // Ramps and warm-ups in a lower contrast, so the working sets stand out (James, 14 Dec);
                            // a size smaller too (James, 24 Dec).
                            .font(set.kind == .working ? .body : .subheadline)
                            .foregroundStyle(set.statusRaw == SetStatus.skipped.rawValue ? AnyShapeStyle(.tertiary)
                                             : set.kind == .working ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                        }
                        // The RIR and quick notes given for it (James, 15 Dec).
                        if finished {
                            let rir = [entry.effortRPE.map { "RIR \(Int(10 - $0))" + (entry.logsEachSide ? " L" : "") },
                                       entry.effortRPERight.map { "RIR \(Int(10 - $0)) R" }].compactMap { $0 }
                            let tags = entry.feedbackTags
                            if !rir.isEmpty || !tags.isEmpty {
                                Text((rir + tags).joined(separator: " · ")).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                                    .padding(.leading, Self.gutter + Self.gap)
                            }
                        }
                        // The exercise's own notes under it (James, 20 Dec), rather than in a section of their own.
                        if finished, let note = entry.notes, !note.isEmpty {
                            Text(note).font(.subheadline).foregroundStyle(.secondary)
                                .padding(.leading, Self.gutter + Self.gap)
                        }
                        if !finished, let e = lines[entry.persistentModelID], let vs = WorkoutSummary.versusLast(e) {
                            Text(vs).font(.caption).foregroundStyle(.secondary).padding(.leading, Self.gutter + Self.gap)
                        }
                    }
                    }
                }
              }
            } header: {
                if grouped {
                    let t = card.compactMap { times[$0.persistentModelID] }
                    HStack {
                        Text(warmUps ? "Warm-up • \(card.count) exercises" : card[0].heading)
                        Spacer()
                        // The same style as a single exercise's time (James, 20 Dec).
                        if !t.isEmpty {
                            Text(Fmt.minutes(t.reduce(0, +))).font(.subheadline.monospacedDigit()).fontWeight(.regular)
                                .foregroundStyle(.secondary)
                        }
                    }
                } else if i == 0 && finished { Text("Exercises") }
            }
        }
    }

    /// The summary's cards: one per block, except that warm-up blocks in a row (one exercise, no working sets)
    /// share a card when the workout is finished.
    static func cards(_ blocks: [WorkoutBlock], warmUpsTogether: Bool) -> [[WorkoutBlock]] {
        func isWarmUp(_ b: WorkoutBlock) -> Bool {
            let entries = b.orderedExercises
            let sets = entries.flatMap(\.orderedSets)
            return entries.count == 1 && !sets.isEmpty && !sets.contains { $0.kind == .working }
        }
        var out: [[WorkoutBlock]] = []
        for b in blocks {
            if warmUpsTogether, isWarmUp(b), let last = out.last?.last, isWarmUp(last) { out[out.count - 1].append(b) }
            else { out.append([b]) }
        }
        return out
    }

    /// The summary's left column (icon, set letters) and the gap to the text column.
    static let gutter: CGFloat = 24
    static let gap: CGFloat = 10

    /// The set that set a record this workout: the heaviest load, or the most reps at a load.
    static func isRecord(_ set: WorkoutSet, _ name: String, _ records: [WorkoutSummary.Record]) -> Bool {
        guard set.kind == .working, set.statusRaw == SetStatus.completed.rawValue else { return false }
        return records.contains { r in
            switch r {
            case let .heaviest(e, kg, _): e == name && set.weightKg == kg
            case let .mostReps(e, reps, kg, _): e == name && set.reps == reps && (set.weightKg ?? 0) == (kg ?? 0)
            }
        }
    }

}

/// When each block of a finished workout ran: from its first set's start (or the previous block's last logged set,
/// or the workout's start) to its last logged set. Blocks with nothing logged, such as FitBod imports, get none.
enum BlockTimes {
    struct Mark: Identifiable {
        var id: UUID
        var time: Date
        var ramp: Bool
        /// "Ramp 1", "Set 2"
        var label: String
        /// When a timed set's countdown began, so the chart can show the timer (James, 15 Dec).
        var timerStart: Date? = nil
    }

    struct Span: Identifiable {
        var id: PersistentIdentifier
        var name: String
        var start: Date
        var end: Date
        var colour: Color
        /// When each set was logged (James, 12 Dec: show ramps and sets on the heart-rate timeline).
        var marks: [Mark] = []
        /// The exercises, first first, for their icons along the chart (James, 18 Dec).
        var exercises: [WorkoutExercise] = []
    }

    /// Ramps count as part of their exercise: a block runs from its first set's start (a ramp logged without a
    /// start time begins where the previous block ended) to its last logged set.
    @MainActor static func spans(_ blocks: [WorkoutBlock], start: Date?) -> [Span] {
        var out: [Span] = []
        var previousEnd = start
        for b in blocks {
            let entries = b.orderedExercises
            let sets = entries.flatMap(\.orderedSets).filter { $0.statusRaw == SetStatus.completed.rawValue && $0.loggedAt != nil }
                .sorted { $0.loggedAt! < $1.loggedAt! }
            guard let first = sets.first, let end = sets.last?.loggedAt else { continue }
            // Some first sets carry a start time later than their own log time (seen on 11 Dec ramps); those
            // begin where the previous block ended too.
            let started = first.startedAt.flatMap { $0 < first.loggedAt! ? $0 : nil }
            let from = started ?? previousEnd ?? first.loggedAt!
            if end > from {
                var ramps = 0, working = 0
                let marks = sets.map { s -> Mark in
                    let ramp = s.kindRaw == SetType.ramp.rawValue || s.kindRaw == SetType.warmup.rawValue
                    if ramp { ramps += 1 } else { working += 1 }
                    let who = entries.count > 1 ? (s.workoutExercise?.exerciseName ?? "") + " · " : ""
                    let timer = (s.durationS ?? 0) > 0 ? s.loggedAt!.addingTimeInterval(-s.durationS!) : nil
                    return Mark(id: s.uid, time: s.loggedAt!, ramp: ramp, label: who + (s.isRide ? s.setLabel : ramp ? "Ramp \(ramps)" : "Set \(working)"),
                                timerStart: timer)
                }
                out.append(Span(id: b.persistentModelID, name: entries.map(\.exerciseName).joined(separator: " + "),
                                start: from, end: end, colour: entries.first?.exercise?.colour ?? .secondary, marks: marks,
                                exercises: entries))
            }
            previousEnd = end
        }
        return out
    }

    @MainActor static func durations(_ blocks: [WorkoutBlock], start: Date?) -> [PersistentIdentifier: Double] {
        Dictionary(spans(blocks, start: start).map { ($0.id, $0.end.timeIntervalSince($0.start)) }, uniquingKeysWith: { a, _ in a })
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
            Button(w.healthSessionID != nil ? "Remove from the gym log" : "Delete workout", role: .destructive) {
                workout = nil
                if fromList {
                    // Gone from the list at once, even if the delete waits for a sync to finish (James, 15 Dec).
                    PendingDeletes.shared.ids.insert(w.persistentModelID)
                    // Deleted and saved together, never while a background read is running (15 Dec crash).
                    Background.delete {
                        withAnimation { context.delete(w) }
                        try? context.save()
                    }
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(1))
                        Exporter.shared.schedule()
                        await ActivityLog.shared.refresh(context.container)
                    }
                } else {
                    done()
                    // Let the detail screen close before its workout disappears.
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(600))
                        Background.delete { try? GymStore(context).delete(w) }
                        Exporter.shared.schedule()
                        await ActivityLog.shared.refresh(context.container)
                    }
                }
            }
        } message: { w in
            if w.healthSessionID != nil {
                // Made from a Health session (James, 20 Dec): say plainly what goes and what stays.
                Text("Only the gym log's copy of \(w.title) is removed. The session itself stays in Apple Health and shows in History on its own again.")
            } else {
                Text("\(w.title), \(w.completedSets.count) sets. This can't be undone, and the exports will drop it too.")
            }
        }
    }
}

/// Workouts deleted but perhaps not yet saved (a delete waits for background reads): hidden from lists meanwhile.
@MainActor @Observable final class PendingDeletes {
    static let shared = PendingDeletes()
    var ids: Set<PersistentIdentifier> = []
}

/// Turns an Apple Health session into an app workout (Claude, 20 Dec).
extension Workout {
    /// The Health session's ID when this workout was made from it in the app (its ID is derived from the session's).
    var healthSessionID: UUID? {
        guard let id = healthKitWorkoutID, uid == StableID.make("health|\(id.uuidString)") else { return nil }
        return id
    }
}

/// Wraps an exercise row in a link to its Health session's own page, when there is one.
struct HealthSessionLink<Content: View>: View {
    let session: Activity?
    @ViewBuilder var content: Content

    var body: some View {
        if let session {
            NavigationLink { HealthActivityView(activity: session) } label: { content }
        } else {
            content
        }
    }
}

@MainActor enum HealthToWorkout {
    static func add(_ a: Activity, _ context: ModelContext) -> Bool {
        let store = GymStore(context)
        let library = (try? context.fetch(FetchDescriptor<Exercise>())) ?? []
        // The library's exercise for it: the same name ("Indoor Cycling", "Cycling"), else one containing it.
        let n = a.name.lowercased()
        let match = library.first { $0.name.lowercased() == n } ?? library.first { $0.name.lowercased().contains(n) || n.contains($0.name.lowercased()) }
        let name = match?.name ?? a.name
        let id = StableID.make("health|\(a.healthID?.uuidString ?? "\(a.date.timeIntervalSince1970)")")
        var set = SetRecord(id: StableID.make("health-set|\(id.uuidString)"), roundNo: 1, kind: .working, status: .completed,
                            durationS: (a.minutes * 60).rounded(), distanceM: a.km > 0 ? a.km * 1000 : nil)
        set.avgHR = a.avgHR; set.maxHR = a.maxHR; set.loggedAt = a.end
        var r = WorkoutRecord(id: id, name: name, status: .completed, source: .app, startedAt: a.date,
                              blocks: [BlockRecord(kind: .single, rounds: 1, exercises: [ExerciseEntry(exercise: name, weightMode: nil, sideMode: nil, sets: [set])])])
        r.endedAt = a.end
        r.sessionRPE = a.effort
        r.healthKitWorkoutID = a.healthID
        guard (try? store.upsert([r])) != nil else { return false }
        Exporter.shared.schedule()
        Task { await CloudSync.shared.syncNow() }
        return true
    }
}
