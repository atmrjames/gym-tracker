import Foundation
import SwiftUI
import WidgetKit

/// What the widgets and the Watch complication show. The iPhone app writes it to the shared app group whenever the
/// cycle or the workout in progress changes, and sends it to the Watch, which keeps its own copy the same way.
struct WidgetSnapshot: Codable, Equatable {
    /// Active days among the three before today, 0 to 3.
    var active = 0
    /// The three days before today, then today: active or not (nil from an older app version).
    var days: [Bool]? = nil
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


/// The last four days of the rolling 3-on/1-off check: three past days, then today, which is the rest day after
/// three on, else an active day still to do (dashed) or done (ticked).
struct CycleDots: View {
    let days: [Bool]
    let restDue: Bool
    var spacing: CGFloat = 2

    init(_ s: WidgetSnapshot, spacing: CGFloat = 2) {
        days = s.days ?? Array(repeating: false, count: 3 - s.active) + Array(repeating: true, count: s.active) + [false]
        restDue = s.restDue
        self.spacing = spacing
    }

    init(days: [Bool], restDue: Bool, spacing: CGFloat = 6) { self.days = days; self.restDue = restDue; self.spacing = spacing }

    var body: some View {
        HStack(spacing: spacing) {
            ForEach(Array(days.prefix(3).enumerated()), id: \.offset) { _, on in
                Image(systemName: on ? "circle.fill" : "circle").opacity(on ? 1 : 0.5)
            }
            if restDue {
                Image(systemName: "moon.zzz.fill")
            } else {
                Image(systemName: days.last == true ? "checkmark.circle.fill" : "circle.dashed")
            }
        }
    }
}
