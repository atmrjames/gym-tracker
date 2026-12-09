import SwiftUI
import UserNotifications
import SwiftData
import GymStore

enum AppConfig {
    static let appGroup = "group.com.atmrjames.gymtracker"
    static let cloudKitContainer = "iCloud.com.atmrjames.gymtracker"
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
            container = try GymSchema.container(cloudKitContainer: AppConfig.cloudKitContainer, appGroup: AppConfig.appGroup)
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
    @State private var router = AppRouter()

    var body: some View {
        TabView {
            Tab("Home", systemImage: "house") { HomeView() }
            Tab("History", systemImage: "calendar") { HistoryView() }
            Tab("Exercises", systemImage: "dumbbell") { LibraryView() }
            Tab("Data", systemImage: "externaldrive") { DataView() }
        }
        .environment(router)
        .task {
            _ = try? GymStore(context).seedGym()
            Exporter.shared.attach(context.container)
            await ActivityLog.shared.loadHealth()
            Exporter.shared.schedule()   // catch up on anything changed since the last export
        }
        .onOpenURL { router.open($0) }
        .sheet(item: $router.pendingPlan) { PlanImportView(text: $0.text) }
        .alert("Can't open that", isPresented: Binding(get: { router.notice != nil }, set: { if !$0 { router.notice = nil } })) {
            Button("OK") { router.notice = nil }
        } message: { Text(router.notice ?? "") }
    }
}
