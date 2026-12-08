import ActivityKit
import AppIntents
import Foundation
import SwiftData

struct GymActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var exercise: String
        var nextSet: Int
        var totalSets: Int
        var restEnds: Date?
        var duplicatesIgnored: Int
    }
    var workoutName: String
}

/// PoC 4: the Live Activity's Log Set button. A LiveActivityIntent runs in the app's process,
/// so it can write to SwiftData while the phone is locked.
struct LogSetIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Log set"

    @Parameter(title: "Set") var setNumber: Int

    init() {}
    init(setNumber: Int) { self.setNumber = setNumber }

    @MainActor
    func perform() async throws -> some IntentResult {
        let context = SyncStore.container.mainContext
        let key = "set-\(setNumber)"
        let existing = try context.fetchCount(FetchDescriptor<StoredSet>(predicate: #Predicate { $0.plannedKey == key }))
        guard let activity = Activity<GymActivityAttributes>.activities.first else { return .result() }
        var state = activity.content.state

        if existing > 0 {
            // A second tap on the same set (or a retried intent) must not log twice.
            state.duplicatesIgnored += 1
        } else {
            context.insert(StoredSet(plannedKey: key, exercise: state.exercise, reps: 10, weightKg: 115,
                                     origin: "Live Activity"))
            try context.save()
            state.nextSet = setNumber + 1
            state.restEnds = Date().addingTimeInterval(90)
        }
        if state.nextSet > state.totalSets {
            await activity.end(ActivityContent(state: state, staleDate: nil), dismissalPolicy: .after(.now + 60))
        } else {
            await activity.update(ActivityContent(state: state, staleDate: nil))
        }
        return .result()
    }
}
