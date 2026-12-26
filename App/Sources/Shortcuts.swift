import AppIntents
import Foundation
import SwiftData
import UIKit
import GymCore
import GymStore

/// What the Shortcuts actions, Siri and the widget do, on the app's own store.
@MainActor
enum GymActions {
    enum Failure: Error, CustomLocalizedStringResourceConvertible {
        case noStore, noActiveWorkout, noWorkouts, noExercise, notAPlan(String)
        var localizedStringResource: LocalizedStringResource {
            switch self {
            case .noStore: "Couldn't open your workouts."
            case .noActiveWorkout: "No workout is in progress."
            case .noWorkouts: "No finished workouts yet."
            case .noExercise: "That exercise isn't in your library any more."
            case .notAPlan(let kind): "That text is \(kind), not a plan."
            }
        }
    }

    static var context: ModelContext {
        get throws {
            guard let c = AppStore.container?.mainContext else { throw Failure.noStore }
            return c
        }
    }

    static func active(_ context: ModelContext) -> Workout? {
        var d = FetchDescriptor<Workout>(predicate: #Predicate { $0.statusRaw == "active" })
        d.fetchLimit = 1
        return try? context.fetch(d).first
    }

    static func nextPlanned(_ context: ModelContext) -> Workout? {
        var d = FetchDescriptor<Workout>(predicate: #Predicate { $0.statusRaw == "planned" }, sortBy: [SortDescriptor(\.plannedFor)])
        d.fetchLimit = 1
        return try? context.fetch(d).first
    }

    /// Opens the workout in progress, else starts the next planned one, else an empty one. Returns its name.
    static func start() throws -> String {
        let context = try context
        let w: Workout
        if let live = active(context) {
            w = live
        } else {
            w = nextPlanned(context) ?? {
                let empty = Workout(uid: UUID(), name: "Workout")
                empty.sourceRaw = WorkoutSource.app.rawValue
                context.insert(empty)
                return empty
            }()
            Session.start(w, context)
        }
        AppRouter.shared.openWorkout = w.uid
        return w.title
    }

    /// Ends the workout in progress (sets not done are marked skipped) and returns its summary.
    static func end() throws -> String {
        let context = try context
        guard let w = active(context) else { throw Failure.noActiveWorkout }
        Session.end(w, context)
        return w.summary.text()
    }

    /// Logs the next set in the workout in progress: the reps and weight given, else what's already filled in or
    /// targeted (as Log on the Lock Screen does). Returns what was logged, for Siri to say.
    static func logNext(reps: Int?, weightKg: Double?) throws -> String {
        let context = try context
        guard let w = active(context) else { throw Failure.noActiveWorkout }
        guard let set = w.nextSet else { return "Every set is done. Say end my workout when you're finished." }
        let name = set.workoutExercise?.exerciseName ?? "Set"
        if set.isTimed {
            let seconds = set.durationS ?? set.targetDurationS
            Session.log(set, reps: nil, weightKg: nil, durationS: seconds, distanceM: nil, in: w, context)
            return "\(name): \(seconds.map { Fmt.duration($0) } ?? "done") logged."
        }
        let r = reps ?? set.reps ?? set.targetRepsTop   // the top of the range, as Log everywhere else
        let kg = weightKg ?? set.weightKg ?? set.targetWeightKg
        let bySide = set.workoutExercise?.logsEachSide == true
        Session.log(set, reps: r, weightKg: kg, durationS: nil, distanceM: nil,
                    repsRight: bySide ? (set.repsRight ?? r) : nil, weightKgRight: bySide ? (set.weightKgRight ?? kg) : nil, in: w, context)
        let what = [r.map { "\($0) reps" }, kg.flatMap { $0 > 0 ? Fmt.kg($0) : nil }].compactMap { $0 }.joined(separator: " at ")
        let next = w.nextSet.flatMap { $0.workoutExercise?.exerciseName }.map { " Next: \($0)." } ?? " That's the last set."
        return "\(name): \(what.isEmpty ? "done" : what) logged." + next
    }

    /// What's up next in the workout in progress and any rest left, for Siri to say. Changes nothing.
    static func describeNext() throws -> String {
        let context = try context
        guard let w = active(context) else {
            guard let plan = nextPlanned(context) else { throw Failure.noActiveWorkout }
            let first = plan.nextSet?.workoutExercise.map { ", starting with \($0.exerciseName)" } ?? ""
            return "No workout is in progress. Your next plan is \(plan.title)\(first)."
        }
        guard let set = w.nextSet, let entry = set.workoutExercise else {
            return "Every set is done. Say finish my Gym workout when you're ready."
        }
        // Counted among its own sort, so ramps don't make the first working set "set 3 of 5".
        let warm: [SetType] = [.ramp, .warmup]
        let same = entry.orderedSets.filter { $0.status != .skipped && warm.contains($0.kind) == warm.contains(set.kind) }
        var said = Spoken.next(entry.exerciseName, set: set.record, number: (same.firstIndex { $0 === set } ?? 0) + 1, of: same.count,
                               perHand: set.perHand,
                               eachSide: (entry.sideModeRaw ?? entry.exercise?.sideModeRaw) == SideMode.eachSide.rawValue)
        if set.firstSideAt != nil { said += " First side done, now the other." }
        if w.pausedAt != nil { return said + " The workout is paused." }
        if let left = w.restEndsAt?.timeIntervalSinceNow, left >= 1 { said += " \(Spoken.duration(left)) of rest left." }
        return said
    }

    /// When he last did an exercise and what: working sets, or whatever was done if there were none.
    static func lastDone(_ uid: UUID) throws -> String {
        let context = try context
        guard let x = SearchCatalogue.exercise(uid, context) else { throw Failure.noExercise }
        for session in GymStore.sessions(of: x) {
            let done = session.entry.sets.filter { $0.status == .completed }
            guard !done.isEmpty else { continue }
            let working = done.filter { $0.kind == .working }
            let perHand = (session.entry.weightMode?.rawValue ?? x.weightModeRaw) == WeightMode.perSide.rawValue
            let with = x.options.count > 1 ? session.entry.equipment.map { " with \($0.lowercased())" } ?? "" : ""
            return "\(x.name)\(with), \(Spoken.day(session.date, now: .now, calendar: .current)). "
                + Spoken.done(working.isEmpty ? done : working, perHand: perHand) + "."
        }
        return "You haven't logged \(x.name) yet."
    }

    static func skipRest() throws {
        let context = try context
        guard let w = active(context) else { throw Failure.noActiveWorkout }
        Session.skipRest(w, context)
    }

    static func lastSummary() throws -> String {
        let context = try context
        var d = FetchDescriptor<Workout>(predicate: #Predicate { $0.statusRaw == "completed" && $0.sourceRaw != "fitbod" },
                                         sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        d.fetchLimit = 1
        guard let w = try context.fetch(d).first else { throw Failure.noWorkouts }
        return w.summary.text()
    }

    static func cycle() async throws -> CycleStatus {
        await ActivityLog.shared.refresh(try context.container)
        return ActivityLog.shared.status
    }

    /// Opens the plan preview, as pasting it does.
    static func importPlan(_ text: String) throws {
        let kind = CSVKind.detect(text)
        guard kind == .plan else { throw Failure.notAPlan(kind.fileDescription) }
        AppRouter.shared.pendingPlan = PendingPlan(text: text)
    }

    /// Keeps the widgets in step with the cycle and the workout in progress.
    static func syncWidget() {
        guard let context = try? context else { return }
        let status = ActivityLog.shared.status
        let live = active(context)
        var s = WidgetSnapshot()
        s.day = Calendar.current.startOfDay(for: .now)
        s.active = status.active
        s.days = status.recent + [status.today]
        s.restDue = status.restDue
        s.streak = status.streak
        s.summary = status.summary.prefix(1).uppercased() + status.summary.dropFirst()
        s.nextName = nextPlanned(context)?.title
        s.plan = live == nil ? NextPlanSection.widget(context) : nil
        s.liveName = live?.title
        s.liveStarted = live?.clockStart
        s.livePaused = live.flatMap { $0.pausedAt == nil ? nil : $0.elapsed() }
        // The last four days' activities; today, while nothing is done yet, shows what's planned for it.
        var styles = dayStyles()
        if styles[3] == nil, let plan = PlanStore.shared.plan(for: .now) {
            styles[3] = plan.style
            // A rest day needs nothing doing, so it's confirmed rather than planned (James, 12 Dec): a solid tile.
            s.todayPlanned = plan != .rest
        }
        s.daySymbols = styles.map { $0?.symbol }
        s.dayColours = styles.map { style in
            guard let style, style != .rest else { return nil }
            return rgb(style)
        }
        s.last = lastWorkout(context)
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        // A planned workout counts for its day too, not only a day marked on the calendar (20 Dec: a plan for
        // Monday left Monday blank).
        let planned = ((try? context.fetch(FetchDescriptor<Workout>(predicate: #Predicate { $0.statusRaw == "planned" }))) ?? [])
        let ahead = (1...7).map { i in
            let day = cal.date(byAdding: .day, value: i, to: today)!
            if let plan = PlanStore.shared.plan(for: day) {
                return WidgetSnapshot.NextDay(symbol: plan.style.symbol, rgb: GymActions.rgb(plan.style), date: day, label: plan.label, rest: plan.isRestLike)
            }
            if let w = planned.first(where: { $0.plannedFor == DayPlan.key(day) }) {
                return WidgetSnapshot.NextDay(symbol: ActivityStyle.gym.symbol, rgb: GymActions.rgb(.gym), date: day, label: w.name)
            }
            return WidgetSnapshot.NextDay(symbol: nil, rgb: nil, date: day, label: nil)
        }
        s.nextDays = Array(ahead.prefix(4))
        s.laterDays = Array(ahead.dropFirst(4))   // for when the days move on without the app
        let todayPlan = PlanStore.shared.plan(for: .now)
        let resting = status.restDue && todayPlan == nil || todayPlan?.isRestLike == true
        s.hideStart = live == nil && (status.today || resting)
        s.todayLabel = live != nil ? "Workout under way" : status.today ? "Done today" : resting ? "Rest day"
            : todayPlan.map { "\($0.label) today" } ?? "Active day"
        s.save()
        CycleRelay.shared.send(s)
    }
}

extension GymActions {
    static func rgb(_ style: ActivityStyle) -> [Double] {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(style.colour).getRed(&r, green: &g, blue: &b, alpha: &a)
        return [Double(r), Double(g), Double(b)]
    }

    /// Each of the last four days' main activity (gym first), nil for a day with nothing that counts.
    static func dayStyles() -> [ActivityStyle?] {
        let log = ActivityLog.shared
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        return (0..<4).map { i in
            let day = cal.date(byAdding: .day, value: i - 3, to: today)!
            switch log.marks[day] {
            case .gym: return ActivityStyle.gym
            case .other: return log.dayStyles[day] ?? .other
            default: return nil
            }
        }
    }

    /// The latest finished workout, or a later Health activity (a run after the gym).
    static func lastWorkout(_ context: ModelContext) -> WidgetSnapshot.LastWorkout? {
        let log = ActivityLog.shared
        var d = FetchDescriptor<Workout>(predicate: #Predicate { $0.statusRaw == "completed" && $0.startedAt != nil },
                                         sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        d.fetchLimit = 1
        let w = try? context.fetch(d).first
        let health = log.health.filter(\.counts).max { $0.date < $1.date }
        if let h = health, h.date > (w?.startedAt ?? .distantPast) {
            let style = ActivityStyle(activity: h)
            let parts = [h.km > 0 ? String(format: "%.1f km", h.km) : nil, h.minutes > 0 ? "\(Int(h.minutes.rounded())) min" : nil,
                         h.calories.map { "\(Int($0.rounded())) kcal" }].compactMap { $0 }
            return .init(symbol: style.symbol, title: style.tag, date: h.date, line: parts.joined(separator: " · "),
                         effort: h.effort.map { Int($0.rounded()) },
                         minutes: h.minutes > 0 ? Int(h.minutes.rounded()) : nil, km: h.km > 0 ? h.km : nil,
                         calories: h.calories.map { Int($0.rounded()) }, avgHR: h.avgHR.map { Int($0.rounded()) },
                         zone: h.avgHR.map { HeartZones.mine.zone(for: $0) })
        }
        guard let w, let start = w.startedAt else { return nil }
        let info = log.rows[w.persistentModelID]
        let done = w.orderedBlocks.flatMap(\.orderedExercises).filter { $0.orderedSets.contains { $0.status == .completed } }
        var names: [String] = []
        for e in done where !names.contains(e.exerciseName) { names.append(e.exerciseName) }
        let minutes = info?.minutes ?? w.endedAt.map { $0.timeIntervalSince(start) / 60 }
        // No sets (James, 12 Dec): minutes and kcal, with heart rate and effort shown as on the recents row.
        let parts = [minutes.map { "\(Int($0.rounded())) min" }, w.activeCalories.map { "\(Int($0.rounded())) kcal" }].compactMap { $0 }
        let hr = w.avgHeartRate ?? info?.avgHR
        // The type ("Gym", "Run") rather than the workout's name, which for FitBod is a list of exercises (James, 12 Dec).
        let style = ActivityStyle(kind: info?.kind ?? .gym, name: info?.kind == .other ? "Cycling" : w.title)
        return .init(symbol: style.symbol, title: style.tag, date: start,
                     line: parts.joined(separator: " · "),
                     detail: names.isEmpty ? nil : names.prefix(3).joined(separator: ", ") + (names.count > 3 ? " +\(names.count - 3)" : ""),
                     effort: w.sessionRPE.map { Int($0.rounded()) }, pr: info?.pr ?? false,
                     minutes: minutes.map { Int($0.rounded()) }, calories: w.activeCalories.map { Int($0.rounded()) },
                     avgHR: hr.map { Int($0.rounded()) }, zone: hr.map { HeartZones.mine.zone(for: $0) })
    }
}

/// Runs a shortcut the person chose (Data tab) when a workout starts or ends: Shortcuts can't be triggered by
/// another app's events, so the app opens the shortcut and Shortcuts comes back to the app when it's done.
/// Only while the app is on screen (not when the Watch starts or ends it).
@MainActor
enum ShortcutHooks {
    enum Moment: String { case start, end }
    static func key(_ m: Moment) -> String { "shortcut.\(m.rawValue)" }

    static func run(_ m: Moment) {
        guard UIApplication.shared.applicationState == .active,
              let name = UserDefaults.standard.string(forKey: key(m))?.trimmingCharacters(in: .whitespaces), !name.isEmpty
        else { return }
        var c = URLComponents(string: "shortcuts://x-callback-url/run-shortcut")!
        c.queryItems = [URLQueryItem(name: "name", value: name), URLQueryItem(name: "x-success", value: "gymtracker://"),
                        URLQueryItem(name: "x-error", value: "gymtracker://")]
        if let url = c.url { UIApplication.shared.open(url) }
    }
}

struct EndWorkoutIntent: AppIntent {
    static let title: LocalizedStringResource = "End workout"
    static let description = IntentDescription("Ends the workout in progress (sets not done are marked skipped) and returns its summary.")

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let summary = try GymActions.end()
        return .result(value: summary, dialog: "Workout ended.")
    }
}

struct LogNextSetIntent: AppIntent {
    static let title: LocalizedStringResource = "Log next set"
    static let description = IntentDescription("Logs the next set of the workout in progress, with its target reps and weight unless you give them.")

    @Parameter(title: "Reps") var reps: Int?
    @Parameter(title: "Weight (kg)") var weightKg: Double?

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let said = try GymActions.logNext(reps: reps, weightKg: weightKg)
        return .result(value: said, dialog: "\(said)")
    }
}

struct NextSetIntent: AppIntent {
    static let title: LocalizedStringResource = "Get next set"
    static let description = IntentDescription("Says the next set of the workout in progress, with its target and any rest left. Doesn't log anything.")

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let said = try GymActions.describeNext()
        return .result(value: said, dialog: "\(said)")
    }
}

struct LastTimeIntent: AppIntent {
    static let title: LocalizedStringResource = "Get last time for an exercise"
    static let description = IntentDescription("When you last did an exercise, and the sets, reps and weight.")
    static var parameterSummary: some ParameterSummary { Summary("Get last time for \(\.$exercise)") }

    @Parameter(title: "Exercise", requestValueDialog: "Which exercise?") var exercise: ExerciseEntity

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let said = try GymActions.lastDone(exercise.id)
        return .result(value: said, dialog: "\(said)")
    }
}

struct SkipRestIntent: AppIntent {
    static let title: LocalizedStringResource = "Skip rest"
    static let description = IntentDescription("Ends the rest timer of the workout in progress.")

    @MainActor
    func perform() async throws -> some IntentResult {
        try GymActions.skipRest()
        return .result()
    }
}

struct LastWorkoutSummaryIntent: AppIntent {
    static let title: LocalizedStringResource = "Get last workout summary"
    static let description = IntentDescription("The summary of your latest workout, as Copy summary gives it: for ChatGPT or a note.")

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        .result(value: try GymActions.lastSummary())
    }
}

struct CycleStatusIntent: AppIntent {
    static let title: LocalizedStringResource = "Get cycle status"
    static let description = IntentDescription("Your last four days against 3-on/1-off, whether today is a rest day, and your streak.")

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let s = try await GymActions.cycle()
        let text = s.summary.prefix(1).uppercased() + s.summary.dropFirst() + ". \(s.streak)-day streak."
        return .result(value: text, dialog: "\(text)")
    }
}

struct ImportPlanIntent: AppIntent {
    static let title: LocalizedStringResource = "Import plan"
    static let description = IntentDescription("Opens a plan CSV (from ChatGPT) in the app's plan preview, ready to save or start.")
    static let openAppWhenRun = true

    @Parameter(title: "Plan CSV", inputOptions: String.IntentInputOptions(multiline: true)) var text: String

    @MainActor
    func perform() async throws -> some IntentResult {
        try GymActions.importPlan(text)
        return .result()
    }
}

struct GymShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartWorkoutIntent(), phrases: ["Start a workout in \(.applicationName)", "Start my \(.applicationName) workout"],
                    shortTitle: "Start workout", systemImageName: "play.fill")
        AppShortcut(intent: EndWorkoutIntent(), phrases: ["End my workout in \(.applicationName)", "Finish my \(.applicationName) workout"],
                    shortTitle: "End workout", systemImageName: "stop.fill")
        AppShortcut(intent: LogNextSetIntent(), phrases: ["Log set in \(.applicationName)", "Log my set in \(.applicationName)"],
                    shortTitle: "Log next set", systemImageName: "checkmark.circle")
        AppShortcut(intent: NextSetIntent(), phrases: ["What's my next set in \(.applicationName)", "What's next in \(.applicationName)", "Next set in \(.applicationName)"],
                    shortTitle: "Next set", systemImageName: "text.bubble")
        // One spoken phrase per exercise is made of each of these, and iOS allows 1,000 in all: keep them few.
        AppShortcut(intent: LastTimeIntent(), phrases: ["What did I last do for \(\.$exercise) in \(.applicationName)", "Last \(\.$exercise) in \(.applicationName)",
                                                        "Last time in \(.applicationName)"],
                    shortTitle: "Last time", systemImageName: "clock.arrow.circlepath")
        AppShortcut(intent: SkipRestIntent(), phrases: ["Skip rest in \(.applicationName)"],
                    shortTitle: "Skip rest", systemImageName: "forward.end")
        AppShortcut(intent: CycleStatusIntent(), phrases: ["Where am I in my \(.applicationName) cycle", "\(.applicationName) cycle status"],
                    shortTitle: "Cycle status", systemImageName: "circle.dotted")
        AppShortcut(intent: LastWorkoutSummaryIntent(), phrases: ["Get my last \(.applicationName) summary"],
                    shortTitle: "Last summary", systemImageName: "list.bullet.clipboard")
    }
}
