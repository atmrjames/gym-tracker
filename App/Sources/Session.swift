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
    /// A stretch is ticked off, with no countdown (James, 18 Dec: "Remove timer from stretch exercises").
    var isStretch: Bool {
        let name = workoutExercise?.exerciseName ?? ""
        // The wall sit is a held strength exercise from the physio: its time matters, so it keeps the timer.
        if name.localizedCaseInsensitiveContains("wall sit") { return false }
        return kind == .mobility || Stretches.named(name) != nil
    }

    /// Timed and counted down: timed sets other than stretches.
    var hasCountdown: Bool { isTimed && !isStretch }

    var isTimed: Bool {
        let m = workoutExercise?.measurement
        return m == .duration || m == .durationDistance || (targetDurationS != nil && targetRepsMin == nil && reps == nil)
    }

    /// The top of the planned rep range: what the reps box starts at and the bar logs (James, 15 Dec).
    var targetRepsTop: Int? { targetRepsMax ?? targetRepsMin }

    /// RestS from the plan; blank uses the exercise's default, else 90 s working, 60 s otherwise; 0 means none.
    var restSeconds: Int { restS ?? defaultRestSeconds }

    var defaultRestSeconds: Int {
        // One section of a ride runs into the next (James, 26 Dec).
        if isRide, !isLastSection { return 0 }
        return usualRestSeconds
    }

    private var usualRestSeconds: Int { workoutExercise?.exercise?.defaultRestS ?? (kind == .working ? 90 : 60) }
}

extension WorkoutExercise {
    var measurement: GymCore.Measurement {
        exercise.flatMap { GymCore.Measurement(rawValue: $0.measurementRaw) } ?? .repsWeight
    }

    /// Working sets from the most recent finished workout with this exercise.
    func lastTime(excluding current: Workout?) -> (date: Date?, sets: [WorkoutSet]) {
        guard let exercise else { return (nil, []) }
        // The same equipment's last time, for an exercise done several ways (dumbbell kg isn't stack kg).
        let previous = (exercise.uses ?? [])
            .filter { $0.block?.workout !== current && $0.block?.workout?.status == .completed }
            .filter { equipment == nil || $0.equipment == nil || $0.equipment == equipment }
            .max { ($0.block?.workout?.startedAt ?? .distantPast) < ($1.block?.workout?.startedAt ?? .distantPast) }
        let sets = previous?.orderedSets.filter { $0.status == .completed && $0.kind == .working } ?? []
        return (previous?.block?.workout?.startedAt, sets)
    }
}

/// Everything that changes a workout while training. Each change is saved at once, so a killed app resumes
/// exactly where it was (spec: crash-safe resume).
@MainActor
enum Session {
    static let feedbackTags = ["Pain", "Reduced range", "Compensation", "Stopped early", "Slow", "Forced reps", "Good technique"]

    /// Rest lengths offered when tapping a rest.
    static let restChoices = [0, 30, 45, 60, 75, 90, 105, 120, 150, 180, 240, 300]

    /// Picks the equipment an exercise done several ways is being done with; its weight mode follows (per hand for
    /// dumbbell pairs, stack for a station) (James, 19 Dec).
    static func setEquipment(_ option: EquipmentOption, entry: WorkoutExercise, _ context: ModelContext) {
        entry.equipment = option.label
        if let mode = option.weightMode { entry.weightModeRaw = mode.rawValue }
        try? context.save()
    }

    /// Sets the rest after every planned set of the exercise: its working sets, or its ramps and warm-ups.
    static func setRest(_ seconds: Int, entry: WorkoutExercise, ramps: Bool, _ context: ModelContext) {
        for set in entry.orderedSets where set.status == .planned && (set.kind != .working) == ramps { set.restS = seconds }
        save(context)
    }

