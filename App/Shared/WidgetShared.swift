import AppIntents
import Foundation
import WidgetKit

/// What the Home Screen and Lock Screen widgets show. The app writes it to the shared app group whenever the
/// cycle or the workout in progress changes; the widget only reads it.
struct WidgetSnapshot: Codable, Equatable {
    /// Active days in the current 3-on/1-off cycle, 0 to 3.
    var active = 0
    var restDue = false
    var streak = 0
    var summary = "No workouts yet"
    /// The next planned workout, if any.
    var nextName: String?
    /// The workout in progress, if any.
    var liveName: String?
    var liveStarted: Date?

    static let kind = "GymCycleWidget"
    private static let key = "widget.snapshot"
    private static var defaults: UserDefaults? { UserDefaults(suiteName: "group.com.atmrjames.gymtracker") }

    static func load() -> WidgetSnapshot {
        guard let data = defaults?.data(forKey: key), let s = try? JSONDecoder().decode(WidgetSnapshot.self, from: data) else {
            return WidgetSnapshot()
        }
        return s
    }

    /// Saves and redraws the widgets, only when something changed.
    func save() {
        guard self != Self.load(), let data = try? JSONEncoder().encode(self) else { return }
        Self.defaults?.set(data, forKey: Self.key)
        WidgetCenter.shared.reloadTimelines(ofKind: Self.kind)
    }
}

/// The widget's Start button, and a Shortcuts action: opens the workout in progress, else starts the next planned
/// workout, else an empty one. Runs in the app (it opens), so it writes to the app's store.
struct StartWorkoutIntent: AppIntent {
    static let title: LocalizedStringResource = "Start workout"
    static let description = IntentDescription("Opens the workout in progress, or starts your next planned workout (or an empty one if none is planned).")
    static let openAppWhenRun = true

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<String> {
        #if WIDGET_EXTENSION
        return .result(value: "", dialog: "")
        #else
        let name = try GymActions.start()
        return .result(value: name, dialog: "\(name) started.")
        #endif
    }
}
