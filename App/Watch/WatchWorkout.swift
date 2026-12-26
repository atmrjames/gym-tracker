import Foundation
import HealthKit
import WatchKit

/// The Watch's HealthKit workout session (heart rate, calories, the Health workout), mirrored to the iPhone,
/// which owns the app's workout. Commands not yet confirmed by an iPhone snapshot are kept on disk and sent
/// again, so a dropped connection or an app relaunch loses no sets.
@MainActor @Observable
final class WatchWorkout: NSObject {
    static let shared = WatchWorkout()

    private(set) var snapshot: WatchSnapshot? { didSet { timerTaps() } }
    private(set) var heartRate: Double?
    /// Active calories so far (James, 24 Dec).
    private(set) var calories: Double?
    /// The exercise whose RIR was picked here: its quick notes stay up until Done, or until its rest is over (James,
    /// 24 Dec: they went as soon as the RIR was in).
    private(set) var ratedHere: UUID?
    private(set) var running = false
    private(set) var problem: String?
    private(set) var pending: [WatchMessage] = []
    /// After the workout ends the session keeps measuring heart rate until then, for the post-workout heart rate
    /// (James, 20 Dec); the Health workout itself still ends when he finished.
    private(set) var cooldownUntil: Date?
    @ObservationIgnored private var workoutEnd: Date?

    let store = HKHealthStore()
    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?
    private var lastHeartRateSent = Date.distantPast
    private var lastCaloriesSent = Date.distantPast
    private var isTest = false
    private let pendingURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("pending.json")
    private let snapshotURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("snapshot.json")

    override init() {
        super.init()
        pending = (try? Data(contentsOf: pendingURL)).flatMap { try? JSONDecoder().decode([WatchMessage].self, from: $0) } ?? []
        snapshot = (try? Data(contentsOf: snapshotURL)).flatMap { try? JSONDecoder().decode(WatchSnapshot.self, from: $0) }
    }