    /// The floating bar's Log: the next set at what's typed for it, else its target. A timed set starts its
    /// countdown instead. Also used by the Live Activity and AirPods.
    static func logNext(_ workout: Workout, _ context: ModelContext) {
        if workout.status == .active, workout.pausedAt != nil { PauseNudge.shared.nudge(); return }
        guard workout.status == .active, let set = workout.nextSet else { return }
        if set.hasCountdown {
            Countdown.shared.start(set, seconds: set.durationS ?? set.targetDurationS ?? 60, in: workout, context)
            return
        }
        if firstSide(set, in: workout, context) { return }
        logAtTarget(set, in: workout, context)
    }

    /// An each-side exercise with a rest between sides (James, 18 Dec: 1 min between sides on the RDLs): the first
    /// Log only marks the first side done and starts that rest; the second logs the set.
    static func restsBetweenSides(_ set: WorkoutSet) -> Bool {
        guard let entry = set.workoutExercise, !set.isTimed, (entry.sideRestS ?? 0) > 0 else { return false }
        return (entry.sideModeRaw ?? entry.exercise?.sideModeRaw) == SideMode.eachSide.rawValue
    }

    /// "Side 1" or "Side 2" on the Log button when the sides have a rest between them, or a timed hold is done
    /// one side at a time.
    static func sideLabel(_ set: WorkoutSet) -> String? {
        restsBetweenSides(set) || timedEachSide(set) ? (set.firstSideAt == nil ? "Side 1" : "Side 2") : nil
    }

    /// A timed hold done one side at a time (single-leg wall sit): one countdown per side in each set (James, 20 Dec).
    static func timedEachSide(_ set: WorkoutSet) -> Bool {
        guard set.hasCountdown, let entry = set.workoutExercise else { return false }
        return (entry.sideModeRaw ?? entry.exercise?.sideModeRaw) == SideMode.eachSide.rawValue
    }

    /// Marks the first side done and starts the rest between sides, if this set has one still to come.
    static func firstSide(_ set: WorkoutSet, in workout: Workout, _ context: ModelContext) -> Bool {
        guard restsBetweenSides(set), set.firstSideAt == nil, let rest = set.workoutExercise?.sideRestS else { return false }
        undoPoint = UndoPoint(set, in: workout)
        set.firstSideAt = .now
        startRest(seconds: rest, workout)
        save(context)
        LiveWorkout.update(workout)
        return true
    }

    /// Sets the rest between sides for an exercise.
    static func setSideRest(_ seconds: Int, entry: WorkoutExercise, _ context: ModelContext) {
        entry.sideRestS = seconds > 0 ? seconds : nil
        save(context)
    }

    static func logAtTarget(_ set: WorkoutSet, in workout: Workout, _ context: ModelContext) {
        let timed = set.isTimed
        Session.log(set, reps: timed ? nil : (set.reps ?? set.targetRepsTop),
                    weightKg: set.weightKg ?? set.targetWeightKg,
                    durationS: timed ? (set.durationS ?? set.targetDurationS) : nil, distanceM: nil,
                    repsRight: set.workoutExercise?.logsEachSide == true ? set.repsRight ?? set.reps ?? set.targetRepsTop : nil,
                    weightKgRight: set.workoutExercise?.logsEachSide == true ? set.weightKgRight ?? set.weightKg ?? set.targetWeightKg : nil,
                    in: workout, context)
    }

    /// The exercise just finished that has no RIR yet, for the floating bar to ask (James, 14 Dec).
    static func awaitingRIR(_ workout: Workout) -> WorkoutExercise? {
        // Off in Settings, or passed over for this exercise (James, 18 Dec).
        guard UserDefaults.standard.object(forKey: "workout.askRIR") as? Bool ?? true else { return nil }
        let done = workout.executionOrder.filter { $0.status == .completed }
        guard let last = done.max(by: { ($0.loggedAt ?? .distantPast) < ($1.loggedAt ?? .distantPast) }),
              let entry = last.workoutExercise,
              entry.orderedSets.allSatisfy({ $0.status != .planned }),
              entry.orderedSets.contains(where: { $0.status == .completed && $0.kind == .working }),
              entry.effortRPE == nil, !entry.isRide, !RIRSkips.ids.contains(entry.persistentModelID) else { return nil }
        return entry
    }

