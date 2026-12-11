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
    @State private var exporter = Exporter.shared

    var body: some View {
        Section {
            MonthCalendar(month: $month, selected: $selectedDay, marks: activity.marks, light: activity.lightDays)
        } header: {
            Text("History")
        }
        let total = activity.rows.count
        Section {
            WorkoutListRows(range: range, health: activity.health, deleting: $deleting)
            if selectedDay == nil && showingThisMonth {
                // The last two weeks; more a fortnight at a time (James, 11 Dec).
                Button { withAnimation { recentDays += 14 } } label: {
                    Label("Show more", systemImage: "chevron.down").frame(maxWidth: .infinity)
                }
            }
        } header: {
            Text(selectedDay.map { $0.formatted(.dateTime.weekday(.wide).day().month()) }
                 ?? (showingThisMonth ? "Recent" : month.formatted(.dateTime.month(.wide).year())))
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if selectedDay != nil || !showingThisMonth {
                    Button("Show recent workouts") { selectedDay = nil; month = Self.thisMonth }.font(.footnote)
                }
                if !exporter.problems.isEmpty {
                    Label("An export didn't go through. See the Data tab.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange)
                } else if let last = exporter.lastExport, total > 0 {
                    Text("\(total) workouts · exported \(last.formatted(.relative(presentation: .named))).")
                }
            }
        }
        .task { await activity.refresh(context.container) }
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
/// swims for the same days sit in among them (James, 11 Dec).
private struct WorkoutListRows: View {
    @Query private var workouts: [Workout]
    let health: [Activity]
    let range: DateInterval
    @Binding var deleting: Workout?

    init(range: DateInterval, health: [Activity], deleting: Binding<Workout?>) {
        let done = WorkoutStatus.completed.rawValue
        let start = range.start, end = range.end
        let predicate = #Predicate<Workout> { $0.statusRaw == done && $0.startedAt != nil && $0.startedAt! >= start && $0.startedAt! < end }
        _workouts = Query(FetchDescriptor(predicate: predicate, sortBy: [SortDescriptor(\Workout.startedAt, order: .reverse)]))
        self.health = health
        self.range = range
        _deleting = deleting
    }

    private enum Item: Identifiable {
        case workout(Workout)
        case health(Int, Activity)
        var id: String {
            switch self {
            case .workout(let w): "w\(w.uid)"
            case .health(let i, let a): "h\(i)-\(a.date.timeIntervalSince1970)"
            }
        }
        var date: Date {
            switch self {
            case .workout(let w): w.startedAt ?? .distantPast
            case .health(_, let a): a.date
            }
        }
    }

    var body: some View {
        let others = health.enumerated().filter { range.contains($0.element.date) }.map { Item.health($0.offset, $0.element) }
        let items = (workouts.map(Item.workout) + others).sorted { $0.date > $1.date }
        if items.isEmpty {
            Text(ActivityLog.shared.rows.isEmpty ? "Import your FitBod history from the Data tab." : "Nothing in these days.")
                .foregroundStyle(.secondary)
        }
        ForEach(items) { item in
            switch item {
            case .workout(let w):
                NavigationLink(value: w) { WorkoutRow(workout: w) }
                    // Not .onDelete or a .destructive swipe button: both remove the row from the list at once
                    // and expect the data to go with it, so a confirmation first leaves the list a row short
                    // and UICollectionView crashes ("invalid number of items"). A plain red button just asks,
                    // from the row itself so the question appears next to what it deletes.
                    .swipeActions(allowsFullSwipe: false) {
                        Button("Delete", systemImage: "trash") { deleting = w }.tint(.red)
                    }
                    .deleteConfirmation(Binding(get: { deleting === w ? w : nil }, set: { deleting = $0 }), fromList: true)
            case .health(_, let a):
                HealthActivityRow(activity: a)
            }
        }
    }
}

/// A run, walk or swim from Apple Health: read only, so no detail page.
struct HealthActivityRow: View {
    let activity: Activity
    var body: some View {
        let style = ActivityStyle(kind: activity.kind, name: activity.name)
        ActivityRowLayout(style: style, title: activity.name, date: activity.date,
                          detail: ([activity.minutes > 0 ? "\(Int(activity.minutes.rounded())) min" : nil,
                                    activity.km > 0 ? String(format: "%.1f km", activity.km) : nil].compactMap { $0 }
                                   + (activity.counts ? [] : ["light"])).joined(separator: " · "),
                          effort: activity.effort, effortEstimated: activity.effortEstimated, avgHR: activity.avgHR,
                          temperatureC: activity.temperatureC, weatherSymbol: nil)
    }
}

/// One row of the recent list: type badge, title and tag, then date, effort, average heart rate and weather.
struct ActivityRowLayout: View {
    let style: ActivityStyle
    let title: String
    let date: Date?
    var plannedFor: String? = nil
    var detail: String = ""
    let effort: Double?
    var effortEstimated = false
    let avgHR: Double?
    let temperatureC: Double?
    let weatherSymbol: String?

    var body: some View {
        HStack(spacing: 12) {
            ActivityBadge(style: style)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(title).font(.body.weight(.semibold)).lineLimit(1)
                    Text(style.tag.uppercased()).font(.caption2.weight(.bold)).foregroundStyle(style.colour)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(style.colour.opacity(0.15), in: .capsule)
                }
                HStack(spacing: 8) {
                    if let date {
                        Text(date, format: .dateTime.weekday(.abbreviated).day().month())
                    } else if let plannedFor {
                        Text(plannedFor)
                    }
                    if !detail.isEmpty { Text(detail) }
                    if let t = temperatureC {
                        HStack(spacing: 2) {
                            if let weatherSymbol { WeatherIcon(symbol: weatherSymbol) }
                            Text("\(Int(t.rounded()))°")
                        }
                    }
                }
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 3) {
                if let e = effort {
                    let n = Int(e.rounded())
                    Text("\(n)").font(.subheadline.weight(.bold).monospacedDigit())
                        .foregroundStyle(EffortScale.colour(n))
                        .frame(minWidth: 24, minHeight: 22)
                        .background(EffortScale.colour(n).opacity(effortEstimated ? 0.1 : 0.2), in: .rect(cornerRadius: 6))
                        .accessibilityLabel("Effort \(n), \(EffortScale.label(n))")
                }
                if let hr = avgHR {
                    Label("\(Int(hr.rounded()))", systemImage: "heart.fill").labelStyle(.titleAndIcon)
                        .font(.caption.monospacedDigit()).foregroundStyle(.red)
                        .accessibilityLabel("Average heart rate \(Int(hr.rounded()))")
                }
            }
        }
        .padding(.vertical, 2)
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
    private let cal = Calendar.current

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Button { shift(-1) } label: { Image(systemName: "chevron.left") }
                Spacer()
                Text(month, format: .dateTime.month(.wide).year()).font(.headline)
                Spacer()
                Button { shift(1) } label: { Image(systemName: "chevron.right") }
            }
            .buttonStyle(.borderless)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 6) {
                ForEach(weekdays.indices, id: \.self) { i in
                    Text(weekdays[i]).font(.caption2).foregroundStyle(.secondary)
                }
                ForEach(cells.indices, id: \.self) { i in
                    if let day = cells[i] { dayCell(day) } else { Color.clear.frame(height: 32) }
                }
            }
            HStack(spacing: 12) {
                legend(Circle().fill(.tint), "Gym")
                legend(Circle().fill(.green), "Other active")
                legend(Circle().stroke(Color.primary, lineWidth: 1.5), "Light workout")
            }
            .font(.caption2).foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }

    private func dayCell(_ day: Date) -> some View {
        let mark = marks[day]
        let isSelected = selected.map { cal.isDate($0, inSameDayAs: day) } ?? false
        return Button {
            selected = isSelected ? nil : day
        } label: {
            Text("\(cal.component(.day, from: day))")
                .font(.callout.monospacedDigit())
                .frame(maxWidth: .infinity, minHeight: 32)
                .foregroundStyle(mark == .gym || mark == .other ? Color.white : cal.isDateInToday(day) ? Color.accentColor : Color.primary)
                .background {
                    switch mark {
                    case .gym: Circle().fill(.tint)
                    case .other: Circle().fill(.green)
                    case .notCounted: Circle().stroke(Color.primary, lineWidth: 1.5)
                    case nil: EmptyView()
                    }
                }
                .overlay {
                    // An active day that also had a light workout: a ring outside the filled circle.
                    if light.contains(day), mark == .gym || mark == .other {
                        Circle().stroke(Color.primary, lineWidth: 1.5).padding(-3)
                    }
                }
                // Selection: a soft rounded square behind the day, so it never reads as the light-workout ring.
                .background { if isSelected { RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.35)).padding(.horizontal, 2).padding(.vertical, -3) } }
        }
        .buttonStyle(.plain)
        .disabled(mark == nil)
    }

    private func legend(_ dot: some View, _ text: String) -> some View {
        HStack(spacing: 4) { dot.frame(width: 8, height: 8); Text(text) }
    }

    private var weekdays: [String] {
        let symbols = cal.veryShortStandaloneWeekdaySymbols
        return Array(symbols[(cal.firstWeekday - 1)...] + symbols[..<(cal.firstWeekday - 1)])
    }

    /// Leading blanks, then each day of the month at the start of the day.
    private var cells: [Date?] {
        let range = cal.range(of: .day, in: .month, for: month)!
        let lead = (cal.component(.weekday, from: month) - cal.firstWeekday + 7) % 7
        return Array(repeating: nil, count: lead) + range.map { cal.date(byAdding: .day, value: $0 - 1, to: month)! }
    }

    private func shift(_ months: Int) {
        month = cal.date(byAdding: .month, value: months, to: month)!
        selected = nil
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
                ToolbarItem(placement: .topBarLeading) { Button("Done") { dismiss() }.bold() }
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
        ForEach(Array(blocks.enumerated()), id: \.element.persistentModelID) { i, block in
            Section {
                // A superset needs no heading: its exercises share the card (James, 11 Dec). Its time sits on the first.
                let firstID = block.orderedExercises.first?.persistentModelID
                ForEach(block.orderedExercises) { entry in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            ExerciseIcon(exercise: entry.exercise, name: entry.exerciseName, size: .body)
                            Text(entry.exerciseName).font(.headline)
                            if entry.persistentModelID == firstID, let t = times[block.persistentModelID] {
                                Spacer()
                                Text(Fmt.minutes(t)).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                            }
                        }
                        ForEach(entry.orderedSets) { set in
                            HStack {
                                Text(set.marker).font(.caption.bold()).frame(width: 16)
                                Text(set.summary.isEmpty ? "–" : set.summary)
                                if !finished, let note = set.note { Text(note).font(.caption).foregroundStyle(.secondary) }
                                if let avg = set.avgHR {
                                    Spacer()
                                    Text("♥ \(Int(avg))" + (set.maxHR.map { "/\(Int($0))" } ?? "")).font(.caption.monospacedDigit()).foregroundStyle(.red)
                                }
                            }
                            .foregroundStyle(set.statusRaw == SetStatus.skipped.rawValue ? .secondary : .primary)
                        }
                        if !finished, let e = lines[entry.persistentModelID], let vs = WorkoutSummary.versusLast(e) {
                            Text(vs).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                if i == 0 && finished { Text("Exercises") }
            }
        }
    }

}

