import Combine
import Foundation
import HealthKit

/// PoC 2 (iPhone side): start the Watch app, receive the mirrored session, log sets both ways.
/// PoC 3 and 6: effort score and HR density against the latest saved workout.
@MainActor
final class PhoneWorkout: NSObject, ObservableObject {
    static let shared = PhoneWorkout()

    let store = HKHealthStore()
    let ledger = SetLedger(fileName: "phone-sets.json")
    @Published var state: HKWorkoutSessionState = .notStarted
    @Published var heartRate: Double = 0
    @Published var status = "Idle"
    @Published var events: [String] = []

    private var session: HKWorkoutSession?
    /// Held strongly: the mirrored builder's delegate is weak and the builder isn't kept alive otherwise.
    private var builder: HKLiveWorkoutBuilder?
    private var ledgerChanges: AnyCancellable?

    override init() {
        super.init()
        ledgerChanges = ledger.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }

    func listenForMirroredSessions() {
        store.workoutSessionMirroringStartHandler = { session in
            Task { @MainActor in
                let me = PhoneWorkout.shared
                // A re-mirror after the Watch app recovers keeps the sets; only a fresh workout starts clean.
                let isNew = me.state == .ended || me.state == .notStarted
                me.session = session
                session.delegate = me
                let builder = session.associatedWorkoutBuilder()
                builder.delegate = me
                me.builder = builder
                me.state = session.state
                if isNew { me.ledger.reset() }
                me.note(isNew ? "Mirrored session received" : "Mirrored session re-attached after Watch recovery")
            }
        }
    }

    func requestAuthorisation() async {
        let effort = HKQuantityType(.workoutEffortScore)
        let share: Set<HKSampleType> = [HKObjectType.workoutType(), effort]
        let read: Set<HKObjectType> = [HKObjectType.workoutType(), HKQuantityType(.heartRate), effort]
        do { try await store.requestAuthorization(toShare: share, read: read) }
        catch { note("Auth failed: \(error.localizedDescription)") }
    }

    func startOnWatch() async {
        await requestAuthorisation()
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .functionalStrengthTraining
        configuration.locationType = .indoor
        do {
            try await store.startWatchApp(toHandle: configuration)
            note("Asked Watch to start")
        } catch {
            note("startWatchApp failed: \(error.localizedDescription)")
        }
    }

    func logSet() {
        let log = SetLog.new(origin: "iPhone", number: ledger.sets.count)
        ledger.add(log, fromRemote: false)
        send(log)
    }

    func resendLast() {
        if let last = ledger.sets.last { send(last) }
    }

    func end() {
        session?.end()
    }

    private func send(_ log: SetLog) {
        guard let session else { note("No mirrored session"); return }
        guard let data = try? JSONEncoder().encode(log) else { return }
        Task {
            do { try await session.sendToRemoteWorkoutSession(data: data) }
            catch { note("Send failed: \(error.localizedDescription)") }
        }
    }

    // MARK: PoC 3: effort score

    func relateEffort(_ score: Double) async {
        await requestAuthorisation()
        guard let workout = await latestWorkout() else { return }
        let sample = HKQuantitySample(type: HKQuantityType(.workoutEffortScore),
                                      quantity: HKQuantity(unit: .appleEffortScore(), doubleValue: score),
                                      start: workout.startDate, end: workout.endDate)
        let label = "\(workout.startDate.formatted(date: .abbreviated, time: .shortened)) from \(workout.sourceRevision.source.name)"
        do {
            try await store.relateWorkoutEffortSample(sample, with: workout, activity: nil)
            note("Effort \(Int(score)) related to workout \(label) (relate only)")
        } catch {
            note("Relate only failed: \(error.localizedDescription). Trying save then relate")
            do {
                try await store.save(sample)
                try await store.relateWorkoutEffortSample(sample, with: workout, activity: nil)
                note("Effort \(Int(score)) related to workout \(label) (save then relate)")
            } catch {
                note("Save then relate failed: \(error.localizedDescription)")
            }
        }
    }

    // MARK: PoC 6: HR density