    /// The exercise last finished, once its RIR is in.
    static func rated(_ workout: Workout) -> WorkoutExercise? { justRated(workout).flatMap { $0.effortRPE == nil ? nil : $0 } }

    /// The exercise last finished, once it has an RIR or quick notes to show.
    static func justRated(_ workout: Workout) -> WorkoutExercise? {
        let last = workout.executionOrder.filter { $0.status == .completed }
            .max { ($0.loggedAt ?? .distantPast) < ($1.loggedAt ?? .distantPast) }
        guard let entry = last?.workoutExercise, entry.orderedSets.allSatisfy({ $0.status != .planned }),
              !feedbackText(entry).isEmpty else { return nil }
        return entry
    }

    /// "RIR 2", or "RIR 4+".
    static func rirText(_ rpe: Double) -> String {
        let rir = Int(10 - rpe)
        return "RIR " + (rir >= 4 ? "4+" : "\(rir)")
    }

    /// What was picked for an exercise: its RIR (each side's), then the quick notes.
    static func feedbackText(_ entry: WorkoutExercise) -> [String] {
        let sides = entry.logsEachSide
        return [entry.effortRPE.map { rirText($0) + (sides ? " L" : "") },
                sides ? entry.effortRPERight.map { rirText($0) + " R" } : nil].compactMap { $0 } + entry.feedbackTags
    }

    static func start(_ workout: Workout, _ context: ModelContext) {
        // The plan's length from his real pace per set and changeover, not the plan's guess (Claude, 20 Dec), so the
        // summary and Claude can set planned against actual.
        if let m = Estimates.shared.minutesLeft(workout) { workout.estimatedMinutes = m }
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
        undoPoint = UndoPoint(set, in: workout)   // before its timer is stopped
        if Countdown.shared.setID == set.uid { Countdown.shared.cancel() }   // logged another way: no "Time" alert later
        let previous = workout.executionOrder.filter { $0.status == .completed }.compactMap(\.loggedAt).max()
        set.reps = reps
        set.weightKg = weightKg
        set.repsRight = repsRight
        set.weightKgRight = weightKgRight
        set.durationS = durationS
        // A timed set on a connected treadmill, bike or rower takes the distance it covered (James, 15 Dec).
        set.distanceM = distanceM ?? (set.isTimed && MachineLink.shared.isConnected ? MachineLink.shared.distanceSinceMark() : nil)
        if set.isRide {
            if let ride = RideLog(set.rideRaw), let durationS {
                // Averages over the section; the changes themselves stay in rideRaw for the chart.
                set.resistanceLevel = ride.averageLevel(duration: durationS) ?? set.nowLevel
                set.cadenceRpm = ride.averageRpm(duration: durationS) ?? set.cadenceRpm
            } else {
                set.resistanceLevel = set.nowLevel
            }
        // A connected bike or rower's level and cadence too (Claude, 20 Dec: compare indoor Zone 2 over time).
        } else if set.isTimed, MachineLink.shared.isConnected, let r = MachineLink.shared.reading {
            set.resistanceLevel = r.resistance ?? set.resistanceLevel
            set.cadenceRpm = r.cadence ?? set.cadenceRpm
        }
        MachineLink.shared.mark()
        // Rest ends when it ends, or when the next set is logged early: never after the set itself.
        let now = Date.now
        set.startedAt = ([workout.restEndsAt, previous].compactMap { $0 }.max() ?? workout.startedAt).map { min($0, now) }
        set.loggedAt = now
        set.statusRaw = SetStatus.completed.rawValue
        startRest(seconds: workout.nextSet == nil ? 0 : workout.restAfter(set), workout)
        save(context)
        LiveWorkout.update(workout)
    }

    /// The workout just before a set was logged (or its first side marked done), so undoing it goes back there.
    struct UndoPoint {
        var set: UUID
        var at = Date.now
        var restEnds: Date?
        var firstSideAt: Date?
        var reps: Int?, repsRight: Int?
        var weightKg: Double?, weightKgRight: Double?
        var durationS: Double?, distanceM: Double?
        var startedAt: Date?
        var level: Double?, rpm: Double?
        var ride: String?
        var timer: Countdown.Saved?

