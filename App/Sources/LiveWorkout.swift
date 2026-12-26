import ActivityKit
import Foundation
import SwiftData
import GymCore
import GymStore

/// Keeps the Lock Screen and Dynamic Island Live Activity in step with the active workout, and logs a set when
/// its Log Set button is tapped.
@MainActor
enum LiveWorkout {
    /// Starts, updates or ends the activity to match the workout. Called after every change Session makes.
    static func update(_ workout: Workout?) {
        if let workout { WatchLink.shared.update(workout); HeadGestures.shared.sync(workout) }
        // What's playing from Music, noted for the summary (James, 20 Dec).
        if let workout, workout.status == .active, let ctx = workout.modelContext { NowPlayingLog.shared.track(workout, ctx) }
        guard let workout, ActivityAuthorizationInfo().areActivitiesEnabled || workout.status != .active else { return }
        let id = workout.uid.uuidString
        let existing = Activity<GymActivityAttributes>.activities.first { $0.attributes.workoutID == id }
        guard workout.status == .active else {
            if let existing { end(existing.id) }
            return
        }
        let content = ActivityContent(state: state(workout), staleDate: nil)
        if let existing {
            let activityID = existing.id
            Task { await updateActivity(activityID, content) }
        } else {
            // One workout at a time: close any left over from a workout that ended while the app wasn't running.
            for old in Activity<GymActivityAttributes>.activities { end(old.id) }
            let attributes = GymActivityAttributes(workoutID: id, workoutName: workout.title, startedAt: workout.startedAt ?? .now)
            _ = try? Activity.request(attributes: attributes, content: content)
        }
    }

    /// On launch: bring the activity back for a workout still in progress, or clear a stale one.
    static func resume(_ context: ModelContext) {
        let active = try? context.fetch(FetchDescriptor<Workout>(predicate: #Predicate { $0.statusRaw == "active" })).first
        if let active { update(active) } else {
            for old in Activity<GymActivityAttributes>.activities { end(old.id) }
        }
    }

    /// Activity isn't Sendable, so it can't be captured by a task or passed out of the main actor. These look the
    /// activity up by ID off the main actor and act on it there.
    private static func end(_ activityID: String) {
        Task { await endActivity(activityID) }
    }

    private nonisolated static func endActivity(_ activityID: String) async {
        if let a = Activity<GymActivityAttributes>.activities.first(where: { $0.id == activityID }) {
            await a.end(nil, dismissalPolicy: .immediate)
        }
    }

    private nonisolated static func updateActivity(_ activityID: String,
                                                   _ content: ActivityContent<GymActivityAttributes.ContentState>) async {
        if let a = Activity<GymActivityAttributes>.activities.first(where: { $0.id == activityID }) {
            await a.update(content)
        }
    }

    static func state(_ w: Workout) -> GymActivityAttributes.ContentState {
        var s = sets(w)
        s.clockStart = w.clockStart
        s.kind = "Gym"
        if Countdown.shared.running(in: w) != nil, Countdown.shared.heldAt == nil {
            s.countdownStarts = Countdown.shared.started
            s.countdownEnds = Countdown.shared.ends
        }
        if w.pausedAt != nil {
            s.pausedElapsed = w.elapsed()
            s.restEnds = nil   // the rest is held too, and starts again with the workout
        }
        return s
    }

    private static func sets(_ w: Workout) -> GymActivityAttributes.ContentState {
        let order = w.executionOrder
        let next = order.first { $0.status == .planned }
        let done = order.filter { $0.status == .completed }.count
        let total = order.filter { $0.status != .skipped }.count
        let then = next.flatMap { n in order.drop { $0 !== n }.dropFirst().first { $0.status == .planned } }
        guard let next, let entry = next.workoutExercise else {
            return .init(setID: nil, exercise: "All sets done", setLabel: "End the workout in the app", target: "",
                         restEnds: w.restEndsAt, then: nil, done: done, total: total)
        }
        return .init(setID: next.uid.uuidString, exercise: entry.exerciseName, setLabel: next.setLabel,
                     target: SetRow.target(next), restEnds: w.restEndsAt,
                     then: then.map { t in
                         let name = t.workoutExercise?.exerciseName ?? ""
                         return "Then " + (name == entry.exerciseName ? SetRow.target(t) : name)
                     },
                     done: done, total: total)
    }

    /// The Log Set button: logs that set at its target (or what was already typed in for it), once.
    static func logFromLiveActivity(setID: String) async {
        guard let container = AppStore.container, let uid = UUID(uuidString: setID) else { return }
        let context = container.mainContext
        guard let set = try? context.fetch(FetchDescriptor<WorkoutSet>(predicate: #Predicate { $0.uid == uid })).first,
              let workout = set.workoutExercise?.block?.workout else { return }
        guard set.status == .planned, workout.status == .active else { update(workout); return }   // already logged
        if workout.nextSet === set, Session.firstSide(set, in: workout, context) { return }
        Session.logAtTarget(set, in: workout, context)
    }
}

extension WorkoutSet {
    /// "Set 2 of 4", "Ramp set 1 of 2"
    var setLabel: String {
        let sets = workoutExercise?.orderedSets ?? []
        if isRide { return "Section \((sets.firstIndex { $0 === self } ?? 0) + 1) of \(sets.count)" }
        return (marker.isEmpty ? "Set" : kind.rawValue.capitalized + " set") + " \((sets.firstIndex { $0 === self } ?? 0) + 1) of \(sets.count)"
    }
}
