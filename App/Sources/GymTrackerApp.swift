import SwiftUI
import UserNotifications
import SwiftData
import GymStore
import GymCore

enum AppConfig {
    static let appGroup = "group.com.atmrjames.gymtracker"
    static let cloudKitContainer = "iCloud.com.atmrjames.gymtracker"
}

/// The one store, shared by the app's views and the Live Activity's Log Set button.
@MainActor
enum AppStore {
    static let result = Result { try GymSchema.container(cloudKitContainer: AppConfig.cloudKitContainer, appGroup: AppConfig.appGroup) }
    static var container: ModelContainer? { try? result.get() }
}

/// Shows the rest-done notification even while the app is open.
final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions { [.banner, .sound] }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    let notifications = NotificationDelegate()
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = notifications
        MainActor.assumeIsolated { WatchLink.shared.listen() }
        CycleRelay.shared.activate()
        return true
    }
}

@main
struct GymTrackerApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    let container: ModelContainer?
    let startupError: String?

    init() {
        do {
            container = try AppStore.result.get()
            startupError = nil
        } catch {
            container = nil
            startupError = String(describing: error)
        }
    }

    var body: some Scene {
        WindowGroup {
            if let container {
                RootView().modelContainer(container)
            } else {
                ContentUnavailableView("Can't open your data", systemImage: "exclamationmark.triangle",
                                       description: Text(startupError ?? ""))
            }
        }
    }
}

struct RootView: View {
    @Environment(\.modelContext) private var context
    @State private var router = AppRouter.shared
    @Environment(\.scenePhase) private var phase

    var body: some View {
        // One screen (James, 12 Dec): Home, with Settings (and the exercise library in it) opened from its header.
        HomeView()
        .environment(router)
        .task {
            KeyboardDismisser.shared.install()
            _ = try? GymStore(context).seedGym()
            Rework.runOnce(context)   // 19 Dec: gyms, setups and plain exercise names, once
            WorkoutEdit.seedStretches(context)
            Exporter.shared.attach(context.container)
            CloudSync.shared.attach(context.container)
            LiveWorkout.resume(context)
            HeadGestures.shared.resume(context)
            // Health catch-up after the first few seconds, so it doesn't hold up the screen as the app opens
            // (James, 14 Dec: unresponsive for a few seconds after opening).
            try? await Task.sleep(for: .seconds(4))
            await HealthWorkout.retryUnsaved(context)
            await HealthWorkout.backfill(context)
            await ActivityLog.shared.loadHealth()
            Estimates.shared.refresh(context.container)   // workout length and effort from his history
            MotionFiles.container = context.container
            await MotionFiles.analyse()   // Watch recordings that arrived while the app was closed
            Exporter.shared.catchUp()   // anything changed since the last export
            CloudSync.shared.schedule(after: 1)   // Claude's edits and plans since last time, then anything new
            SearchIndex.shared.schedule()   // Spotlight and Siri: whatever changed since the last time
        }
        .onOpenURL { router.open($0) }
        // On opening too, so an update's new widget layout shows without waiting for a change (James, 12 Dec).
        .onChange(of: phase) { _, p in
            if p == .background || p == .active { GymActions.syncWidget(); PlanReminder.reschedule() }
            if p == .active {
                CloudSync.shared.schedule(after: 1)   // plans Claude sent while the app was closed
                // Back from overnight: move the cycle and streak on to today without a manual reload (James, 15 Dec).
                Task {
                    await ActivityLog.shared.refresh(context.container)
                    try? await Task.sleep(for: .seconds(2))
                    await ActivityLog.shared.loadHealth()
                }
            }
        }
        // A plan goes straight into the workout page (James, 15 Dec: one workout screen); only one that can't be
        // read opens the preview, to show why.
        .onChange(of: router.pendingPlan?.id) { _, id in
            guard id != nil, let plan = router.pendingPlan else { return }
            if PlanLoader.handle(plan, router: router, context) { router.pendingPlan = nil }
            else { router.previewPlan = plan; router.pendingPlan = nil }
        }
        .sheet(item: $router.previewPlan) { PlanImportView(text: $0.text, appendTo: $0.appendTo, autoStart: $0.autoStart, cloudPlanID: $0.cloudPlanID).environment(router) }
        .alert("Can't open that", isPresented: Binding(get: { router.notice != nil }, set: { if !$0 { router.notice = nil } })) {
            Button("OK") { router.notice = nil }
        } message: { Text(router.notice ?? "") }
    }
}

/// The 19 Dec equipment and library rework (James), run once on this phone (the store's own steps are safe twice).
enum Rework {
    static let key = "rework.version"

    @MainActor static func runOnce(_ context: ModelContext) {
        seedRatios(context)
        let previous = UserDefaults.standard.integer(forKey: key)
        guard previous < LibraryRework.version else { return }
        do {
            let store = GymStore(context)
            try store.reworkEquipment()
            let merges = try store.reworkLibrary(from: previous)
            UserDefaults.standard.set(LibraryRework.version, forKey: key)
            UserDefaults.standard.set(merges.count, forKey: "rework.merges")
            Exporter.shared.schedule()
        } catch {
            // Tried again on the next launch.
        }
    }

    /// His measurements (James, 20 Dec): pulleys and the press station 1:1; the chest fly's arms turn 2-3 times as
    /// far as the stack (0.4 kg felt per stack kg); the leg press's stack moves twice as far as the plate (2).
    /// Once, and only where nothing is set yet.
    @MainActor static func seedRatios(_ context: ModelContext) {
        let key = "ratios.seeded.1"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        let seeds: [String: Double] = ["chest fly": 0.4, "leg press": 2]
        for q in (try? context.fetch(FetchDescriptor<GymEquipment>())) ?? [] where q.forceRatio == nil {
            if let r = seeds[q.name.lowercased().trimmingCharacters(in: .whitespaces)] { q.forceRatio = r }
        }
        try? context.save()
        UserDefaults.standard.set(true, forKey: key)
        Exporter.shared.schedule()
    }
}
