import GymCore
import GymStore
import SwiftData
import SwiftUI

/// When a plan is for, soonest first; undated plans come after dated ones and missed days last.
enum PlanDay: Comparable {
    case today, coming(String), undated, past(String)

    init(_ date: String?) {
        let today = DayPlan.key(.now)
        guard let date, !date.isEmpty else { self = .undated; return }
        self = date == today ? .today : date > today ? .coming(date) : .past(date)
    }

    /// The start of its day; nil for one without a date.
    var date: Date? {
        switch self {
        case .today: Calendar.current.startOfDay(for: .now)
        case .undated: nil
        case .coming(let s), .past(let s): DayPlan.date(fromKey: s)
        }
    }

    var label: String {
        switch self {
        case .today: return "Today"
        case .undated: return "Next"
        case .coming(let s), .past(let s):
            let parts = s.split(separator: "-").compactMap { Int($0) }
            let cal = Calendar.current
            guard parts.count == 3, let date = cal.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])) else { return s }
            return cal.isDateInTomorrow(date) ? "Tomorrow" : date.formatted(.dateTime.weekday(.wide).day().month())
        }
    }
}

/// Claude's note on a plan, kept by workout once the plan is opened here: the offer it came with is gone by then.
/// An entry (even an empty one) also says the plan came from Claude.
enum ClaudeNotes {
    private static let key = "plan.claudeNotes"
    static func note(for uid: UUID) -> String? { (UserDefaults.standard.dictionary(forKey: key) as? [String: String])?[uid.uuidString] }
    static func keep(_ note: String?, for uid: UUID) {
        var all = UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
        all[uid.uuidString] = note ?? ""
        UserDefaults.standard.set(all, forKey: key)
    }
}

/// The next workout at the top of Home, above the streak, in one card whether Claude's plan is untouched or has
/// been opened and changed (James, 18 Dec). Anything else planned is listed under it.
struct NextPlanSection: View {
    let planned: [Workout]
    var live: Workout?
    @State private var sync = CloudSync.shared
    @Environment(AppRouter.self) private var router
    @Environment(\.modelContext) private var context
    @Query private var library: [Exercise]

    /// The planned workout that comes first: on the same day, the one already opened here is the one being worked on.
    /// Nil when Claude's offer comes sooner.
    static func soonest(_ planned: [Workout], offer: SyncPlanOffer?) -> Workout? {
        let soonest = planned.min { PlanDay($0.plannedFor) < PlanDay($1.plannedFor) }
        return soonest.flatMap { w in offer.map { PlanDay(w.plannedFor) <= PlanDay($0.workoutDate) } ?? true ? w : nil }
    }

