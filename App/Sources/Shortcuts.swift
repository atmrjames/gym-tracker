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
        case noStore, noActiveWorkout, noWorkouts, notAPlan(String)
        var localizedStringResource: LocalizedStringResource {
            switch self {
            case .noStore: "Couldn't open your workouts."
            case .noActiveWorkout: "No workout is in progress."
            case .noWorkouts: "No finished workouts yet."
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
        s.active = status.active
        s.restDue = status.restDue
        s.streak = status.streak
        s.summary = status.summary.prefix(1).uppercased() + status.summary.dropFirst()
        s.nextName = nextPlanned(context)?.title
        s.liveName = live?.title
        s.liveStarted = live?.startedAt
        s.save()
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
    static let description = IntentDescription("Where you are in the 3-on/1-off cycle, and your streak.")

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let s = try await GymActions.cycle()
        let text = s.summary.prefix(1).uppercased() + s.summary.dropFirst() + ". Streak \(s.streak) cycle\(s.streak == 1 ? "" : "s")."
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
        AppShortcut(intent: CycleStatusIntent(), phrases: ["Where am I in my \(.applicationName) cycle", "\(.applicationName) cycle status"],
                    shortTitle: "Cycle status", systemImageName: "circle.dotted")
        AppShortcut(intent: LastWorkoutSummaryIntent(), phrases: ["Get my last \(.applicationName) summary"],
                    shortTitle: "Last summary", systemImageName: "list.bullet.clipboard")
    }
}
