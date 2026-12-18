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

    /// When the workout should end at his usual pace, from now: what's left of the rest, the set he's on less the
    /// time already spent on it, and the rest of the plan. Worked out again every so often, so it doesn't drift.
    func finish(_ w: Workout, now: Date = .now) -> Date? {
        let at = w.pausedAt ?? now
        let lastLog = w.executionOrder.compactMap(\.loggedAt).max()
        let restEnds = w.restEndsAt
        let restLeft: Double? = lastLog == nil ? nil : max(0, (restEnds ?? at).timeIntervalSince(at))
        let since = [restEnds, lastLog, w.startedAt].compactMap { $0 }.filter { $0 <= at }.max()
        let spent = restLeft == 0 ? max(0, at.timeIntervalSince(since ?? at)) : 0
        let s = duration.predict(GymStore.record(w), restLeft: restLeft, spent: spent)
        guard s > 0 else { return nil }
        return now.addingTimeInterval(s)
    }

    func suggestedEffort(_ w: Workout) -> Int? { effort.suggest(GymStore.record(w)) }
}