    /// The card's workout for the widget.
    @MainActor static func widget(_ context: ModelContext) -> WidgetSnapshot.NextWorkout? {
        let planned = (try? context.fetch(FetchDescriptor<Workout>(predicate: #Predicate { $0.statusRaw == "planned" }))) ?? []
        let offer = CloudSync.shared.nextPlan()
        let glance: PlanGlance, day: PlanDay, claude: Bool
        if let w = soonest(planned, offer: offer) {
            (glance, day, claude) = (PlanGlance(w), PlanDay(w.plannedFor), ClaudeNotes.note(for: w.uid) != nil)
        } else if let offer {
            let library = (try? context.fetch(FetchDescriptor<Exercise>())) ?? []
            (glance, day, claude) = (PlanGlance(offer, library: library), PlanDay(offer.workoutDate), true)
        } else { return nil }
        if case .past = day { return nil }
        return .init(name: glance.name, day: day.label, fromClaude: claude, minutes: glance.minutes,
                     exercises: glance.exercises, sets: glance.sets, names: glance.items.map(\.name), date: day.date)
    }

    var body: some View {
        let _ = DayClock.shared.today   // redrawn when the day changes
        let offer = sync.nextPlan()
        let mine = Self.soonest(planned, offer: offer)
        if let w = mine {
            let note = ClaudeNotes.note(for: w.uid)
            Section {
                PlanCard(summary: PlanGlance(w), note: note, canStart: live == nil,
                         view: { router.openWorkout = w.uid }, start: { start(w) })
                    .swipeActions { Button("Delete", systemImage: "trash", role: .destructive) { delete(w) } }
            } header: {
                HStack {
                    Text((note == nil ? "Planned · " : "From Claude · ") + PlanDay(w.plannedFor).label)
                    Spacer()
                    if let at = sync.updatedAt(w) {
                        Text("Updated \(at.formatted(date: Calendar.current.isDateInToday(at) ? .omitted : .abbreviated, time: .shortened))")
                            .textCase(nil)
                    }
                }
            }
        } else if let offer {
            Section {
                PlanCard(summary: PlanGlance(offer, library: library), note: offer.note, canStart: live == nil,
                         view: { router.pendingPlan = PendingPlan(text: offer.csv, cloudPlanID: offer.planId) },
                         start: { router.pendingPlan = PendingPlan(text: offer.csv, autoStart: true, cloudPlanID: offer.planId) })
            } header: {
                Text("From Claude · " + PlanDay(offer.workoutDate).label)
            }
        }
        let others = planned.filter { $0.uid != mine?.uid }.sorted { PlanDay($0.plannedFor) < PlanDay($1.plannedFor) }
        let waiting = mine == nil ? nil : offer
        if !others.isEmpty || waiting != nil {
            Section("Also planned") {
                if let waiting {
                    Button { router.pendingPlan = PendingPlan(text: waiting.csv, cloudPlanID: waiting.planId) } label: {
                        LabeledContent(waiting.name ?? "Next workout", value: "From Claude · " + PlanDay(waiting.workoutDate).label)
                    }
                }
                ForEach(others) { w in
                    NavigationLink(value: w) { WorkoutRow(workout: w) }
                }
                .onDelete { offsets in offsets.map { others[$0] }.forEach(delete) }
            }
        }
    }

    /// Straight in, unless the plan still has something to fix: then it opens there, as a new plan does.
    private func start(_ w: Workout) {
        if PlanLoader.issues(for: w.uid).allSatisfy({ $0.kind == .note }) { Session.start(w, context) }
        router.openWorkout = w.uid
    }

    private func delete(_ w: Workout) {
        Background.delete {
            context.delete(w)
            try? context.save()
        }
    }
}

/// What a planned workout amounts to: how long, and each exercise's working sets in order (James, 18 Dec: the
/// exercises, not the muscles). Warm-ups fold into one line and don't count as exercises, here and in the bar.
struct PlanGlance {
    struct Item: Identifiable {
        var id: Int
        var name: String
        var exercise: Exercise?
        /// "3 × 12 × 65 kg", "2 × 0:30 × 45 kg".
        var detail: String
        /// Items sharing a superset block share this.
        var superset: Int?
    }

    var name = "Next workout"
    var minutes: Int?
    var items: [Item] = []
    var warmUps = 0
    var sets = 0
    var exercises: Int { items.count }

    init(_ offer: SyncPlanOffer, library: [Exercise]) {
        if let n = offer.name { name = n }
        guard let plan = PlanParser.parse(offer.csv).plan else { return }
        var byName: [String: Exercise] = [:]
        for e in library { for n in e.aliases { byName[ExerciseLibrary.key(n)] = e } }
        for e in library { byName[ExerciseLibrary.key(e.name)] = e }
        name = plan.workoutName
        minutes = plan.estMinutes
        // Each exercise once per block, in the order it first appears.
        var seen: [(block: Int, key: String)] = [], warm = Set<String>()
        for r in plan.rows {
            let key = ExerciseLibrary.key(r.exercise)
            if r.setType == .warmup || r.setType == .mobility { warm.insert(key); continue }
            guard r.setType == .working, !seen.contains(where: { $0 == (r.block, key) }) else { continue }
            seen.append((r.block, key))
        }
        warmUps = warm.count
        for (i, s) in seen.enumerated() {
            let rows = plan.rows.filter { $0.block == s.block && ExerciseLibrary.key($0.exercise) == s.key && $0.setType == .working }
            let first = rows[0]
            sets += rows.count
            items.append(Item(id: i, name: first.exercise, exercise: byName[s.key],
                              detail: Self.detail(rows.map { ($0.targetReps?.max ?? $0.targetReps?.min, $0.targetWeightKg, $0.targetDurationS) }),
                              superset: first.blockType == .single ? nil : first.block))
        }
    }

    @MainActor init(_ workout: Workout) {
        name = workout.title
        minutes = Estimates.shared.minutesLeft(workout) ?? workout.estimatedMinutes   // the plan's own goes stale once edited
        warmUps = workout.orderedBlocks.flatMap(\.orderedExercises).filter(WorkoutEdit.isWarmUp).count
        for (bi, block) in workout.orderedBlocks.enumerated() {
            for e in workout.workingEntries.filter({ $0.block === block }) {
                let working = e.orderedSets.filter { $0.kind == .working }
                sets += working.count
                items.append(Item(id: items.count, name: e.exerciseName, exercise: e.exercise,
                                  detail: Self.detail(working.map { ($0.targetRepsMax ?? $0.targetRepsMin, $0.targetWeightKg, $0.targetDurationS) }),
                                  superset: block.orderedExercises.count > 1 ? bi : nil))
            }
        }
    }

    /// The sets as the workout page writes them: "3 × 12 × 65 kg", or "2 × 12 · 1 × 10" when they differ.
    static func detail(_ sets: [(reps: Int?, kg: Double?, secs: Double?)]) -> String {
        var runs: [(text: String, count: Int)] = []
        for s in sets {
            var what = ""
            if let secs = s.secs, secs > 0 { what = Fmt.duration(secs) } else if let reps = s.reps { what = (s.kg ?? 0) > 0 ? "\(reps)" : "\(reps) reps" }
            if let kg = s.kg, kg > 0 { what += (what.isEmpty ? "" : " × ") + Fmt.kg(kg) }
            if what.isEmpty { what = "set" }
            if runs.last?.text == what { runs[runs.count - 1].count += 1 } else { runs.append((what, 1)) }
        }
        return runs.map { $0.count > 1 ? "\($0.count) × \($0.text)" : $0.text }.joined(separator: " · ")
    }
}

extension Workout {
    /// The exercises that make the workout: ones with working sets, warm-ups and stretches left out. Counted the
    /// same on Home's card and in the planned bar (James, 18 Dec: one said 6, the other 13).
    @MainActor var workingEntries: [WorkoutExercise] {
        orderedBlocks.flatMap(\.orderedExercises).filter { e in !WorkoutEdit.isWarmUp(e) && e.orderedSets.contains { $0.kind == .working } }
    }
}

/// The plan at a glance (James, 18 Dec): the exercises themselves are under View.
struct PlanCard: View {
    let summary: PlanGlance
    var note: String?
    var canStart = true
    let view: () -> Void
    let start: () -> Void
    @State private var showingNote = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(summary.name).font(.title2.bold())
            // Three tiles across the whole card (James, 18 Dec: the right side was empty).
            HStack(spacing: 8) {
                if let m = summary.minutes { stat("\(m)", "min") }
                stat("\(summary.exercises)", summary.exercises == 1 ? "exercise" : "exercises")
                stat("\(summary.sets)", summary.sets == 1 ? "set" : "sets")
            }
            breakdown
            if let note, !note.isEmpty { noteRow(note) }
            HStack(spacing: 10) {
                Button(action: view) {
                    Text("View").padding(.horizontal, 14)
                }
                .buttonStyle(.bordered)
                Button(action: start) {
                    // Not a Label: in a list its icon takes the tint, invisible on the button.
                    HStack(spacing: 8) { Image(systemName: "play.fill"); Text("Start now") }
                        .foregroundStyle(.white).frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent).disabled(!canStart)   // one workout at a time
            }
            .font(.headline).controlSize(.large)
        }
        .padding(.vertical, 6)
    }

    /// Warm-ups as one line, then each exercise with its sets; a superset's exercises joined by a bar at the side.
    private var breakdown: some View {
        // Each exercise in a light box of its own, a superset's exercises in one (James, 18 Dec).
        VStack(alignment: .leading, spacing: 6) {
            if summary.warmUps > 0 {
                row(icon: AnyView(Image(systemName: "figure.flexibility").font(.title3).foregroundStyle(MuscleGroup.mobility.colour)),
                    name: "Warm-up", detail: "\(summary.warmUps) exercise\(summary.warmUps == 1 ? "" : "s")")
                    .modifier(PlanRowBox())
            }
            ForEach(runs, id: \.first!.id) { run in
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(run) { item in
                        row(icon: AnyView(ExerciseIcon(exercise: item.exercise, name: item.name, box: 26)), name: item.name, detail: item.detail,
                            avoid: item.exercise?.preferenceRaw == ExercisePreference.avoid.rawValue)
                    }
                }
                .padding(.leading, run.count > 1 ? 10 : 0)
                .overlay(alignment: .leading) {
                    if run.count > 1 { Capsule().fill(.tint).frame(width: 3).accessibilityLabel("Superset") }
                }
                .modifier(PlanRowBox())
            }
        }
    }

