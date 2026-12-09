import SwiftUI
import SwiftData
import GymStore

enum AppConfig {
    static let appGroup = "group.com.atmrjames.gymtracker"
    static let cloudKitContainer = "iCloud.com.atmrjames.gymtracker"
}

@main
struct GymTrackerApp: App {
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

    var body: some View {
        TabView {
            Tab("Home", systemImage: "house") { HomeView() }
            Tab("History", systemImage: "calendar") { HistoryView() }
            Tab("Exercises", systemImage: "dumbbell") { LibraryView() }
            Tab("Data", systemImage: "externaldrive") { DataView() }
        }
        .task { _ = try? GymStore(context).seedGym() }
    }
}
