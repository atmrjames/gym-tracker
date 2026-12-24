import Foundation
import HealthKit
import SwiftData
import GymCore
import GymStore

/// The iPhone's half of the Watch workout. Starting a workout asks the Watch to start a HealthKit session (it
/// records heart rate and calories and saves the Health workout), which it mirrors back here. Sets logged on
/// either device are applied to the app's workout here, and the Watch gets a fresh snapshot after every change.
/// Without a Watch the iPhone carries on alone and saves the Health workout itself (HealthWorkout).
@MainActor @Observable
final class WatchLink: NSObject {
    static let shared = WatchLink()

    private(set) var heartRate: Double? {
        didSet { if let heartRate { readings.append(.init(date: .now, bpm: heartRate)); readings.removeAll { $0.date < .now.addingTimeInterval(-900) } } }
    }
    /// Active calories so far, while the Watch runs the workout (James, 24 Dec).
    private(set) var calories: Double?
    /// Heart rate since the workout ended, while the Watch still measures it.
    private(set) var recovery: [HeartRate.Reading] = []
    private var ended: (uid: UUID, at: Date)?
    /// The last 15 minutes of live heart rate, for the rolling chart (James, 18 Dec).
    private(set) var readings: [HeartRate.Reading] = []
    private(set) var connected = false
    private var session: HKWorkoutSession?
    /// Held strongly: the mirrored builder's delegate is weak and nothing else keeps the builder alive.
    private var builder: HKLiveWorkoutBuilder?
    private let recordedKey = "watch.recorded"

    /// At launch, before anything else, so a mirrored session is caught even when it relaunches the app.
    func listen() {
        HealthWorkout.store.workoutSessionMirroringStartHandler = { session in
            Task { @MainActor in WatchLink.shared.attach(session) }
        }
    }

    /// Asks the Watch to start; if there's no Watch app or it can't be reached, the workout simply runs on the iPhone.
    func start(_ workout: Workout) {
        Task {
            guard await HealthWorkout.authorise() else { return }
            let configuration = HKWorkoutConfiguration()
            configuration.activityType = .functionalStrengthTraining
            configuration.locationType = .indoor
            try? await HealthWorkout.store.startWatchApp(toHandle: configuration)
        }
    }

    /// The Watch recorded this workout, so it saves the Health workout and the iPhone only links to it.
    func recorded(_ uid: UUID) -> Bool {
        (UserDefaults.standard.stringArray(forKey: recordedKey) ?? []).contains(uid.uuidString)
    }

    /// Sends the workout as it now stands; a finished workout also ends the Watch's session.
    func update(_ workout: Workout) {
        guard let session else { return }
        send(.snapshot(Self.snapshot(workout)))
        if workout.status == .completed, let end = workout.endedAt {
            if ended?.uid != workout.uid {
                ended = (workout.uid, end)
                recovery = readings.filter { $0.date > end.addingTimeInterval(-10) }
            }
            Task {
                // The Watch keeps measuring heart rate for 3 minutes after the end and then ends the session itself
                // (James, 20 Dec); this only ends it if the Watch never does.
                try? await Task.sleep(for: .seconds(200))
                if session.state != .ended { session.end() }
            }
        }
    }

    private func attach(_ session: HKWorkoutSession) {
        self.session = session
        session.delegate = self
        let builder = session.associatedWorkoutBuilder()
        builder.delegate = self
        self.builder = builder
        connected = true
        guard let workout = activeWorkout() else { return }
        if ended != nil { ended = nil; recovery = []; calories = nil }
        var recorded = UserDefaults.standard.stringArray(forKey: recordedKey) ?? []
        if !recorded.contains(workout.uid.uuidString) {
            recorded = Array((recorded + [workout.uid.uuidString]).suffix(50))
            UserDefaults.standard.set(recorded, forKey: recordedKey)
        }
        update(workout)
    }