    func analyseHeartRate() async {
        await requestAuthorisation()
        guard let workout = await latestWorkout() else { return }
        let predicate = HKQuery.predicateForSamples(withStart: workout.startDate, end: workout.endDate)
        let dates: [Date] = await withCheckedContinuation { continuation in
            var collected: [Date] = []
            var finished = false
            let query = HKQuantitySeriesSampleQuery(quantityType: HKQuantityType(.heartRate), predicate: predicate) { _, _, interval, _, done, error in
                if let interval { collected.append(interval.start) }
                if (done || error != nil) && !finished {
                    finished = true
                    continuation.resume(returning: collected.sorted())
                }
            }
            store.execute(query)
        }
        guard dates.count > 1 else { note("HR: \(dates.count) samples"); return }
        let gaps = zip(dates.dropFirst(), dates).map { $0.timeIntervalSince($1) }.sorted()
        let minutes = workout.duration / 60
        var summary = "Workout \(workout.startDate.formatted(date: .omitted, time: .shortened)) to \(workout.endDate.formatted(date: .omitted, time: .shortened)). " + String(format: "HR: %d readings over %.0f min (%.1f/min), median gap %.0f s, max gap %.0f s",
                             dates.count, minutes, Double(dates.count) / max(minutes, 1),
                             gaps[gaps.count / 2], gaps.last ?? 0)
        // Per-set windows as in spec section 14: previous LoggedAt (or start) to this LoggedAt; < 3 readings = unknown.
        let logged = ledger.sets.map(\.loggedAt).filter { $0 >= workout.startDate && $0 <= workout.endDate }.sorted()
        if !logged.isEmpty {
            var windowStart = workout.startDate
            var unknown = 0
            for end in logged {
                if dates.filter({ $0 >= windowStart && $0 < end }).count < 3 { unknown += 1 }
                windowStart = end
            }
            summary += ". Sets with < 3 readings: \(unknown) of \(logged.count)"
        }
        note(summary)
    }

    private func latestWorkout() async -> HKWorkout? {
        let descriptor = HKSampleQueryDescriptor(predicates: [.workout()],
                                                 sortDescriptors: [SortDescriptor(\.endDate, order: .reverse)],
                                                 limit: 1)
        do {
            guard let workout = try await descriptor.result(for: store).first else {
                note("No workout found")
                return nil
            }
            return workout
        } catch {
            note("Workout query failed: \(error.localizedDescription)")
            return nil
        }
    }

    func note(_ text: String) {
        status = text
        events.insert("\(Date().formatted(date: .omitted, time: .standard)) \(text)", at: 0)
    }
}

extension PhoneWorkout: HKWorkoutSessionDelegate {
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
                                    from fromState: HKWorkoutSessionState, date: Date) {
        Task { @MainActor in
            self.state = toState
            if toState == .ended { self.note("Session ended; \(self.ledger.sets.count) sets"); self.session = nil }
        }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        Task { @MainActor in self.note("Session error: \(error.localizedDescription)") }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession,
                                    didReceiveDataFromRemoteWorkoutSession data: [Data]) {
        let logs = data.compactMap { try? JSONDecoder().decode(SetLog.self, from: $0) }
        let rates = data.compactMap { try? JSONDecoder().decode(HeartRateUpdate.self, from: $0) }
        Task { @MainActor in
            for log in logs { self.ledger.add(log, fromRemote: true) }
            if let latest = rates.last { self.heartRate = latest.bpm }
        }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession,
                                    didDisconnectFromRemoteDeviceWithError error: Error?) {
        Task { @MainActor in self.note("Watch disconnected: \(error?.localizedDescription ?? "no error")") }
    }
}

extension PhoneWorkout: HKLiveWorkoutBuilderDelegate {
    nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}

    nonisolated func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder,
                                    didCollectDataOf collectedTypes: Set<HKSampleType>) {
        let bpm = HKUnit.count().unitDivided(by: .minute())
        let hr = workoutBuilder.statistics(for: HKQuantityType(.heartRate))?.mostRecentQuantity()?.doubleValue(for: bpm)
        Task { @MainActor in if let hr { self.heartRate = hr } }
    }
}