        @MainActor init(_ s: WorkoutSet, in workout: Workout) {
            set = s.uid; restEnds = workout.restEndsAt; firstSideAt = s.firstSideAt
            reps = s.reps; repsRight = s.repsRight; weightKg = s.weightKg; weightKgRight = s.weightKgRight
            durationS = s.durationS; distanceM = s.distanceM; startedAt = s.startedAt
            level = s.resistanceLevel; rpm = s.cadenceRpm; ride = s.rideRaw
            timer = Countdown.shared.setID == s.uid ? Countdown.shared.saved : nil
        }
    }
    /// Only the last set logged goes back to exactly where it was.
    static var undoPoint: UndoPoint?

    /// Unlogs a set. Undoing the last one puts the workout back as it was (James, 24 Dec): its timer goes on from the
    /// time it had left, the rest that was running carries on, and a first side already done stays done.
    @discardableResult
    static func undo(_ set: WorkoutSet, in workout: Workout, _ context: ModelContext) -> Bool {
        set.statusRaw = SetStatus.planned.rawValue
        set.loggedAt = nil
        var timed = false
        // The next section of a ride started by itself: stop it, as this one isn't done after all.
        if set.isRide, let on = Countdown.shared.running(in: workout), on !== set, on.workoutExercise === set.workoutExercise {
            Countdown.shared.discard()
        }
        if let p = undoPoint, p.set == set.uid {
            undoPoint = nil
            set.firstSideAt = p.firstSideAt
            set.reps = p.reps; set.repsRight = p.repsRight
            set.weightKg = p.weightKg; set.weightKgRight = p.weightKgRight
            set.durationS = p.durationS; set.distanceM = p.distanceM
            set.startedAt = p.startedAt
            set.resistanceLevel = p.level; set.cadenceRpm = p.rpm; set.rideRaw = p.ride
            startRest(seconds: Int((p.restEnds ?? .distantPast).timeIntervalSinceNow.rounded(.up)), workout)
            // A timer only carries on straight after a slip; undone minutes later, the set starts again.
            if let t = p.timer, Date.now.timeIntervalSince(p.at) < 60 {
                timed = Countdown.shared.restore(t, set, in: workout, context)
            }
        } else {
            set.firstSideAt = nil
            set.unride()
            startRest(seconds: 0, workout)
        }
        save(context)
        LiveWorkout.update(workout)
        return timed
    }

    static func skip(_ set: WorkoutSet, _ skipped: Bool, _ context: ModelContext) {
        if skipped, Countdown.shared.setID == set.uid { Countdown.shared.cancel() }
        set.statusRaw = (skipped ? SetStatus.skipped : .planned).rawValue
        save(context)
        LiveWorkout.update(set.workoutExercise?.block?.workout)
    }

    static func addRest(_ seconds: Int, _ workout: Workout, _ context: ModelContext) {
        let remaining = max(0, (workout.restEndsAt ?? .now).timeIntervalSinceNow)
        startRest(seconds: min(Limits.restS, Int(remaining) + seconds), workout)
        save(context)
        LiveWorkout.update(workout)
    }

