import SwiftUI
import SwiftData
import GymCore
import GymStore

struct HistoryView: View {
    @Environment(\.modelContext) private var context
    @State private var deleting: Workout?
    @State private var path = NavigationPath()
    @State private var added: UUID?
    @State private var activity = ActivityLog.shared
    @State private var month = HistoryView.thisMonth
    @State private var selectedDay: Date?
    @Query(filter: #Predicate<Workout> { $0.statusRaw == "completed" }, sort: [SortDescriptor(\Workout.startedAt, order: .reverse)])
    private var workouts: [Workout]

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    MonthCalendar(month: $month, selected: $selectedDay, marks: activity.marks)
                } footer: {
                    if selectedDay == nil && !showingThisMonth {
                        Button("Show all workouts") { month = Self.thisMonth }.font(.footnote)
                    }
                    if let day = selectedDay {
                        let others = activity.health.filter { Calendar.current.isDate($0.date, inSameDayAs: day) }
                        VStack(alignment: .leading) {
                            ForEach(others.indices, id: \.self) { i in
                                Text(others[i].name + " · \(Int(others[i].minutes.rounded())) min"
                                     + (others[i].km > 0 ? " · " + String(format: "%.1f km", others[i].km) : "")
                                     + (others[i].counts ? "" : " (doesn't count)"))
                            }
                            Button("Show all workouts") { selectedDay = nil; month = Self.thisMonth }.font(.footnote)
                        }
                    }
                }
                ForEach(shown) { w in
                    NavigationLink(value: w) { WorkoutRow(workout: w) }
                        // Not .onDelete or a .destructive swipe button: both remove the row from the list at once
                        // and expect the data to go with it, so a confirmation first leaves the list a row short
                        // and UICollectionView crashes ("invalid number of items"). A plain red button just asks.
                        .swipeActions(allowsFullSwipe: false) {
                            Button("Delete", systemImage: "trash") { deleting = w }.tint(.red)
                        }
                }
            }
            .deleteConfirmation($deleting, fromList: true)
            .overlay {
                if workouts.isEmpty { ContentUnavailableView("No workouts yet", systemImage: "calendar") }
            }
            .navigationTitle("History (\(workouts.count))")
            .toolbar {
                Button("Add a past workout", systemImage: "plus") {
                    let w = WorkoutEdit.newWorkout(context)
                    added = w.uid
                    path.append(w)
                }
            }
            .navigationDestination(for: Workout.self) { WorkoutDetailView(workout: $0, startEditing: $0.uid == added) }
            .task(id: workouts.count) { await activity.refresh(context.container) }
            .onChange(of: path.count) { _, count in
                // A past workout added and left without any exercises isn't kept.
                guard count == 0, let uid = added else { return }
                added = nil
                if let w = workouts.first(where: { $0.uid == uid }), (w.blocks ?? []).isEmpty {
                    withAnimation { context.delete(w) }
                    try? context.save()
                }
            }
        }
    }

    static var thisMonth: Date { Calendar.current.dateInterval(of: .month, for: .now)!.start }
    private var showingThisMonth: Bool { month == Self.thisMonth }

    /// The tapped day's workouts; else, when browsing an earlier month, that month's; else everything.
    private var shown: [Workout] {
        if let day = selectedDay {
            return workouts.filter { $0.startedAt.map { Calendar.current.isDate($0, inSameDayAs: day) } ?? false }
        }
        if showingThisMonth { return workouts }
        return workouts.filter { $0.startedAt.map { Calendar.current.isDate($0, equalTo: month, toGranularity: .month) } ?? false }
    }
}

/// A month of days: filled = gym, green = other active day, ring = a workout that doesn't count. Tap a day to
/// show only its workouts.
struct MonthCalendar: View {
    @Binding var month: Date
    @Binding var selected: Date?
    let marks: [Date: ActivityCalendar.Mark]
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
                legend(Circle().stroke(.secondary), "Didn't count")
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
                    case .notCounted: Circle().stroke(.secondary)
                    case nil: EmptyView()
                    }
                }
                .overlay { if isSelected { Circle().stroke(.primary, lineWidth: 2) } }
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
    @Environment(\.dismiss) private var dismiss
    @State private var deleting: Workout?
    @State private var editing = false

    var body: some View {
        Group {
            if editing { WorkoutEditForm(workout: workout) } else { details }
        }
        .onAppear { if startEditing { editing = true } }
        .navigationTitle(workout.displayDate.map { $0.formatted(.dateTime.day().month().year()) } ?? workout.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button(editing ? "Done" : "Edit") { editing.toggle() }
            if !editing {
                NavigationLink { WorkoutSummaryView(workout: workout) } label: { Label("Summary", systemImage: "list.bullet.clipboard") }
            }
            Menu {
                Button("Delete workout", systemImage: "trash", role: .destructive) { deleting = workout }
            } label: { Image(systemName: "ellipsis") }
        }
        .deleteConfirmation($deleting) { dismiss() }
    }

    private var details: some View {
        List {
            ForEach(workout.orderedBlocks) { block in
                Section(block.kindRaw == BlockType.single.rawValue ? "" : "\(block.kindRaw.capitalized) · \(block.rounds) rounds") {
                    ForEach(block.orderedExercises) { entry in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                ExerciseIcon(exercise: entry.exercise, name: entry.exerciseName, size: .body)
                                Text(entry.exerciseName).font(.headline)
                            }
                            if let cue = entry.cue { Text(cue).font(.caption).foregroundStyle(.secondary) }
                            ForEach(entry.orderedSets) { set in
                                HStack {
                                    Text(set.marker).font(.caption.bold()).frame(width: 16)
                                    Text(set.summary)
                                    if let note = set.note { Text(note).font(.caption).foregroundStyle(.secondary) }
                                    if let avg = set.avgHR {
                                        Spacer()
                                        Text("♥ \(Int(avg))" + (set.maxHR.map { "/\(Int($0))" } ?? "")).font(.caption.monospacedDigit()).foregroundStyle(.red)
                                    }
                                }
                                .foregroundStyle(set.statusRaw == SetStatus.skipped.rawValue ? .secondary : .primary)
                            }
                        }
                    }
                }
            }
        }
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
                    }
                } else {
                    done()
                    // Let the detail screen close before its workout disappears.
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(600))
                        try? GymStore(context).delete(w)
                        Exporter.shared.schedule()
                    }
                }
            }
        } message: { w in
            Text("\(w.title), \(w.completedSets.count) sets. This can't be undone, and the exports will drop it too.")
        }
    }
}
