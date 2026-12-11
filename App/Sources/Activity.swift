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

    private(set) var gym: [Activity] = [] { didSet { recompute() } }
    private(set) var health: [Activity] = [] { didSet { recompute() } }
    private(set) var healthProblem: String?
    var healthConnected: Bool {
        didSet { UserDefaults.standard.set(healthConnected, forKey: "health.connected") }
    }

    var all: [Activity] { gym + health }
    /// Worked out once per change, not on every redraw of Home and History.
    private(set) var status = CycleStatus.compute([])
    private(set) var marks: [Date: ActivityCalendar.Mark] = [:]
    /// Exercise use counts and last dates for the library, built with the gym days.
    private(set) var usage: [PersistentIdentifier: ExerciseUsage] = [:]
    @ObservationIgnored private var builtFor: String?
    @ObservationIgnored private var computedOn = Date.now

    private func recompute() {
        computedOn = .now
        status = CycleStatus.compute(all)
        marks = ActivityCalendar.marks(all)
    }
    /// What the context pack gets: nil when Health isn't connected.
    var cardio: [Activity]? { healthConnected ? health : nil }

    private let store = HKHealthStore()

    private init() { healthConnected = UserDefaults.standard.bool(forKey: "health.connected") }

    /// Rebuilds the gym days off the main thread (840 workouts' sets take seconds to walk), only when the
    /// workouts have changed since the last build: tab switches used to rebuild every time.
    func refresh(_ container: ModelContainer, force: Bool = false) async {
        let builder = ActivityBuilder(modelContainer: container)
        guard let key = try? await builder.key(), force || key != builtFor else {
            if !Calendar.current.isDateInToday(computedOn) { recompute() }   // a new day moves the cycle on
            return
        }
        builtFor = key
        if let built = try? await builder.build() { gym = built.days; usage = built.usage }
    }

    /// Asks for read access to workouts. iOS shows the sheet once; after that the answer lives in Settings.
    func connectHealth() async {
        guard HKHealthStore.isHealthDataAvailable() else { healthProblem = "Apple Health isn't available on this device."; return }
        // One sheet for everything the app uses: reading workouts for the cycle, and saving gym workouts.
        _ = await HealthWorkout.authorise()
        healthConnected = true
        await loadHealth()
        Exporter.shared.schedule()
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

struct ExerciseUsage: Sendable {
    var count = 0
    var last: Date?
}

@ModelActor
actor ActivityBuilder {
    /// Changes when a workout is added, finished, deleted or edited (its sets' times or count change).
    func key() throws -> String {
        let done = #Predicate<Workout> { $0.statusRaw == "completed" }
        var latest = FetchDescriptor<Workout>(predicate: done, sortBy: [SortDescriptor(\.endedAt, order: .reverse)])
        latest.fetchLimit = 1
        let sets = try modelContext.fetchCount(FetchDescriptor<WorkoutSet>())
        let edited = UserDefaults.standard.integer(forKey: "workouts.edits")
        return "\(try modelContext.fetchCount(FetchDescriptor(predicate: done)))|\(sets)|\(edited)|"
            + "\(try modelContext.fetch(latest).first?.endedAt?.timeIntervalSince1970 ?? 0)"
    }

    func build() throws -> (days: [Activity], usage: [PersistentIdentifier: ExerciseUsage]) {
        let days = try GymStore(modelContext).records().compactMap(Activity.init(workout:))
        var usage: [PersistentIdentifier: ExerciseUsage] = [:]
        for use in try modelContext.fetch(FetchDescriptor<WorkoutExercise>()) {
            guard let id = use.exercise?.persistentModelID else { continue }
            var u = usage[id] ?? ExerciseUsage()
            u.count += 1
            if let d = use.block?.workout?.startedAt, d > (u.last ?? .distantPast) { u.last = d }
            usage[id] = u
        }
        return (days, usage)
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