/// When each block of a finished workout ran: from its first set's start (or the previous block's last logged set,
/// or the workout's start) to its last logged set. Blocks with nothing logged, such as FitBod imports, get none.
enum BlockTimes {
    struct Span: Identifiable {
        var id: PersistentIdentifier
        var name: String
        var start: Date
        var end: Date
        var colour: Color
    }

    @MainActor static func spans(_ blocks: [WorkoutBlock], start: Date?) -> [Span] {
        var out: [Span] = []
        var previousEnd = start
        for b in blocks {
            let sets = b.orderedExercises.flatMap(\.orderedSets).filter { $0.statusRaw == SetStatus.completed.rawValue }
            guard let end = sets.compactMap(\.loggedAt).max() else { continue }
            if let from = sets.compactMap(\.startedAt).min() ?? previousEnd, end > from {
                let entries = b.orderedExercises
                out.append(Span(id: b.persistentModelID, name: entries.map(\.exerciseName).joined(separator: " + "),
                                start: from, end: end, colour: entries.first?.exercise?.muscleGroup.colour ?? .secondary))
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
            Button("Delete workout", role: .destructive) {
                workout = nil
                if fromList {
                    // As in Apple's SwiftData template: delete in an animation, and save a moment later, so the
                    // list sees one change rather than two overlapping updates.
                    withAnimation { context.delete(w) }
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(1))
                        try? context.save()
                        Exporter.shared.schedule()
                        await ActivityLog.shared.refresh(context.container)
                    }
                } else {
                    done()
                    // Let the detail screen close before its workout disappears.
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(600))
                        try? GymStore(context).delete(w)
                        Exporter.shared.schedule()
                        await ActivityLog.shared.refresh(context.container)
                    }
                }
            }
        } message: { w in
            Text("\(w.title), \(w.completedSets.count) sets. This can't be undone, and the exports will drop it too.")
        }
    }
}
