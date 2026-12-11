import ActivityKit
import AppIntents
import Foundation

/// The workout's Live Activity: shared by the app (which starts and updates it) and the widget (which draws it).
struct GymActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// The set to do next; nil once every set is logged or skipped.
        var setID: String?
        var exercise: String
        /// "Set 2 of 4"
        var setLabel: String
        /// "12 reps · 140 kg"
        var target: String
        var restEnds: Date?
        /// "Then Lat Pulldown"
        var then: String?
        var done: Int
        var total: Int
    }

    var workoutID: String
    var workoutName: String
    var startedAt: Date
}

/// Log Set on the Lock Screen or in the Dynamic Island. A LiveActivityIntent runs in the app's process, so it
/// writes to the app's store even while the phone is locked. Keyed by the set's ID: a second tap, or a tap
/// after the set was logged in the app, does nothing.
struct LogSetIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Log set"
    static let isDiscoverable = false

    @Parameter(title: "Set") var setID: String

    init() {}
    init(setID: String) { self.setID = setID }

    func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        await LiveWorkout.logFromLiveActivity(setID: setID)
        #endif
        return .result()
    }
}