    func start(_ configuration: HKWorkoutConfiguration) async {
        guard session == nil else { return }
        let share: Set<HKSampleType> = [HKObjectType.workoutType(), HKQuantityType(.heartRate), HKQuantityType(.activeEnergyBurned)]
        let read: Set<HKObjectType> = [HKObjectType.workoutType(), HKQuantityType(.heartRate), HKQuantityType(.activeEnergyBurned)]
        try? await store.requestAuthorization(toShare: share, read: read)
        do {
            let session = try HKWorkoutSession(healthStore: store, configuration: configuration)
            let builder = session.associatedWorkoutBuilder()
            builder.dataSource = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: configuration)
            attach(session, builder)
            pending = []; snapshot = nil; persist()
            let start = Date()
            session.startActivity(with: start)
            try await builder.beginCollection(at: start)
            MotionRecorder.shared.begin()
            try await session.startMirroringToCompanionDevice()
            problem = nil
        } catch {
            problem = "Couldn't start: \(error.localizedDescription)"
        }
    }

    func recover() {
        guard session == nil else { return }
        store.recoverActiveWorkoutSession { session, _ in
            guard let session else { return }
            Task { @MainActor in
                let me = WatchWorkout.shared
                let builder = session.associatedWorkoutBuilder()
                // A recovered builder can come back without its data source, and then collects no heart rate or
                // calories for the rest of the workout (14 Dec: Fitness showed 0 kcal and one HR reading).
                if builder.dataSource == nil {
                    builder.dataSource = HKLiveWorkoutDataSource(healthStore: me.store, workoutConfiguration: session.workoutConfiguration)
                }
                me.attach(session, builder)
                if me.snapshot?.test == true { me.isTest = true } else { MotionRecorder.shared.begin() }   // a new file: the old one is sent on its own
                try? await session.startMirroringToCompanionDevice()
                me.flush()
            }
        }
    }

    // MARK: Commands

    func log(_ set: WatchSet, reps: Int?, kg: Double?, seconds: Double?) {
        let message = WatchMessage.log(set: set.id, reps: reps, kg: kg, seconds: seconds, at: .now)
        // Shown at once; the iPhone's next snapshot confirms it.
        edit(set.id) { $0.status = .completed; $0.reps = reps; $0.kg = kg; $0.seconds = seconds }
        if var s = snapshot, s.sets.contains(where: { $0.status == .planned }) {
            s.restEnds = set.restS > 0 ? Date.now.addingTimeInterval(TimeInterval(set.restS)) : nil
            snapshot = s
        }
        WKInterfaceDevice.current().play(.success)
        queue(message)
    }

    /// Starts a timed set's countdown on the iPhone, which owns it; the snapshot brings it back here.
    func startCountdown(_ set: WatchSet) {
        if var s = snapshot {
            s.countdown = WatchCountdown(set: set.id, starts: .now.addingTimeInterval(3), ends: .now.addingTimeInterval(3 + (set.seconds ?? 60)))
            snapshot = s
        }
        send(.startCountdown(set: set.id))
    }

    func stopCountdown(log: Bool) {
        if var s = snapshot { s.countdown = nil; snapshot = s }
        if log { WKInterfaceDevice.current().play(.success) }
        send(.stopCountdown(log: log))
    }

    func skip(_ set: WatchSet) {
        edit(set.id) { $0.status = .skipped }
        queue(.skip(set: set.id))
    }

    func setRIR(_ set: UUID, _ value: Int?) {
        ratedHere = value == nil ? nil : set
        // Shown at once; the iPhone's next snapshot confirms it.
        if var s = snapshot, var r = s.rir ?? s.rated, r.set == set {
            r.value = value
            if value == nil { s.rir = r; s.rated = nil } else { s.rir = nil; s.rated = r }
            snapshot = s
        }
        queue(.rir(set: set, value: value))
    }

    func toggleTag(_ set: UUID, _ tag: String) { queue(.tag(set: set, tag: tag)) }

    /// Done with the quick notes: on to the rest or the next set.
    func closeNotes() { ratedHere = nil }

    func addRest() {
        if var s = snapshot { s.restEnds = max(s.restEnds ?? .now, .now).addingTimeInterval(10); snapshot = s }
        send(.addRest(seconds: 10))
    }

    func skipRest() {
        if var s = snapshot { s.restEnds = nil; snapshot = s }
        send(.skipRest)
    }

    /// Pauses here straight away (the Health session too), and on the iPhone.
    func pause() {
        if var s = snapshot { s.paused = true; snapshot = s }
        if session?.state == .running { session?.pause() }
        queue(.pause)
    }

    func resume() {
        if var s = snapshot { s.paused = nil; snapshot = s }
        if session?.state == .paused { session?.resume() }
        queue(.resume)
    }

    /// Tells the iPhone (with the session effort), then ends the session, which saves the Health workout.
    func end(rpe: Double?) {
        queue(.end(rpe: rpe))
        beginCooldown(endedAt: .now)
    }

    /// Keeps the session (and its heart rate) going for 3 minutes after the end, then ends it.
    func beginCooldown(endedAt: Date) {
        guard workoutEnd == nil, let session else { return }
        workoutEnd = endedAt
        guard !isTest else { session.end(); return }
        let until = endedAt.addingTimeInterval(180)
        cooldownUntil = until
        Task {
            try? await Task.sleep(for: .seconds(max(0, until.timeIntervalSinceNow)))
            finishCooldown()
        }
    }

    /// Done early, or the 3 minutes are up.
    func finishCooldown() {
        guard cooldownUntil != nil else { return }
        cooldownUntil = nil
        WKInterfaceDevice.current().play(.stop)
        session?.end()
    }

    // MARK: Timer taps

    @ObservationIgnored private var tapping: WatchCountdown?
    @ObservationIgnored private var tapTask: Task<Void, Never>?
    @ObservationIgnored private var lastTap = Date.distantPast

    /// Taps the wrist through a timed set: 3, 2, 1, a start tap, and a stop tap at zero (James, 24 Dec), whichever
    /// device started it and whatever page is showing.
    private func timerTaps() {
        let now = snapshot.flatMap { $0.paused == true || $0.ended ? nil : $0.countdown }
        guard now != tapping else { return }
        let before = tapping
        tapping = now
        tapTask?.cancel()
        tapTask = nil
        guard let c = now else {
            // The iPhone logs the set at zero, and its word can get here just before this Watch's own zero.
            if let before, snapshot?.paused != true, (0..<1.5).contains(before.ends.timeIntervalSinceNow) { tap(.stop) }
            return
        }
        tapTask = Task { [weak self] in
            var taps: [(at: Date, type: WKHapticType)] = [3.0, 2, 1].map { (at: c.starts.addingTimeInterval(-$0), type: .directionUp) }
            taps += [(at: c.starts, type: .start), (at: c.ends, type: .stop)]
            // A timer carried on after an undo or a pause has begun already: no start tap then.
            for t in taps where t.at.timeIntervalSinceNow > -0.4 {
                try? await Task.sleep(for: .seconds(max(0, t.at.timeIntervalSinceNow)))
                guard !Task.isCancelled else { return }
                self?.tap(t.type)
            }
        }
    }

    /// Not twice for one moment: the times shift a little when the iPhone's own arrive.
    private func tap(_ type: WKHapticType) {
        guard Date.now.timeIntervalSince(lastTap) > 0.6 else { return }
        lastTap = .now
        WKInterfaceDevice.current().play(type)
        // The start and end are felt more than once (James, 26 Dec: more prominent): twice to start, three times at zero.
        // On their own, as the timer's task is cancelled when the iPhone logs the set at zero.
        let more = type == .start ? 1 : type == .stop ? 2 : 0
        guard more > 0 else { return }
        Task {
            for _ in 0..<more {
                try? await Task.sleep(for: .seconds(0.7))   // the Watch drops a tap that comes while one is playing
                WKInterfaceDevice.current().play(type == .stop ? .notification : type)
            }
        }
    }

    // MARK: Plumbing

    private func edit(_ id: UUID, _ change: (inout WatchSet) -> Void) {
        guard var s = snapshot, let i = s.sets.firstIndex(where: { $0.id == id }) else { return }
        change(&s.sets[i])
        snapshot = s
        persist()
    }

    private func queue(_ message: WatchMessage) {
        pending.append(message)
        persist()
        send(message)
        retryUntilConfirmed()
    }

    /// Sends what's unconfirmed again every few seconds until the iPhone's snapshot shows it (James, 20 Dec: sets
    /// logged on the Watch didn't reach the phone; a lost message used to wait for the next snapshot, which might
    /// never come).
    private func retryUntilConfirmed() {
        guard retry == nil else { return }
        retry = Task { [weak self] in
            for _ in 0..<40 {
                try? await Task.sleep(for: .seconds(3))
                guard let self, !Task.isCancelled, !self.pending.isEmpty else { break }
                self.flush()
            }
            self?.retry = nil
        }
    }
    @ObservationIgnored private var retry: Task<Void, Never>?

    /// Sends everything not yet confirmed, in order. The iPhone ignores what it already has.
    private func flush() { for m in pending { send(m) } }

    private func send(_ message: WatchMessage) {
        guard let session, let data = message.data else { return }
        Task { try? await session.sendToRemoteWorkoutSession(data: data) }
    }

    private func received(_ s: WatchSnapshot) {
        let hadPending = !pending.isEmpty
        // A command is confirmed once the iPhone's snapshot shows it applied.
        pending.removeAll { m in
            switch m {
            case let .log(id, _, _, _, _): s.sets.first { $0.id == id }?.status == .completed
            case let .skip(id): s.sets.first { $0.id == id }?.status != .planned
            case .end: s.ended
            case .pause: s.paused == true || s.ended
            case .resume: s.paused != true
            default: true
            }
        }
        snapshot = s
        // Moved on to another exercise: its notes page goes with it.
        if let r = ratedHere, s.rated?.set != r, s.rir?.set != r { ratedHere = nil }
        // Recording starts before the iPhone says which workout it is; a test one isn't kept (James, 17 Dec).
        if s.test == true, !isTest { isTest = true; MotionRecorder.shared.discard() }
        if let session, !s.ended {
            if s.paused == true, session.state == .running { session.pause() }
            else if s.paused != true, session.state == .paused { session.resume() }
        }
        if s.ended { pending = []; beginCooldown(endedAt: .now) }
        persist()
        if hadPending && !pending.isEmpty { flush() }
        if !s.ended, builder?.metadata[HKMetadataKeyExternalUUID] == nil {
            // Lets the iPhone find this workout in Health and link it to the app's workout.
            Task { try? await builder?.addMetadata([HKMetadataKeyExternalUUID: s.workoutID.uuidString,
                                                     HKMetadataKeyWorkoutBrandName: s.name]) }
        }
    }

    private func persist() {
        try? JSONEncoder().encode(pending).write(to: pendingURL, options: .atomic)
        if let snapshot { try? JSONEncoder().encode(snapshot).write(to: snapshotURL, options: .atomic) }
        else { try? FileManager.default.removeItem(at: snapshotURL) }
    }

    private func attach(_ session: HKWorkoutSession, _ builder: HKLiveWorkoutBuilder) {
        self.session = session
        self.builder = builder
        session.delegate = self
        builder.delegate = self
        running = true
    }

    private func finish(at date: Date) async {
        if isTest { MotionRecorder.shared.discard() } else { MotionRecorder.shared.end(workoutID: snapshot?.workoutID) }
        // The workout ends when he finished, not after the heart-rate cool-down.
        let end = workoutEnd ?? date
        workoutEnd = nil; cooldownUntil = nil
        if let builder {
            do { try await builder.endCollection(at: end) } catch { try? await builder.endCollection(at: date) }
            if isTest { builder.discardWorkout() } else { _ = try? await builder.finishWorkout() }
        }
        isTest = false
        session = nil; builder = nil; running = false; heartRate = nil; calories = nil; ratedHere = nil
        snapshot = nil; pending = []; persist()
    }

    fileprivate func collected(_ bpm: Double) {
        heartRate = bpm
        // The iPhone shows it live; every 5 s is plenty.
        if Date.now.timeIntervalSince(lastHeartRateSent) >= 5 {
            lastHeartRateSent = .now
            send(.heartRate(bpm))
        }
    }

    fileprivate func burnt(_ kcal: Double) {
        guard cooldownUntil == nil else { return }   // the workout's own, not the cool-down's
        calories = kcal
        if Date.now.timeIntervalSince(lastCaloriesSent) >= 10 {
            lastCaloriesSent = .now
            send(.calories(kcal))
        }
    }

    fileprivate func handle(_ message: WatchMessage) {
        if case let .snapshot(s) = message { received(s) }
        if case let .haptic(ok) = message { WKInterfaceDevice.current().play(ok ? .success : .retry) }
    }

    fileprivate func ended(at date: Date) { Task { await finish(at: date) } }
}

extension WatchWorkout: HKWorkoutSessionDelegate {
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
                                    from fromState: HKWorkoutSessionState, date: Date) {
        guard toState == .ended else { return }
        Task { @MainActor in WatchWorkout.shared.ended(at: date) }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {}

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didReceiveDataFromRemoteWorkoutSession data: [Data]) {
        let messages = data.compactMap(WatchMessage.decode)
        Task { @MainActor in for m in messages { WatchWorkout.shared.handle(m) } }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didDisconnectFromRemoteDeviceWithError error: Error?) {}
}

extension WatchWorkout: HKLiveWorkoutBuilderDelegate {
    nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}

    nonisolated func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) {
        if let kcal = workoutBuilder.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie()) {
            Task { @MainActor in WatchWorkout.shared.burnt(kcal) }
        }
        let bpm = HKUnit.count().unitDivided(by: .minute())
        guard let hr = workoutBuilder.statistics(for: HKQuantityType(.heartRate))?.mostRecentQuantity()?.doubleValue(for: bpm) else { return }
        Task { @MainActor in WatchWorkout.shared.collected(hr) }
    }
}
