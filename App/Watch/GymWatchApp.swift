import HealthKit
import SwiftUI
import WatchKit

final class WatchAppDelegate: NSObject, WKApplicationDelegate {
    func applicationDidFinishLaunching() { WatchCycle.shared.activate() }

    /// The iPhone ran startWatchApp(toHandle:) when a workout started there.
    func handle(_ workoutConfiguration: HKWorkoutConfiguration) {
        Task { @MainActor in await WatchWorkout.shared.start(workoutConfiguration) }
    }

    /// The app was killed or crashed mid-workout.
    func handleActiveWorkoutRecovery() {
        Task { @MainActor in WatchWorkout.shared.recover() }
    }
}

@main
struct GymWatchApp: App {
    @WKApplicationDelegateAdaptor(WatchAppDelegate.self) var delegate

    var body: some Scene {
        WindowGroup {
            WatchRootView()
                .task { WatchWorkout.shared.recover() }   // also on a normal launch, not only when the system asks
        }
    }
}
