import Foundation
import HealthKit
import SwiftData
import GymCore
import GymStore

/// Active days for the 3-on/1-off cycle: the app's own workouts, plus workouts from Apple Health once connected.
/// Health is read only; nothing is written to it yet (that comes with the Watch app).
@MainActor @Observable
final class ActivityLog {
    static let shared = ActivityLog()

    private(set) var gym: [Activity] = []
    private(set) var health: [Activity] = []
    private(set) var healthProblem: String?
    var healthConnected: Bool {
        didSet { UserDefaults.standard.set(healthConnected, forKey: "health.connected") }
    }

    var all: [Activity] { gym + health }
    var status: CycleStatus { CycleStatus.compute(all) }
    var marks: [Date: ActivityCalendar.Mark] { ActivityCalendar.marks(all) }
    /// What the context pack gets: nil when Health isn't connected.
    var cardio: [Activity]? { healthConnected ? health : nil }

    private let store = HKHealthStore()

    private init() { healthConnected = UserDefaults.standard.bool(forKey: "health.connected") }

    func refresh(_ workouts: [Workout]) {
        gym = workouts.compactMap(\.activity)
    }

    /// Asks for read access to workouts. iOS shows the sheet once; after that the answer lives in Settings.
    func connectHealth() async {
        guard HKHealthStore.isHealthDataAvailable() else { healthProblem = "Apple Health isn't available on this device."; return }
        do {
            try await store.requestAuthorization(toShare: [], read: [HKObjectType.workoutType()])
            healthConnected = true
            await loadHealth()
            Exporter.shared.schedule()
        } catch {
            healthProblem = "Apple Health didn't connect: \(error.localizedDescription)"
        }
    }

    func disconnectHealth() {
        healthConnected = false
        health = []
        Exporter.shared.schedule()
    }

    /// Workouts from the last year. If read access was denied, Health returns nothing (it never says it was
    /// denied), so the cycle falls back to gym days.
    func loadHealth() async {
        guard healthConnected, HKHealthStore.isHealthDataAvailable() else { return }
        let since = Calendar.current.date(byAdding: .year, value: -1, to: .now)!
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.workout(HKQuery.predicateForSamples(withStart: since, end: nil))],
            sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)])
        do {
            let workouts = try await descriptor.result(for: store)
            // The app's own workouts (and FitBod's copies of them in Health) are already gym days.
            health = workouts.map(Activity.init(health:)).filter { $0.kind != .gym }
            healthProblem = nil
        } catch {
            healthProblem = "Couldn't read Apple Health: \(error.localizedDescription)"
        }
    }
}

extension Activity {
    init(health w: HKWorkout) {
        let type = w.workoutActivityType
        let kind: Kind = switch type {
        case .running: .run
        case .swimming: .swim
        case .soccer, .australianFootball, .americanFootball, .rugby: .football
        case .walking, .hiking: .walk
        case .traditionalStrengthTraining, .functionalStrengthTraining: .gym
        default: .other
        }
        let distance = [HKQuantityType(.distanceWalkingRunning), HKQuantityType(.distanceSwimming)]
            .compactMap { w.statistics(for: $0)?.sumQuantity()?.doubleValue(for: .meter()) }.first ?? 0
        self.init(date: w.startDate, kind: kind, name: type.displayName, minutes: w.duration / 60, km: distance / 1000)
    }
}

extension HKWorkoutActivityType {
    var displayName: String {
        switch self {
        case .running: "Running"
        case .swimming: "Swimming"
        case .soccer: "Football"
        case .australianFootball: "AFL"
        case .americanFootball: "American football"
        case .rugby: "Rugby"
        case .walking: "Walking"
        case .hiking: "Hiking"
        case .cycling: "Cycling"
        case .elliptical: "Elliptical"
        case .rowing: "Rowing"
        case .boxing: "Boxing"
        case .yoga: "Yoga"
        case .highIntensityIntervalTraining: "HIIT"
        case .tennis: "Tennis"
        case .golf: "Golf"
        case .traditionalStrengthTraining, .functionalStrengthTraining: "Strength training"
        default: "Workout"
        }
    }
}

extension Workout {
    /// This workout as an active day, if it was completed with at least one completed set.
    var activity: Activity? {
        guard statusRaw == WorkoutStatus.completed.rawValue, let date = startedAt else { return nil }
        let done = orderedBlocks.flatMap(\.orderedExercises)
            .filter { ($0.sets ?? []).contains { $0.statusRaw == SetStatus.completed.rawValue } }
        guard !done.isEmpty else { return nil }
        let sets = done.flatMap { $0.sets ?? [] }.filter { $0.statusRaw == SetStatus.completed.rawValue }
        let km = sets.compactMap(\.distanceM).reduce(0, +) / 1000
        let minutes = endedAt.map { $0.timeIntervalSince(date) / 60 } ?? sets.compactMap(\.durationS).reduce(0, +) / 60
        return .workout(date: date, name: name, exercises: done.map(\.exerciseName), minutes: minutes, km: km)
    }
}