    /// The items split into supersets and singles, in order.
    private var runs: [[PlanGlance.Item]] {
        var out: [[PlanGlance.Item]] = []
        for item in summary.items {
            if let s = item.superset, let last = out.last?.last, last.superset == s { out[out.count - 1].append(item) }
            else { out.append([item]) }
        }
        return out
    }

    /// The name on the left and its sets on the right of the same line, across the card; under the name when
    /// the two don't fit side by side (James, 18 Dec).
    private func row(icon: AnyView, name: String, detail: String, avoid: Bool = false) -> some View {
        HStack(spacing: 12) {
            // One he's set to Avoid, should a plan have it anyway (James, 18 Dec).
            icon.frame(width: 28)
                .overlay(alignment: .topTrailing) {
                    if avoid {
                        Image(systemName: "hand.raised.circle.fill").font(.caption).foregroundStyle(.white, .red)
                            .offset(x: 6, y: -6).accessibilityLabel("Set to avoid")
                    }
                }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(name).font(.subheadline.weight(.semibold)).lineLimit(1).fixedSize()
                    Spacer(minLength: 8)
                    Text(detail).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1).fixedSize()
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(detail).font(.footnote.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 0) {
            Text(value).font(.system(.title, design: .rounded, weight: .bold)).monospacedDigit()
            Text(label).font(.footnote).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(Color.accentColor.opacity(0.1), in: .rect(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }

    /// Folded to one line: it can hold a limit worth reading (an injury), but not a paragraph on Home.
    private func noteRow(_ note: String) -> some View {
        Button { withAnimation(.smooth(duration: 0.3)) { showingNote.toggle() } } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "text.bubble")
                    Text("Claude's note")
                    Image(systemName: "chevron.down").font(.caption2.weight(.bold)).rotationEffect(.degrees(showingNote ? 180 : 0))
                    Spacer(minLength: 0)
                }
                .font(.subheadline.weight(.medium)).foregroundStyle(.tint)
                // Always laid out at its full width and revealed from the top, so the card grows smoothly instead of
                // the text appearing and the row jumping (James, 18 Dec: it was janky).
                Text(note).font(.subheadline).foregroundStyle(.primary).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: showingNote ? nil : 0, alignment: .top)
                    .clipped()
                    .opacity(showingNote ? 1 : 0)
                    .padding(.top, showingNote ? 0 : -6)   // no gap under the label while closed
                    .accessibilityHidden(!showingNote)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint(showingNote ? "Hides the note" : "Shows the note")
    }
}

/// The light box around one exercise, or one superset, on the plan card.
struct PlanRowBox: ViewModifier {
    func body(content: Content) -> some View {
        content.padding(.horizontal, 10).padding(.vertical, 8)
            .background(Color(.tertiarySystemFill).opacity(0.6), in: .rect(cornerRadius: 12))
    }
}