    /// The rest between the sides of a timed hold, once its first side is done.
    static func restBetweenSides(_ seconds: Int, _ workout: Workout, _ context: ModelContext) {
        startRest(seconds: seconds, workout)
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
        Countdown.shared.hold()
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["rest"])
        save(context)
        LiveWorkout.update(workout)
        GymActions.syncWidget()
    }

    static func resume(_ workout: Workout, _ context: ModelContext) {
        guard let since = workout.pausedAt else { return }
        let paused = Date.now.timeIntervalSince(since)
        workout.pausedS = (workout.pausedS ?? 0) + paused
        workout.recordPause(from: since, to: .now)
        workout.pausedAt = nil
        Countdown.shared.release()
        if let ends = workout.restEndsAt, ends > since {
            startRest(seconds: Int(ends.timeIntervalSince(since).rounded()), workout)
        }
        save(context)
        LiveWorkout.update(workout)
        GymActions.syncWidget()
    }

    static func end(_ workout: Workout, _ context: ModelContext) {
        if workout.pausedAt != nil { resume(workout, context) }
        Countdown.shared.cancel()
        NowPlayingLog.shared.stop()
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
        // The Watch drops its RIR page once it's given here (James, 18 Dec: it stayed up).
        LiveWorkout.update(entry.block?.workout)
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
        LiveWorkout.update(entry.block?.workout)
    }

    private static func startRest(seconds: Int, _ workout: Workout) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ["rest"])
        // A rest or countdown alert already shown is out of date once the workout moves on (James, 15 Dec).
        center.removeDeliveredNotifications(withIdentifiers: ["rest", "countdown"])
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
    @ObservationIgnored private var leadInTask: Task<Void, Never>?
    /// When the workout was paused with this running: the time left is held until it resumes.
    private(set) var heldAt: Date?

    func running(in workout: Workout) -> WorkoutSet? {
        guard let setID, let pending, pending.workout === workout, pending.set.status == .planned, pending.set.uid == setID else { return nil }
        return pending.set
    }

    /// The set's length, kept so tapping the 3, 2, 1 can start it at once.
    private(set) var seconds: Double = 0

    /// After a 3, 2, 1 lead-in (tap it to skip: startNow).
    func start(_ set: WorkoutSet, seconds: Double, leadIn: Double = 3, following: Bool = false, in workout: Workout, _ context: ModelContext) {
        cancel()
        guard seconds > 0 else { return }
        let id = set.uid
        setID = id
        self.seconds = seconds
        started = Date.now.addingTimeInterval(leadIn)
        ends = Date.now.addingTimeInterval(leadIn + seconds)
        MachineLink.shared.mark()   // a connected machine's distance for this set counts from here
        pending = (set, workout, context)
        if set.isRide {
            set.resistanceLevel = set.nowLevel
            set.rideRaw = RideLog([.init(at: 0, level: set.resistanceLevel, rpm: set.cadenceRpm)]).text
        }
        Session.skipRest(workout, context)
        // The section before has just buzzed for its end: no start buzz on top of it.
        run(leadIn: leadIn, resumed: following)
    }

    /// A running timer's place, to go back to after a set logged by accident.
    struct Saved {
        var seconds: Double
        /// Time to the start (more than 0 during the 3, 2, 1) and to zero, when it was stopped.
        var toStart: TimeInterval
        var toEnd: TimeInterval
    }

    var saved: Saved? {
        guard let started, let ends else { return nil }
        let at = heldAt ?? .now
        return Saved(seconds: seconds, toStart: started.timeIntervalSince(at), toEnd: ends.timeIntervalSince(at))
    }

    /// Carries a stopped timer on from where it was. False when it had already run out.
    func restore(_ s: Saved, _ set: WorkoutSet, in workout: Workout, _ context: ModelContext) -> Bool {
        guard s.toEnd > 0.5 else { return false }
        cancel()
        setID = set.uid
        seconds = s.seconds
        started = Date.now.addingTimeInterval(s.toStart)
        ends = Date.now.addingTimeInterval(s.toEnd)
        pending = (set, workout, context)
        if workout.pausedAt != nil { heldAt = .now } else { run(leadIn: max(0, s.toStart).rounded(.up), resumed: true) }
        return true
    }

    /// Seconds done of the set being timed; nil when it isn't this one.
    func elapsed(of set: WorkoutSet) -> Double? {
        guard setID == set.uid, let started else { return nil }
        return max(0, (heldAt ?? .now).timeIntervalSince(started))
    }

    /// A longer or shorter section, while it runs (James, 26 Dec). It never cuts below the next 5 s.
    func extend(by change: Double) {
        guard pending != nil, let ends, let started else { return }
        let now = heldAt ?? .now
        let to = min(max(ends.addingTimeInterval(change), max(now, started).addingTimeInterval(5)), started.addingTimeInterval(Double(Limits.durationS)))
        seconds += to.timeIntervalSince(ends)
        self.ends = to
        guard heldAt == nil else { return }
        stopClock()
        run(leadIn: max(0, started.timeIntervalSinceNow).rounded(.up), resumed: true)
    }

    /// Stopped and thrown away: a ride's section goes back to the level it began at.
    func discard() {
        let set = pending?.set
        set?.unride()
        cancel()
    }

    /// A connected bike's own level and cadence, noted as they change.
    func machine(_ r: MachineReading) {
        guard let pending, pending.set.isRide, heldAt == nil, let started, started <= .now else { return }
        let last = RideLog(pending.set.rideRaw)?.points.last
        let level = r.resistance.flatMap { $0 == last?.level ? nil : $0 }
        // A cadence wanders all the time: noted when it has moved by 3 or more, 5 s after the last.
        var rpm: Double?
        if let c = r.cadence, last?.rpm.map({ abs($0 - c) >= 3 }) ?? true, (elapsed(of: pending.set) ?? 0) - (last?.at ?? 0) >= 5 { rpm = c.rounded() }
        if level != nil || rpm != nil { Session.changeRide(pending.set, level: level, rpm: rpm, pending.context) }
    }

    /// Pausing the workout holds the timer, as it does the rest: it must not run out and log a set while paused.
    func hold() {
        guard pending != nil, heldAt == nil else { return }
        heldAt = .now
        stopClock()
    }

    func release() {
        guard let held = heldAt, let started, let ends else { return }
        let paused = Date.now.timeIntervalSince(held)
        heldAt = nil
        self.started = started.addingTimeInterval(paused)
        self.ends = ends.addingTimeInterval(paused)
        run(leadIn: max(0, started.timeIntervalSince(held)).rounded(.up), resumed: true)
    }

    /// The alert, the 3, 2, 1 and the logging at zero, from now to the end.
    private func run(leadIn: Double, resumed: Bool = false) {
        guard let pending, let ends, let id = setID else { return }
        let total = max(0.1, ends.timeIntervalSinceNow)
        let content = UNMutableNotificationContent()
        content.title = "Time"
        content.body = "\(pending.set.workoutExercise?.exerciseName ?? "Set") done"
        // Riding on with the phone locked: what to change to.
        if pending.set.isRide, let next = pending.workout.executionOrder.drop(while: { $0 !== pending.set }).dropFirst().first(where: { $0.status == .planned }),
           next.workoutExercise === pending.set.workoutExercise {
            content.title = "Next section"
            content.body = SetRow.target(next)
        }
        content.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(
            identifier: "countdown", content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: total, repeats: false)))
        if leadIn > 0 {
            // Cancelled by startNow, so tapping the 3, 2, 1 doesn't leave its haptics ticking on.
            leadInTask = Task {
                // A longer lead-in (the rest between sides) taps only for its last 3 s.
                if leadIn > 3 { try? await Task.sleep(for: .seconds(leadIn - 3)); if Task.isCancelled { return } }
                for _ in 0..<min(3, Int(leadIn)) {
                    TimerTaps.tick()
                    try? await Task.sleep(for: .seconds(1))
                    if Task.isCancelled { return }
                }
                TimerTaps.start()
            }
        } else if !resumed {
            TimerTaps.start()
        }
        task = Task { [weak self] in
            try? await Task.sleep(for: .seconds(total))
            guard !Task.isCancelled else { return }
            self?.finish(id)
        }
    }

    /// Logs the set: the full time at zero, or the time so far when stopped early.
    /// Skips the rest of the 3, 2, 1.
    func startNow() {
        guard let pending, let started, started > .now else { return }
        start(pending.set, seconds: seconds, leadIn: 0, in: pending.workout, pending.context)
        LiveWorkout.update(pending.workout)   // the Watch's countdown skips its 3, 2, 1 too
    }

    func finish(_ id: UUID? = nil) {
        guard let pending, let started, let ends, id == nil || id == setID else { return }
        let late = id == nil || heldAt != nil ? 0 : max(0, Date.now.timeIntervalSince(ends))
        // Log during the 3, 2, 1 logs it as planned, at its full time; it used to log nothing (James, 18 Dec).
        let inLeadIn = started > (heldAt ?? .now)
        let seconds = inLeadIn ? self.seconds.rounded() : max(0, min(heldAt ?? .now, ends).timeIntervalSince(started)).rounded()
        // The strong buzz is for time being up; Log pressed early gets the ordinary tap.
        let done = { if id != nil { TimerTaps.end() } else { UINotificationFeedbackGenerator().notificationOccurred(.success) } }
        // One side done of a hold done side by side: the other side's countdown waits for Start (James, 24 Dec: it
        // ran straight on), after any rest between sides. The set is logged after the second side.
        if Session.timedEachSide(pending.set), pending.set.firstSideAt == nil, pending.set.status == .planned {
            pending.set.firstSideAt = .now
            cancel()
            done()
            Session.restBetweenSides(pending.set.workoutExercise?.sideRestS ?? 0, pending.workout, pending.context)
            return
        }
        done()
        guard pending.set.status == .planned, seconds > 0 else { cancel(); return }
        // Logging stops the timer, once it has noted where it was in case the log is undone.
        Session.log(pending.set, reps: nil, weightKg: pending.set.weightKg ?? pending.set.targetWeightKg, durationS: seconds,
                    distanceM: nil, in: pending.workout, pending.context)
        Session.rideOn(after: pending.set, late: late, in: pending.workout, pending.context)
    }

    /// Time left on the set itself: the full length during the 3, 2, 1, so a row never shows 3 s more than
    /// was set (James, 16 Dec).
    func remaining(at date: Date = .now) -> Double? {
        guard let ends else { return nil }
        return max(0, min(seconds, ends.timeIntervalSince(heldAt ?? date)))
    }

    func cancel() {
        let workout = pending?.workout
        stopClock()
        heldAt = nil
        setID = nil
        started = nil
        ends = nil
        pending = nil
        // The Lock Screen shows the countdown too (James, 20 Dec): take it off there.
        if let workout { LiveWorkout.update(workout) }
    }

    private func stopClock() {
        task?.cancel()
        task = nil
        leadInTask?.cancel()
        leadInTask = nil
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["countdown"])
    }
}