    private func activeWorkout() -> Workout? {
        guard let context = AppStore.container?.mainContext else { return nil }
        return try? context.fetch(FetchDescriptor<Workout>(predicate: #Predicate { $0.statusRaw == "active" })).first
    }

    /// A tap on the Watch: confirms a nod with the voice off.
    func buzz(success: Bool) { send(.haptic(success: success)) }

    private func send(_ message: WatchMessage) {
        guard let session, let data = message.data else { return }
        Task { try? await session.sendToRemoteWorkoutSession(data: data) }
    }

    /// Whether heart rate after this workout is still coming in from the Watch.
    func recovering(_ workout: Workout) -> Bool { ended?.uid == workout.uid && session != nil }

    /// Keeps the heart rate after the workout with it: Health can take a while to have it on the iPhone.
    private func saveRecovery() {
        guard let ended, !recovery.isEmpty, let context = AppStore.container?.mainContext else { return }
        let uid = ended.uid
        guard let w = try? context.fetch(FetchDescriptor<Workout>(predicate: #Predicate { $0.uid == uid })).first else { return }
        w.recoveryRaw = HeartRateRecovery.encode(recovery, end: ended.at)
        try? context.save()
    }

    private func beat(_ bpm: Double) {
        heartRate = bpm
        guard let ended, Date.now < ended.at.addingTimeInterval(HeartRateRecovery.seconds + 10) else { return }
        // Two ways in (the Watch's messages and the mirrored session): one reading a few seconds is enough.
        if let last = recovery.last, Date.now.timeIntervalSince(last.date) < 3 { return }
        recovery.append(.init(date: .now, bpm: bpm))
        saveRecovery()
    }

    private func receive(_ message: WatchMessage) {
        // These carry on after the workout ends, when there's no active one.
        switch message {
        case let .heartRate(bpm): beat(bpm); return
        case let .calories(kcal): if ended == nil { calories = kcal }; return
        default: break
        }
        guard let context = AppStore.container?.mainContext, let workout = activeWorkout() else { return }
        func set(_ id: UUID) -> WorkoutSet? { workout.executionOrder.first { $0.uid == id } }
        switch message {
        case let .log(id, reps, kg, seconds, at):
            // Already logged, or paused (no changes while paused, James 15 Dec): resend the state instead.
            guard let s = set(id), s.status == .planned, workout.pausedAt == nil else { update(workout); return }
            // The Watch sends a log again until it sees it applied: a repeat of the tap that started the side rest
            // isn't the second side.
            if let first = s.firstSideAt, at <= first { update(workout); return }
            // The first side, when the sides have a rest between them (James, 18 Dec).
            if workout.nextSet === s, Session.firstSide(s, in: workout, context) { update(workout); return }
            Session.log(s, reps: reps, weightKg: kg, durationS: seconds, distanceM: nil, in: workout, context)
            s.loggedAt = at
            try? context.save()
        case let .skip(id):
            guard let s = set(id), s.status == .planned else { update(workout); return }
            Session.skip(s, true, context)
        case let .addRest(seconds): Session.addRest(seconds, workout, context)
        case .skipRest: Session.skipRest(workout, context)
        case .pause: Session.pause(workout, context); update(workout)
        case .resume: Session.resume(workout, context); update(workout)
        case let .end(rpe):
            if let rpe { workout.sessionRPE = rpe }
            Session.end(workout, context)
        case let .startCountdown(id):
            if let s = set(id), s.status == .planned, Countdown.shared.setID != id {
                Countdown.shared.start(s, seconds: s.durationS ?? s.targetDurationS ?? 60, in: workout, context)
            }
        case let .stopCountdown(log):
            if log { Countdown.shared.finish() } else { Countdown.shared.cancel() }
            update(workout)
        case let .rir(id, value):
            if let entry = set(id)?.workoutExercise { Session.setEffort(rir: value, right: false, entry, context) }
            update(workout)
        case let .tag(id, tag):
            if let entry = set(id)?.workoutExercise { Session.toggle(tag: tag, entry, context) }
            update(workout)
        case .snapshot, .haptic, .heartRate, .calories: break
        }
    }

    static func snapshot(_ w: Workout) -> WatchSnapshot {
        let order = w.executionOrder
        let rests = w.restsAfter()
        // Last time's first working set, looked up once per exercise: it walks the exercise's whole history, and
        // doing it twice for every set on every change made a long plan slow (14 Dec freeze).
        var lastFirst: [PersistentIdentifier: WorkoutSet?] = [:]
        func last(_ entry: WorkoutExercise?) -> WorkoutSet? {
            guard let entry else { return nil }
            if let hit = lastFirst[entry.persistentModelID] { return hit }
            let found = entry.lastTime(excluding: w).sets.first
            lastFirst[entry.persistentModelID] = found
            return found
        }
        let sets = order.map { s -> WatchSet in
            let entry = s.workoutExercise
            let siblings = entry?.orderedSets ?? []
            let timed = s.isTimed
            let loads = Set((entry?.exercise?.equipment ?? []).flatMap(\.availableKg)).sorted()
            var out = WatchSet(
                id: s.uid, exercise: entry?.exerciseName ?? "",
                label: (s.marker.isEmpty ? "Set" : s.kind.rawValue.capitalized + " set")
                    + " \((siblings.firstIndex { $0 === s } ?? 0) + 1) of \(siblings.count)"
                    + (s.status == .planned && s.firstSideAt != nil ? " · Side 2" : ""),
                target: SetRow.target(s), timed: timed,
                reps: s.reps ?? s.targetRepsTop ?? (s.status == .planned ? last(entry)?.reps : nil),
                kg: s.weightKg ?? s.targetWeightKg ?? (s.status == .planned ? last(entry)?.weightKg : nil),
                seconds: s.durationS ?? s.targetDurationS, restS: rests[s.uid] ?? s.restSeconds,
                status: WatchSet.Status(rawValue: s.statusRaw) ?? .planned,
                precaution: entry?.exercise?.precautions, loads: loads,
                symbol: entry?.exercise?.exerciseClass.symbol(name: entry?.exerciseName ?? ""))
            out.countdown = s.hasCountdown
            return out
        }
        return WatchSnapshot(workoutID: w.uid, name: w.title, startedAt: w.startedAt ?? .now, restEnds: w.restEndsAt,
                             ended: w.status == .completed, sets: sets, paused: w.pausedAt != nil,
                             test: w.isTest ? true : nil, clockStart: w.clockStart,
                             pausedElapsed: w.pausedAt != nil ? w.elapsed() : nil,
                             countdown: Countdown.shared.running(in: w).flatMap { s in
                                 Countdown.shared.started.flatMap { a in Countdown.shared.ends.map { WatchCountdown(set: s.uid, starts: a, ends: $0) } }
                             },
                             rir: Session.awaitingRIR(w).flatMap { e in
                                 e.orderedSets.last { $0.status == .completed }.map {
                                     WatchRIR(set: $0.uid, exercise: e.exerciseName, tags: Session.feedbackTags, chosenTags: e.feedbackTags)
                                 }
                             },
                             rated: Session.rated(w).flatMap { e in
                                 e.orderedSets.last { $0.status == .completed }.map {
                                     WatchRIR(set: $0.uid, exercise: e.exerciseName, tags: Session.feedbackTags, chosenTags: e.feedbackTags,
                                              value: e.effortRPE.map { min(4, Int(10 - $0)) })
                                 }
                             },
                             finishAt: Estimates.shared.finish(w))
    }
}

extension WatchLink: HKWorkoutSessionDelegate {
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
                                    from fromState: HKWorkoutSessionState, date: Date) {
        guard toState == .ended else { return }
        Task { @MainActor in
            let me = WatchLink.shared
            me.session = nil; me.builder = nil; me.connected = false; me.heartRate = nil; me.calories = nil
        }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {}

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didReceiveDataFromRemoteWorkoutSession data: [Data]) {
        let messages = data.compactMap(WatchMessage.decode)
        Task { @MainActor in for m in messages { WatchLink.shared.receive(m) } }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didDisconnectFromRemoteDeviceWithError error: Error?) {
        Task { @MainActor in WatchLink.shared.connected = false }
    }
}

extension WatchLink: HKLiveWorkoutBuilderDelegate {
    nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}

    nonisolated func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) {
        let bpm = HKUnit.count().unitDivided(by: .minute())
        let hr = workoutBuilder.statistics(for: HKQuantityType(.heartRate))?.mostRecentQuantity()?.doubleValue(for: bpm)
        Task { @MainActor in if let hr { WatchLink.shared.beat(hr) } }
    }
}
