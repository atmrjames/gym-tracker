import HealthKit
import SwiftUI
import WatchKit

final class WatchAppDelegate: NSObject, WKApplicationDelegate {
    /// Called when the iPhone runs startWatchApp(toHandle:).
    func handle(_ workoutConfiguration: HKWorkoutConfiguration) {
        Task { @MainActor in await WatchWorkout.shared.start(workoutConfiguration) }
    }

    /// Called after the app crashed or was killed mid-workout.
    func handleActiveWorkoutRecovery() {
        Task { @MainActor in WatchWorkout.shared.recover() }
    }
}

@main
struct GymPoCWatchApp: App {
    @WKApplicationDelegateAdaptor(WatchAppDelegate.self) var delegate

    var body: some Scene {
        WindowGroup {
            WatchView().environmentObject(WatchWorkout.shared)
        }
    }
}