/// Trying to log while the workout is paused: a haptic, and the paused banner shakes to say why (James, 16 Dec).
@MainActor @Observable
final class PauseNudge {
    static let shared = PauseNudge()
    private(set) var count = 0

    func nudge() {
        UINotificationFeedbackGenerator().notificationOccurred(.error)
        count += 1
    }
}

/// Sensible ceilings for what can be typed or picked (James, 16 Dec).
enum Limits {
    static let reps = 100
    static let weightKg = 500.0
    static let durationS = 120 * 60   // long cardio sets, 60-90 min (Claude, 20 Dec)
    static let restS = 10 * 60
}


extension WorkoutExercise {
    /// A warning when a weight is more than the equipment has (James, 18 Dec). Never blocks the log.
    func overloadNote(_ kg: Double?) -> String? {
        guard let kg, let most = heaviestLoadKg, kg > most + 0.01 else { return nil }
        let kit = (exercise?.equipment ?? []).filter { !$0.availableKg.isEmpty }
        let perHand = kit.contains(where: \.perSide) && (weightModeRaw ?? exercise?.weightModeRaw) == WeightMode.perSide.rawValue
        let names = kit.map(\.name).joined(separator: ", ")
        return "\(Fmt.kg(kg)) is more than the \(names) go to (\(Fmt.kg(most))\(perHand ? " per hand" : "")). Different equipment? Swap the exercise."
    }
}

/// Exercises whose RIR was passed over this session; they can still be rated in the list.
@MainActor enum RIRSkips { static var ids: Set<PersistentIdentifier> = [] }
