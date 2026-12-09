import SwiftData
import SwiftUI

@main
struct GymPoCApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var export = FolderExport()

    init() {
        // Must be set early: the system may launch the app in the background to hand over a mirrored session.
        PhoneWorkout.shared.listenForMirroredSessions()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(export)
                .environmentObject(PhoneWorkout.shared)
        }
        .modelContainer(SyncStore.container)
        .onChange(of: scenePhase) { _, phase in
            // Every foreground writes, to test that the bookmark still works days later.
            if phase == .active { export.write(reason: "foreground") }
        }
    }
}
