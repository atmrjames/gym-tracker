import Foundation
import SwiftData
import UserNotifications
import GymCore
import GymStore

extension Workout {
    var status: WorkoutStatus { WorkoutStatus(rawValue: statusRaw) ?? .planned }

    /// Sets in the order they're done: blocks in order; supersets and circuits round by round.
    var executionOrder: [WorkoutSet] {
        orderedBlocks.flatMap { block -> [WorkoutSet] in
            let entries = block.orderedExercises
            if block.kindRaw == BlockType.single.rawValue { return entries.flatMap(\.orderedSets) }
            let rounds = Set(entries.flatMap { $0.orderedSets.map(\.roundNo) }).sorted()
            return rounds.flatMap { r in entries.flatMap { $0.orderedSets.filter { $0.roundNo == r } } }
        }
    }

    var nextSet: WorkoutSet? { executionOrder.first { $0.status == .planned } }
}

extension WorkoutSet {
    var status: SetStatus { SetStatus(rawValue: statusRaw) ?? .planned }

    /// Logged as a time: the exercise is measured by time, or the plan gave this set a duration and no reps
    /// (a 60 s mobility drill on an exercise the library measures in reps).
    var isTimed: Bool {
        let m = workoutExercise?.measurement
        return m == .duration || m == .durationDistance || (targetDurationS != nil && targetRepsMin == nil && reps == nil)
    }

    /// RestS from the plan; blank uses the exercise's default, else 90 s working, 60 s otherwise; 0 means none.
    var restSeconds: Int {
        restS ?? workoutExercise?.exercise?.defaultRestS ?? (kind == .working ? 90 : 60)
    }
}

extension WorkoutExercise {
    var measurement: GymCore.Measurement {
        exercise.flatMap { GymCore.Measurement(rawValue: $0.measurementRaw) } ?? .repsWeight
    }

    /// Working sets from the most recent finished workout with this exercise.
    func lastTime(excluding current: Workout?) -> (date: Date?, sets: [WorkoutSet]) {
        guard let exercise else { return (nil, []) }
        let previous = (exercise.uses ?? [])
            .filter { $0.block?.workout !== current && $0.block?.workout?.status == .completed }
            .max { ($0.block?.workout?.startedAt ?? .distantPast) < ($1.block?.workout?.startedAt ?? .distantPast) }
        let sets = previous?.orderedSets.filter { $0.status == .completed && $0.kind == .working } ?? []
        return (previous?.block?.workout?.startedAt, sets)
    }
}

/// Everything that changes a workout while training. Each change is saved at once, so a killed app resumes
/// exactly where it was (spec: crash-safe resume).
@MainActor
enum Session {
    static let feedbackTags = ["Pain", "Reduced range", "Compensation", "Stopped early", "Good technique"]

    static func start(_ workout: Workout, _ context: ModelContext) {
        workout.statusRaw = WorkoutStatus.active.rawValue
        workout.startedAt = .now
        save(context)
        LiveWorkout.update(workout)
        WatchLink.shared.start(workout)
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func log(_ set: WorkoutSet, reps: Int?, weightKg: Double?, durationS: Double?, distanceM: Double?,
                    in workout: Workout, _ context: ModelContext) {
        let previous = workout.executionOrder.filter { $0.status == .completed }.compactMap(\.loggedAt).max()
        set.reps = reps
        set.weightKg = weightKg
        set.durationS = durationS
        set.distanceM = distanceM
        set.startedAt = [workout.restEndsAt, previous].compactMap { $0 }.max() ?? workout.startedAt
        set.loggedAt = .now
        set.statusRaw = SetStatus.completed.rawValue
        startRest(seconds: workout.nextSet == nil ? 0 : set.restSeconds, workout)
        save(context)
        LiveWorkout.update(workout)
    }

    static func undo(_ set: WorkoutSet, in workout: Workout, _ context: ModelContext) {
        set.statusRaw = SetStatus.planned.rawValue
        set.loggedAt = nil
        startRest(seconds: 0, workout)
        save(context)
        LiveWorkout.update(workout)
    }

    static func skip(_ set: WorkoutSet, _ skipped: Bool, _ context: ModelContext) {
        set.statusRaw = (skipped ? SetStatus.skipped : .planned).rawValue
        save(context)
        LiveWorkout.update(set.workoutExercise?.block?.workout)
    }

    static func addRest(_ seconds: Int, _ workout: Workout, _ context: ModelContext) {
        let remaining = max(0, (workout.restEndsAt ?? .now).timeIntervalSinceNow)
        startRest(seconds: Int(remaining) + seconds, workout)
        save(context)
        LiveWorkout.update(workout)
    }

    static func skipRest(_ workout: Workout, _ context: ModelContext) {
        startRest(seconds: 0, workout)
        save(context)
        LiveWorkout.update(workout)
    }

    static func end(_ workout: Workout, _ context: ModelContext) {
        for set in workout.executionOrder where set.status == .planned { set.statusRaw = SetStatus.skipped.rawValue }
        workout.statusRaw = WorkoutStatus.completed.rawValue
        workout.endedAt = .now
        startRest(seconds: 0, workout)
        save(context)
        LiveWorkout.update(workout)
        Exporter.shared.schedule()
        Task { await HealthWorkout.save(workout, context) }
    }

    static func setEffort(rir: Int?, _ entry: WorkoutExercise, _ context: ModelContext) {
        entry.effortRPE = rir.map { Double(10 - $0) }   // RIR is shown; RPE is stored (spec section 6)
        save(context)
    }

    static func toggle(tag: String, _ entry: WorkoutExercise, _ context: ModelContext) {
        if let i = entry.feedbackTags.firstIndex(of: tag) { entry.feedbackTags.remove(at: i) } else { entry.feedbackTags.append(tag) }
        save(context)
    }

    private static func startRest(seconds: Int, _ workout: Workout) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ["rest"])
        guard seconds > 0 else { workout.restEndsAt = nil; return }
        workout.restEndsAt = Date.now.addingTimeInterval(TimeInterval(seconds))
        let content = UNMutableNotificationContent()
        content.title = "Rest done"
        content.body = workout.nextSet.map { "Next: \($0.workoutExercise?.exerciseName ?? "next set")" } ?? ""
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: TimeInterval(seconds), repeats: false)
        center.add(UNNotificationRequest(identifier: "rest", content: content, trigger: trigger))
    }

    private static func save(_ context: ModelContext) { try? context.save() }
}
