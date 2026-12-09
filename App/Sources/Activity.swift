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

    /// Rebuilds the gym days off the main thread (840 workouts' sets take seconds to walk).
    func refresh(_ container: ModelContainer) async {
        if let days = try? await ActivityBuilder(modelContainer: container).gymDays() { gym = days }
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

@ModelActor
actor ActivityBuilder {
    func gymDays() throws -> [Activity] {
        try GymStore(modelContext).records().compactMap(Activity.init(workout:))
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
