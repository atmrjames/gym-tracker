import SwiftUI
import SwiftData
import GymCore
import GymStore

/// Models learnt from James's own history: how long a workout will take and a suggested effort (James, 15 Dec).
/// Learnt in the background from the last 6 months, at most once an hour.
@MainActor @Observable final class Estimates {
    static let shared = Estimates()
    private(set) var duration = DurationModel()
    private(set) var effort = EffortModel()
    @ObservationIgnored private var learnt: Date?

    func refresh(_ container: ModelContainer, force: Bool = false) {
        if !force, let learnt, Date.now.timeIntervalSince(learnt) < 3600 { return }
        learnt = .now
        let since = Date.now.addingTimeInterval(-183 * 86400)
        Task {
            guard let (d, e) = try? await Background.run(container, { ctx -> (DurationModel, EffortModel) in
                let records = try GymStore(ctx).completedRecords(since: since)
                return (DurationModel.learn(records), EffortModel.learn(records))
            }) else { return }
            duration = d
            effort = e
        }
    }

    /// Minutes for what's still planned, rounded to 5 (nil when nothing is).
    func minutesLeft(_ w: Workout) -> Int? {
        let s = duration.predict(GymStore.record(w))
        guard s > 0 else { return nil }
        return max(5, Int((s / 60 / 5).rounded()) * 5)
    }

    func suggestedEffort(_ w: Workout) -> Int? { effort.suggest(GymStore.record(w)) }
}
