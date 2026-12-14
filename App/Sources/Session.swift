import Foundation
import SwiftData
import UIKit
import UserNotifications
import GymCore
import GymStore

extension Workout {
    var status: WorkoutStatus { WorkoutStatus(rawValue: statusRaw) ?? .planned }

    /// Sets in the order they're done (GymCore.ExecutionOrder): single blocks as written; supersets and circuits
    /// round by round, with ramps lined up to finish together, then working sets likewise.
    var executionSteps: [ExecutionOrder.Step<WorkoutSet>] {
        let blocks = orderedBlocks.map { b in
            ExecutionOrder.Block(kind: BlockType(rawValue: b.kindRaw) ?? .single,
                                 exercises: b.orderedExercises.map { (name: $0.exerciseName, sets: $0.orderedSets) })
        }
        return ExecutionOrder.order(blocks, kind: \.kind, round: \.roundNo)
    }

    var executionOrder: [WorkoutSet] { executionSteps.map(\.set) }

    /// Rest after a set. Mid-round in a superset: none, unless the plan gave a working set its own RestS (rest
    /// between superset exercises). End of a round: the set's rest, or the default when the plan wrote 0 because
    /// the row was mid-round before ramps were lined up.
    func restAfter(_ set: WorkoutSet) -> Int { restsAfter()[set.uid] ?? set.restSeconds }

    /// restAfter for every set at once (the Watch snapshot needs them all).
    func restsAfter() -> [UUID: Int] {
        var out: [UUID: Int] = [:]
        let steps = executionSteps
        for step in steps {
            let set = step.set
            if !step.endsRound { out[set.uid] = set.kind == .working ? (set.restS ?? 0) : 0; continue }
            // No rest timer after the workout's last set (James, 14 Dec).
            if step.set === steps.last?.set { out[set.uid] = 0; continue }
            let inGroup = set.workoutExercise?.block.map { $0.kindRaw != BlockType.single.rawValue } ?? false
            out[set.uid] = inGroup && set.restS == 0 ? set.defaultRestSeconds : set.restSeconds
        }
        return out
    }

    /// Ramp-only blocks that ExecutionOrder pulls into the superset after them (same rule): which blocks to hide
    /// and which superset entry shows their sets.
    var carriedRamps: (hidden: Set<PersistentIdentifier>, extra: [PersistentIdentifier: [WorkoutSet]]) {
        var hidden = Set<PersistentIdentifier>()
        var extra: [PersistentIdentifier: [WorkoutSet]] = [:]
        var waiting: [(block: WorkoutBlock, entry: WorkoutExercise)] = []
        for block in orderedBlocks {
            let entries = block.orderedExercises
            if block.kindRaw == BlockType.single.rawValue {
                if entries.count == 1, !entries[0].orderedSets.isEmpty,
                   entries[0].orderedSets.allSatisfy({ $0.kind == .ramp || $0.kind == .warmup }) {
                    waiting.append((block, entries[0]))
                } else {
                    waiting = []
                }
                continue
            }
            for w in waiting {
                guard let target = entries.first(where: { $0.exerciseName.lowercased() == w.entry.exerciseName.lowercased() })
                else { continue }
                hidden.insert(w.block.persistentModelID)
                extra[target.persistentModelID, default: []] += w.entry.orderedSets
            }
            waiting = []
        }
        return (hidden, extra)
    }

    var nextSet: WorkoutSet? { executionOrder.first { $0.status == .planned } }

    /// Where the workout clock counts from: the start, moved on by any time spent paused.
    var clockStart: Date? { startedAt.map { $0.addingTimeInterval(pausedS ?? 0) } }
    /// Workout time so far, less pauses.
    func elapsed(at now: Date = .now) -> TimeInterval {
        guard let clockStart else { return 0 }
        return max(0, (pausedAt ?? endedAt ?? now).timeIntervalSince(clockStart))
    }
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
    var restSeconds: Int { restS ?? defaultRestSeconds }

