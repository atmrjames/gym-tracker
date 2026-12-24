import SwiftUI

/// Today's date as something views can watch. Views that only read the clock aren't redrawn when the day changes,
/// so opened the next morning the calendar still marked yesterday as today until it was touched (James, 24 Dec).
/// A view that says anything about today reads `today` in its body.
@MainActor @Observable
final class DayClock {
    static let shared = DayClock()
    private(set) var today = Calendar.current.startOfDay(for: .now)

    private init() {
        // Midnight with the app open; the clock or time zone changing; and coming back to the app, in case neither
        // reached it while it was suspended.
        for name in [Notification.Name.NSCalendarDayChanged, .NSSystemTimeZoneDidChange, UIApplication.significantTimeChangeNotification,
                     UIApplication.willEnterForegroundNotification, UIApplication.didBecomeActiveNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { DayClock.shared.check() }
            }
        }
    }

    private func check() {
        let now = Calendar.current.startOfDay(for: .now)
        guard now != today else { return }
        ActivityLog.shared.dayChanged()   // the cycle and streak first, so everything redraws once, for the same day
        today = now
        PlanReminder.reschedule()
    }
}
