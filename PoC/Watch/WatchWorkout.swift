import Combine
import Foundation
import HealthKit

/// Primary workout session on the Watch, mirrored to the iPhone.
@MainActor
final class WatchWorkout: NSObject, ObservableObject {
    static let shared = WatchWorkout()

    let store = HKHealthStore()
    let ledger = SetLedger(fileName: "watch-sets.json")
    @Published var state: HKWorkoutSessionState = .notStarted
    @Published var heartRate: Double = 0
    @Published var status = "Idle"
    @Published var events: [String] = []

    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?
    private var ledgerChanges: AnyCancellable?

    override init() {
        super.init()
        ledgerChanges = ledger.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }

    func requestAuthorisation() async {
        let share: Set<HKSampleType> = [HKObjectType.workoutType(), HKQuantityType(.heartRate), HKQuantityType(.activeEnergyBurned)]
        let read: Set<HKObjectType> = [HKQuantityType(.heartRate), HKQuantityType(.activeEnergyBurned),
                                       HKObjectType.workoutType()]
        do { try await store.requestAuthorization(toShare: share, read: read) }
        catch { note("Auth failed: \(error.localizedDescription)") }
    }

    func start(_ configuration: HKWorkoutConfiguration) async {
        guard session == nil else { note("Start ignored: session already running"); return }
        await requestAuthorisation()
        do {
            let session = try HKWorkoutSession(healthStore: store, configuration: configuration)
            let builder = session.associatedWorkoutBuilder()
            builder.dataSource = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: configuration)
            attach(session, builder)
            ledger.reset()
            let start = Date()
            session.startActivity(with: start)
            try await builder.beginCollection(at: start)
            try await session.startMirroringToCompanionDevice()
            status = "Running, mirrored to iPhone"
        } catch {
            note("Start failed: \(error.localizedDescription)")
        }
    }

    func startStandalone() async {
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = .functionalStrengthTraining
        configuration.locationType = .indoor
        await start(configuration)
    }

    func recover() {
        guard session == nil else { return }
        store.recoverActiveWorkoutSession { session, error in
            Task { @MainActor in
                guard let session else {
                    if error == nil { return }  // nothing to recover
                    self.note("Recovery failed: \(error?.localizedDescription ?? "no session")")
                    return
                }
                self.attach(session, session.associatedWorkoutBuilder())
                self.note("Recovered after relaunch (\(self.ledger.sets.count) sets kept)")
                do { try await session.startMirroringToCompanionDevice() }
                catch { self.note("Re-mirror after recovery: \(error.localizedDescription)") }
                // Sets logged while the iPhone wasn't listening: send them all again; the iPhone dedupes by ID.
                for log in self.ledger.sets { self.send(log) }
            }
        }
    }

    func logSet() {
        let log = SetLog.new(origin: "Watch", number: ledger.sets.count)
        ledger.add(log, fromRemote: false)
        send(log)
    }

    /// Sends the last set again, to prove the other side ignores duplicates.
    func resendLast() {
        if let last = ledger.sets.last { send(last) }
    }

    func end() {
        session?.end()
    }

    private func send(_ log: SetLog) {
        guard let session else { note("Not sent: no active workout session (set kept on Watch)"); return }
        guard let data = try? JSONEncoder().encode(log) else { return }
        Task {
            do { try await session.sendToRemoteWorkoutSession(data: data) }
            catch { note("Send failed: \(error.localizedDescription)") }
        }
    }

    private func sendHeartRate(_ bpm: Double) {
        guard let session, session.state == .running,
              let data = try? JSONEncoder().encode(HeartRateUpdate(bpm: bpm)) else { return }
        Task { try? await session.sendToRemoteWorkoutSession(data: data) }
    }

    private func attach(_ session: HKWorkoutSession, _ builder: HKLiveWorkoutBuilder) {
        self.session = session
        self.builder = builder
        session.delegate = self
        builder.delegate = self
        state = session.state
    }

    private func finish(at date: Date) async {
        guard let builder else { return }
        do {
            try await builder.endCollection(at: date)
            let workout = try await builder.finishWorkout()
            status = "Saved workout \(workout?.uuid.uuidString.prefix(8) ?? "nil"), \(ledger.sets.count) sets"
        } catch {
            note("Finish failed: \(error.localizedDescription)")
        }
        session = nil
        self.builder = nil
    }

    func note(_ text: String) {
        status = text
        events.insert("\(Date().formatted(date: .omitted, time: .standard)) \(text)", at: 0)
    }
}

extension WatchWorkout: HKWorkoutSessionDelegate {
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
                                    from fromState: HKWorkoutSessionState, date: Date) {
        Task { @MainActor in
            self.state = toState
            if toState == .ended { await self.finish(at: date) }
        }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        Task { @MainActor in self.note("Session error: \(error.localizedDescription)") }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession,
                                    didReceiveDataFromRemoteWorkoutSession data: [Data]) {
        let logs = data.compactMap { try? JSONDecoder().decode(SetLog.self, from: $0) }
        Task { @MainActor in for log in logs { self.ledger.add(log, fromRemote: true) } }
    }

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession,
                                    didDisconnectFromRemoteDeviceWithError error: Error?) {
        Task { @MainActor in self.note("iPhone disconnected: \(error?.localizedDescription ?? "no error")") }
    }
}

extension WatchWorkout: HKLiveWorkoutBuilderDelegate {
    nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}

    nonisolated func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder,
                                    didCollectDataOf collectedTypes: Set<HKSampleType>) {
        let bpm = HKUnit.count().unitDivided(by: .minute())
        let hr = workoutBuilder.statistics(for: HKQuantityType(.heartRate))?.mostRecentQuantity()?.doubleValue(for: bpm)
        Task { @MainActor in
            guard let hr else { return }
            self.heartRate = hr
            self.sendHeartRate(hr)
        }
    }
}