    var defaultRestSeconds: Int { workoutExercise?.exercise?.defaultRestS ?? (kind == .working ? 90 : 60) }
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
        WorkoutWeather.record(workout, context)
        GymActions.syncWidget()
        ShortcutHooks.run(.start)
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func log(_ set: WorkoutSet, reps: Int?, weightKg: Double?, durationS: Double?, distanceM: Double?,
                    repsRight: Int? = nil, weightKgRight: Double? = nil,
                    in workout: Workout, _ context: ModelContext) {
        let previous = workout.executionOrder.filter { $0.status == .completed }.compactMap(\.loggedAt).max()
        set.reps = reps
        set.weightKg = weightKg
        set.repsRight = repsRight
        set.weightKgRight = weightKgRight
        set.durationS = durationS
        set.distanceM = distanceM
        // Rest ends when it ends, or when the next set is logged early: never after the set itself.
        let now = Date.now
        set.startedAt = ([workout.restEndsAt, previous].compactMap { $0 }.max() ?? workout.startedAt).map { min($0, now) }
        set.loggedAt = now
        set.statusRaw = SetStatus.completed.rawValue
        startRest(seconds: workout.nextSet == nil ? 0 : workout.restAfter(set), workout)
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

    /// Tap the clock: pauses the workout clock (and the Watch's Health session) and holds the rest timer.
    static func pause(_ workout: Workout, _ context: ModelContext) {
        guard workout.status == .active, workout.pausedAt == nil else { return }
        workout.pausedAt = .now
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["rest"])
        save(context)
        LiveWorkout.update(workout)
    }

    static func resume(_ workout: Workout, _ context: ModelContext) {
        guard let since = workout.pausedAt else { return }
        let paused = Date.now.timeIntervalSince(since)
        workout.pausedS = (workout.pausedS ?? 0) + paused
        workout.pausedAt = nil
        if let ends = workout.restEndsAt, ends > since {
            startRest(seconds: Int(ends.timeIntervalSince(since).rounded()), workout)
        }
        save(context)
        LiveWorkout.update(workout)
    }

    static func end(_ workout: Workout, _ context: ModelContext) {
        if workout.pausedAt != nil { resume(workout, context) }
        Countdown.shared.cancel()
        for set in workout.executionOrder where set.status == .planned { set.statusRaw = SetStatus.skipped.rawValue }
        workout.statusRaw = WorkoutStatus.completed.rawValue
        workout.endedAt = .now
        startRest(seconds: 0, workout)
        save(context)
        LiveWorkout.update(workout)
        Exporter.shared.schedule()
        Task { await HealthWorkout.save(workout, context) }
        Task { await ActivityLog.shared.refresh(context.container) }
        GymActions.syncWidget()
        ShortcutHooks.run(.end)
    }

    static func setEffort(rir: Int?, right: Bool = false, _ entry: WorkoutExercise, _ context: ModelContext) {
        let rpe = rir.map { Double(10 - $0) }   // RIR is shown; RPE is stored (spec section 6)
        if right { entry.effortRPERight = rpe } else { entry.effortRPE = rpe }
        save(context)
    }

    /// Log the two sides separately, or together again (each-side exercises only).
    static func toggleEachSide(_ entry: WorkoutExercise, _ context: ModelContext) {
        entry.logsEachSide.toggle()
        if !entry.logsEachSide { entry.effortRPERight = nil }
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

/// A countdown for a timed set (a 60 s plank or mobility drill). When it reaches zero the set is logged at its
/// full time, with a haptic and, if the phone is locked, a notification. Stop logs the time done so far.
@MainActor @Observable
final class Countdown {
    static let shared = Countdown()
    private(set) var setID: UUID?
    private(set) var started: Date?
    private(set) var ends: Date?
    @ObservationIgnored private var pending: (set: WorkoutSet, workout: Workout, context: ModelContext)?
    @ObservationIgnored private var task: Task<Void, Never>?

    func running(in workout: Workout) -> WorkoutSet? {
        guard let setID, let pending, pending.workout === workout, pending.set.status == .planned, pending.set.uid == setID else { return nil }
        return pending.set
    }

    func start(_ set: WorkoutSet, seconds: Double, in workout: Workout, _ context: ModelContext) {
        cancel()
        guard seconds > 0 else { return }
        let id = set.uid
        setID = id
        started = .now
        ends = Date.now.addingTimeInterval(seconds)
        pending = (set, workout, context)
        Session.skipRest(workout, context)
        let content = UNMutableNotificationContent()
        content.title = "Time"
        content.body = "\(set.workoutExercise?.exerciseName ?? "Set") done"
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(
            identifier: "countdown", content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: seconds, repeats: false)))
        task = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.finish(id)
        }
    }

    /// Logs the set: the full time at zero, or the time so far when stopped early.
    func finish(_ id: UUID? = nil) {
        guard let pending, let started, let ends, id == nil || id == setID else { return }
        let seconds = (min(Date.now, ends).timeIntervalSince(started)).rounded()
        cancel()
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        guard pending.set.status == .planned else { return }
        Session.log(pending.set, reps: nil, weightKg: nil, durationS: seconds, distanceM: nil, in: pending.workout, pending.context)
    }

    func cancel() {
        task?.cancel()
        task = nil
        setID = nil
        started = nil
        ends = nil
        pending = nil
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["countdown"])
    }
}
