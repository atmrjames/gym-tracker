import AppIntents
import Foundation
import WidgetKit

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
