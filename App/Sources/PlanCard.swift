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

    var body: some View {
        let offer = sync.nextPlan()
        let soonest = planned.min { PlanDay($0.plannedFor) < PlanDay($1.plannedFor) }
        // On the same day, the one already opened here is the one being worked on.
        let mine = soonest.flatMap { w in offer.map { PlanDay(w.plannedFor) <= PlanDay($0.workoutDate) } ?? true ? w : nil }
        if let w = mine {
            let note = ClaudeNotes.note(for: w.uid)
            Section {
                PlanCard(summary: PlanGlance(w), note: note, canStart: live == nil,
                         view: { router.openWorkout = w.uid }, start: { start(w) })
                    .swipeActions { Button("Delete", systemImage: "trash", role: .destructive) { delete(w) } }
            } header: {
                Text((note == nil ? "Planned · " : "From Claude · ") + PlanDay(w.plannedFor).label)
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

/// What a planned workout amounts to: how long, how much, and which muscles. Working sets only: warm-ups and
/// ramps aren't what it's about.
struct PlanGlance {
    var name = "Next workout"
    var minutes: Int?
    var exercises = 0
    var sets = 0
    /// Working sets per muscle group, most first.
    var groups: [(group: MuscleGroup, sets: Int)] = []
    /// The muscles worked, for the body map, each in its exercise's group colour.
    var muscles: [Muscle: MuscleGroup] = [:]

    init(_ offer: SyncPlanOffer, library: [Exercise]) {
        if let n = offer.name { name = n }
        guard let plan = PlanParser.parse(offer.csv).plan else { return }
        var byName: [String: Exercise] = [:]
        for e in library { for n in e.aliases { byName[ExerciseLibrary.key(n)] = e } }
        for e in library { byName[ExerciseLibrary.key(e.name)] = e }
        name = plan.workoutName
        minutes = plan.estMinutes
        count(plan.rows.filter { $0.setType == .working }.map { ($0.exercise, byName[ExerciseLibrary.key($0.exercise)]) })
    }

    @MainActor init(_ workout: Workout) {
        name = workout.title
        minutes = Estimates.shared.minutesLeft(workout) ?? workout.estimatedMinutes   // the plan's own goes stale once edited
        count(workout.orderedBlocks.flatMap(\.orderedExercises).flatMap { e in
            e.orderedSets.filter { $0.kind == .working }.map { _ in (e.exerciseName, e.exercise) }
        })
    }

    private mutating func count(_ working: [(name: String, exercise: Exercise?)]) {
        sets = working.count
        exercises = Set(working.map { ExerciseLibrary.key($0.name) }).count
        var order: [MuscleGroup] = [], counts: [MuscleGroup: Int] = [:]
        for e in working.compactMap(\.exercise) {
            let group = e.muscleGroup
            if counts[group] == nil { order.append(group) }
            counts[group, default: 0] += 1
            for m in e.primaryMuscles.compactMap(Muscle.init(rawValue:)) where muscles[m] == nil { muscles[m] = group }
        }
        groups = order.enumerated().sorted { (counts[$0.element]!, -$0.offset) > (counts[$1.element]!, -$1.offset) }
            .map { ($0.element, counts[$0.element]!) }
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
            HStack(spacing: 0) {
                if let m = summary.minutes { stat("\(m)", "min") }
                stat("\(summary.exercises)", summary.exercises == 1 ? "exercise" : "exercises")
                stat("\(summary.sets)", summary.sets == 1 ? "set" : "sets")
            }
            if !summary.groups.isEmpty {
                HStack(alignment: .center, spacing: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(summary.groups, id: \.group) { g in
                            HStack(spacing: 8) {
                                Circle().fill(g.group.colour).frame(width: 10, height: 10)
                                Text(g.group.label).font(.subheadline.weight(.semibold))
                                Spacer(minLength: 4)
                                Text("\(g.sets) set\(g.sets == 1 ? "" : "s")").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                    if !summary.muscles.isEmpty {
                        HStack(spacing: 8) {
                            ForEach([BodyMap.Side.front, .back], id: \.self) { side in
                                BodyMap(side: side, freshness: [:], colour: { summary.muscles[$0]?.colour ?? Color.gray.opacity(0.15) })
                            }
                        }
                        .frame(height: 130)
                        .accessibilityHidden(true)
                    }
                }
            }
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

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(.system(.title, design: .rounded, weight: .bold)).monospacedDigit()
            Text(label).font(.footnote).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// Folded to one line: it can hold a limit worth reading (an injury), but not a paragraph on Home.
    private func noteRow(_ note: String) -> some View {
        Button { withAnimation { showingNote.toggle() } } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "text.bubble")
                    Text("Claude's note")
                    Image(systemName: "chevron.down").font(.caption2.weight(.bold)).rotationEffect(.degrees(showingNote ? 180 : 0))
                    Spacer(minLength: 0)
                }
                .font(.subheadline.weight(.medium)).foregroundStyle(.tint)
                if showingNote {
                    Text(note).font(.subheadline).foregroundStyle(.primary).multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityHint(showingNote ? "Hides the note" : "Shows the note")
    }
}
