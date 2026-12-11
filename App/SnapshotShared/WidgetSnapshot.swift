import Foundation
import WidgetKit

/// What the widgets and the Watch complication show. The iPhone app writes it to the shared app group whenever the
/// cycle or the workout in progress changes, and sends it to the Watch, which keeps its own copy the same way.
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

