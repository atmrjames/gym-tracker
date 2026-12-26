import os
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

    private(set) var gym: [Activity] = [] { didSet { changed(from: oldValue, to: gym) } }
    private(set) var health: [Activity] = [] { didSet { changed(from: oldValue, to: health) } }
    private(set) var healthProblem: String?
    var healthConnected: Bool {
        didSet { UserDefaults.standard.set(healthConnected, forKey: "health.connected") }
    }

    var all: [Activity] { gym + health }
    /// The same with the days he set by hand corrected: what the calendar, streak and weeks chart are made from.
    private(set) var days: [Activity] = []
    /// The earliest workout or Health activity, where the recent list stops loading.
    var firstDate: Date? { [gym.map(\.date).min(), health.map(\.date).min()].compactMap { $0 }.min() }
    /// Worked out once per change, not on every redraw of Home and History.
    private(set) var status = CycleStatus.compute([])
    private(set) var marks: [Date: ActivityCalendar.Mark] = [:]
    /// Start of each day with a light workout (one that doesn't count towards the cycle).
    private(set) var lightDays: Set<Date> = []
    /// Each non-gym active day's main activity type, for the calendar's colours.
    private(set) var dayStyles: [Date: ActivityStyle] = [:]
    /// Each light day's main light workout type, for the calendar's ring colours.
    private(set) var lightStyles: [Date: ActivityStyle] = [:]
    /// Exercise use counts and last dates for the library, built with the gym days.
    private(set) var usage: [PersistentIdentifier: ExerciseUsage] = [:]
    /// How recovered each muscle is, worked out on every refresh because it changes with the time of day.
    private(set) var recovery: [MuscleRecovery] = []
    /// What each finished workout's row shows, so scrolling History doesn't walk every set as rows appear.
    private(set) var rows: [PersistentIdentifier: WorkoutRowInfo] = [:]
    @ObservationIgnored private var builtFor: String?
    @ObservationIgnored private var computedOn = Date.now
    /// False while init fills in the cache: the setters' recompute would reach GymActions.syncWidget, which reads
    /// ActivityLog.shared while it is still being made, and that crashes (dispatch_once locked recursively).
    @ObservationIgnored private var ready = false

    /// The same days again (most launches) leave everything as it is, unless the day has moved on.
    private func changed(from old: [Activity], to new: [Activity]) {
        if old != new || !Calendar.current.isDateInToday(computedOn) { recompute() }
    }

    private func recompute() {
        guard ready else { return }
        computedOn = .now
        computeDays()
        GymActions.syncWidget()
        Self.saveCache(Cache(gym: gym, health: health))
    }

    private func computeDays() {
        let edits = PlanStore.loadEdits()
        days = DayEdits.apply(edits, to: all)
        status = CycleStatus.compute(days)
        let mains = PlanStore.loadMains()
        marks = ActivityCalendar.marks(days, picks: mains)
        lightDays = Set(days.filter { !$0.counts }.map { Calendar.current.startOfDay(for: $0.date) })
        // The day's main activity: the most calories, or the one he picked (James, 26 Dec; it was gym, then the longest).
        dayStyles = MainActivity.byDay(days, picks: mains).filter { $0.value.kind != .gym }.mapValues { ActivityStyle(activity: $0) }
        lightStyles = MainActivity.byDay(days.filter { !$0.counts }, picks: mains).mapValues { ActivityStyle(activity: $0) }
        // A run set by hand shows the intensity he picked, whatever its heart rate says.
        for (key, plan) in edits where plan.isRun {
            if let day = DayPlan.date(fromKey: key) { dayStyles[day] = plan.style }
        }
    }

    /// A past day was set by hand, or put back to what's logged.
    func daysEdited() { recompute() }

    /// A new day: the same workouts, one day further back.
    func dayChanged() { recompute() }

    /// The last gym and Health days, kept on disk so the calendar and streak open as they were instead of filling
    /// in over the first few seconds while the background build and Health catch up.
    private struct Cache: Codable, Sendable { var gym: [Activity]; var health: [Activity] }
    private static var cacheURL: URL { URL.applicationSupportDirectory.appending(path: "activity-cache.json") }

    private static func loadCache() -> Cache? {
        guard let data = try? Data(contentsOf: cacheURL) else { return nil }
        return try? JSONDecoder().decode(Cache.self, from: data)
    }

    /// Written off the main thread, one save after another so the newest is the one kept.
    private static let cacheQueue = DispatchQueue(label: "activity-cache", qos: .utility)
    private static func saveCache(_ cache: Cache) {
        let url = cacheURL
        cacheQueue.async {
            guard let data = try? JSONEncoder().encode(cache) else { return }
            try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }
    /// What the context pack gets: nil when Health isn't connected.
    var cardio: [Activity]? { healthConnected ? health : nil }

    private let store = HKHealthStore()

    private init() {
        healthConnected = UserDefaults.standard.bool(forKey: "health.connected")
        if let cache = Self.loadCache() {
            gym = cache.gym
            health = healthConnected ? cache.health : []
        }
        computeDays()
        ready = true
    }

    /// Rebuilds the gym days off the main thread (840 workouts' sets take seconds to walk), only when the
    /// workouts have changed since the last build: tab switches used to rebuild every time.
    func refresh(_ container: ModelContainer, force: Bool = false) async {
        await refreshRecovery(container)
        guard let key = try? await Background.run(container, ActivityBuilder.key), force || key != builtFor else {
            if !Calendar.current.isDateInToday(computedOn) { recompute() }   // a new day moves the cycle on
            return
        }
        builtFor = key
        if let built = try? await Background.run(container, ActivityBuilder.build) {
            gym = built.days; usage = built.usage; rows = built.rows
            GymActions.syncWidget()   // an edit can change the last workout's details without changing the days
        }
    }

    func refreshRecovery(_ container: ModelContainer) async {
        let now = Date.now
        let cardio = health   // runs, swims and games from Apple Health count too (James, 14 Dec)
        let built = try? await Background.run(container) { context in
            let store = GymStore(context)
            return Recovery.compute(try store.completedRecords(since: now.addingTimeInterval(-Recovery.window)),
                                    library: try store.library(), now: now, cardio: cardio)
        }
        if let built { recovery = built }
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
        // Opening the app asks twice (launch, and becoming active): the second waits for the first's answer.
        if let loadingHealth { await loadingHealth.value; return }
        let task = Task { await readHealth() }
        loadingHealth = task
        await task.value
        loadingHealth = nil
    }

    @ObservationIgnored private var loadingHealth: Task<Void, Never>?

    private func readHealth() async {
        guard healthConnected, HKHealthStore.isHealthDataAvailable() else { return }
        let since = Calendar.current.date(byAdding: .year, value: -1, to: .now)!
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.workout(HKQuery.predicateForSamples(withStart: since, end: nil))],
            sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)])
        do {
            let workouts = try await descriptor.result(for: store)
            // The app's own workouts (and FitBod's copies of them in Health) are already gym days.
            let list = await Task.detached {
                workouts.map { (workout: $0, activity: Activity(health: $0)) }.filter { $0.activity.kind != .gym }
            }.value
            // What's already known about each (effort, weather, heart rate) stays up while it's looked up again.
            let known = Dictionary(health.compactMap { a in a.healthID.map { ($0, a) } }, uniquingKeysWith: { a, _ in a })
            health = list.map { item in item.activity.healthID.flatMap { known[$0] } ?? item.activity }
            healthProblem = nil
            // Then each one's effort (as Fitness shows it) and weather, which take a query each.
            var enriched: [Activity] = []
            var hrCache = UserDefaults.standard.dictionary(forKey: "health.hrCache") as? [String: [Double]] ?? [:]
            for (w, base) in list {
                var a = base
                if let e = await HealthWorkout.effort(for: w) { a.effort = e.score; a.effortEstimated = e.estimated }
                if let weather = HealthWeather(w) {
                    a.temperatureC = weather.temperatureC
                    a.humidity = weather.humidity
                    a.weatherCondition = weather.condition
                }
                if a.avgHR == nil, w.duration < 8 * 3600 {
                    // No average on the workout itself (golf, some walks): the Watch's readings over it, worked
                    // out once and kept.
                    let key = w.uuid.uuidString
                    if let cached = hrCache[key] {
                        if cached.count == 2 { a.avgHR = cached[0]; a.maxHR = cached[1] }
                    } else {
                        let readings = await HealthWorkout.heartRates(from: w.startDate, to: w.endDate)
                        if !readings.isEmpty {
                            a.avgHR = (readings.map(\.bpm).reduce(0, +) / Double(readings.count)).rounded()
                            a.maxHR = readings.map(\.bpm).max()
                        }
                        hrCache[key] = a.avgHR.map { [$0, a.maxHR ?? $0] } ?? []
                    }
                }
                enriched.append(a)
            }
            health = enriched
            await SwimStore.shared.read(list.map(\.workout))   // each swim's lengths, matched to its plan
            UserDefaults.standard.set(hrCache, forKey: "health.hrCache")
        } catch {
            healthProblem = "Couldn't read Apple Health: \(error.localizedDescription)"
        }
    }
}

struct WorkoutRowInfo: Sendable {
    var title: String
    var sets: Int
    var kind: Activity.Kind = .gym
    var minutes: Double?
    /// Mean of the sets' heart rates, for workouts without Health's whole-workout average.
    var avgHR: Double?
    /// A working set heavier than any before it for that exercise (James, 12 Dec: a trophy in the list).
    var pr = false
}

struct ExerciseUsage: Sendable {
    var count = 0
    var last: Date?
}

enum ActivityBuilder {
    /// Changes when a workout is added, finished, deleted or edited (its sets' times or count change).
    @Sendable static func key(_ modelContext: ModelContext) throws -> String {
        let done = #Predicate<Workout> { $0.statusRaw == "completed" }
        var latest = FetchDescriptor<Workout>(predicate: done, sortBy: [SortDescriptor(\.endedAt, order: .reverse)])
        latest.fetchLimit = 1
        let sets = try modelContext.fetchCount(FetchDescriptor<WorkoutSet>())
        let edited = UserDefaults.standard.integer(forKey: "workouts.edits")
        // Calories can arrive from Health after the workout is saved, and they decide the day's main activity.
        let calories = try modelContext.fetchCount(FetchDescriptor<Workout>(predicate: #Predicate { $0.activeCalories != nil }))
        return "\(try modelContext.fetchCount(FetchDescriptor(predicate: done)))|\(sets)|\(edited)|\(calories)|"
            + "\(try modelContext.fetch(latest).first?.endedAt?.timeIntervalSince1970 ?? 0)"
    }

    /// Four flat fetches, then walking each completed set up to its workout: to-one links between objects already
    /// loaded need no further trips to the database. (Building full WorkoutRecords fetched every workout's blocks,
    /// exercises and sets separately: about 4.5 s for 838 workouts.)
    @Sendable static func build(_ modelContext: ModelContext) throws -> Built {
        let workouts = try modelContext.fetch(FetchDescriptor<Workout>(predicate: #Predicate { $0.statusRaw == "completed" }))
        _ = try modelContext.fetch(FetchDescriptor<WorkoutBlock>())
        let uses = try modelContext.fetch(FetchDescriptor<WorkoutExercise>())
        _ = try modelContext.fetch(FetchDescriptor<Exercise>())
        let sets = try modelContext.fetch(FetchDescriptor<WorkoutSet>(predicate: #Predicate { $0.statusRaw == "completed" }))

        struct Done { var names: Set<String> = []; var km = 0.0; var seconds = 0.0; var count = 0; var hr = 0.0; var hrSets = 0 }
        var done: [PersistentIdentifier: Done] = [:]
        for s in sets {
            guard let e = s.workoutExercise, let w = e.block?.workout else { continue }
            var d = done[w.persistentModelID] ?? Done()
            d.names.insert(e.exerciseName)
            d.km += (s.distanceM ?? 0) / 1000
            d.seconds += s.durationS ?? 0
            d.count += 1
            if let hr = s.avgHR { d.hr += hr; d.hrSets += 1 }
            done[w.persistentModelID] = d
        }
        let days = workouts.compactMap { w -> Activity? in
            guard let date = w.startedAt, let d = done[w.persistentModelID] else { return nil }
            let minutes = w.endedAt.map { $0.timeIntervalSince(date) / 60 } ?? d.seconds / 60
            var a = Activity.workout(date: date, name: w.name, exercises: Array(d.names), minutes: minutes, km: d.km)
            a.calories = w.activeCalories
            return a
        }.sorted { $0.date < $1.date }

        var usage: [PersistentIdentifier: ExerciseUsage] = [:]
        var counted = Set<[PersistentIdentifier]>()
        for use in uses {
            guard let id = use.exercise?.persistentModelID, let w = use.block?.workout,
                  w.statusRaw == WorkoutStatus.completed.rawValue else { continue }
            var u = usage[id] ?? ExerciseUsage()
            // Once per workout: a ramp block and its working block are one go at the exercise.
            if counted.insert([id, w.persistentModelID]).inserted { u.count += 1 }
            if let d = w.startedAt, d > (u.last ?? .distantPast) { u.last = d }
            usage[id] = u
        }
        // Personal records: walk each exercise's working sets in date order; a weight above every earlier one is
        // a PR for that workout (not the first time an exercise is done).
        var prs = Set<PersistentIdentifier>()
        var byExercise: [String: [(date: Date, weight: Double, workout: PersistentIdentifier)]] = [:]
        for s in sets where s.kindRaw == SetType.working.rawValue {
            guard let kg = s.weightKg, kg > 0, let e = s.workoutExercise, let w = e.block?.workout, let date = w.startedAt else { continue }
            byExercise[e.exerciseName.lowercased(), default: []].append((date, kg, w.persistentModelID))
        }
        for (_, list) in byExercise {
            var best: Double?
            var day: Date?
            var dayBest = 0.0
            // Sets of one workout compare against what came before that workout, not each other.
            for entry in list.sorted(by: { $0.date < $1.date }) {
                if entry.date != day {
                    if day != nil { best = max(best ?? 0, dayBest) }
                    day = entry.date; dayBest = 0
                }
                dayBest = max(dayBest, entry.weight)
                if let best, entry.weight > best { prs.insert(entry.workout) }
            }
        }
        // Blocks, exercises and sets are all loaded above, so titles cost no more trips to the database.
        var rows: [PersistentIdentifier: WorkoutRowInfo] = [:]
        for w in workouts {
            let d = done[w.persistentModelID]
            let minutes = w.startedAt.flatMap { s in w.endedAt.map { $0.timeIntervalSince(s) / 60 } }
            rows[w.persistentModelID] = WorkoutRowInfo(
                title: w.title, sets: d?.count ?? 0, kind: Activity.kind(exercises: Set((d?.names ?? []).map { $0.lowercased() })),
                minutes: minutes.flatMap { $0 > 0 && $0 < 600 ? $0 : nil },
                avgHR: d.flatMap { $0.hrSets > 0 ? $0.hr / Double($0.hrSets) : nil }, pr: prs.contains(w.persistentModelID))
        }
        return Built(days: days, usage: usage, rows: rows)
    }

    struct Built: Sendable {
        var days: [Activity]
        var usage: [PersistentIdentifier: ExerciseUsage]
        var rows: [PersistentIdentifier: WorkoutRowInfo]
    }
}

/// Runs SwiftData work off the main thread with its own context. (A model actor made via Task.detached still ran
/// on the main thread when profiled, freezing launch for about a second.) Only Sendable values come back.
enum Background {
    /// Background reads in flight, and whether a delete is being saved. A read that faults a row another
    /// context has just deleted is a SwiftData assertion, not an error (15 Dec crash: a workout deleted from
    /// Home while the Claude sync was reading workouts), so deletes and reads never overlap.
    private struct Gate { var readers = 0; var writing = false; var queued: [@MainActor () -> Void] = [] }
    private static let gate = OSAllocatedUnfairLock(uncheckedState: Gate())

    static func run<T: Sendable>(_ container: ModelContainer,
                                 _ body: @escaping @Sendable (ModelContext) throws -> T) async throws -> T {
        while !gate.withLockUnchecked({ g in
            guard !g.writing, g.queued.isEmpty else { return false }
            g.readers += 1
            return true
        }) {
            try? await Task.sleep(for: .milliseconds(30))
        }
        defer {
            let flush = gate.withLockUnchecked { g -> Bool in g.readers -= 1; return g.readers == 0 && !g.queued.isEmpty }
            if flush { Task { @MainActor in flushQueued() } }
        }
        return try await Task.detached(priority: .userInitiated) { try body(ModelContext(container)) }.value
    }

    /// A background change that can delete rows (Claude's edits, restores): runs alone, with no reads alongside.
    static func write<T: Sendable>(_ container: ModelContainer,
                                   _ body: @escaping @Sendable (ModelContext) throws -> T) async throws -> T {
        while !gate.withLockUnchecked({ g in
            guard g.readers == 0, !g.writing, g.queued.isEmpty else { return false }
            g.writing = true
            return true
        }) {
            try? await Task.sleep(for: .milliseconds(30))
        }
        defer {
            let flush = gate.withLockUnchecked { g -> Bool in g.writing = false; return !g.queued.isEmpty }
            if flush { Task { @MainActor in flushQueued() } }
        }
        return try await Task.detached(priority: .userInitiated) { try body(ModelContext(container)) }.value
    }

    /// Deletes (and saves) now if nothing is reading in the background, else as soon as the reads finish.
    /// `change` must save its own context.
    @MainActor static func delete(_ change: @escaping @MainActor () -> Void) {
        let now = gate.withLockUnchecked { g -> Bool in
            if g.readers == 0 && !g.writing && g.queued.isEmpty { g.writing = true; return true }
            g.queued.append(change)
            return false
        }
        guard now else { return }
        change()
        gate.withLockUnchecked { $0.writing = false }
    }

    @MainActor private static func flushQueued() {
        let work = gate.withLockUnchecked { g -> [@MainActor () -> Void] in
            guard g.readers == 0, !g.writing else { return [] }
            g.writing = true
            defer { g.queued = [] }
            return g.queued
        }
        guard !work.isEmpty else { return }
        for w in work { w() }
        gate.withLockUnchecked { $0.writing = false }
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
        case .golf: .golf
        case .traditionalStrengthTraining, .functionalStrengthTraining: .gym
        default: .other
        }
        let distance = [HKQuantityType(.distanceWalkingRunning), HKQuantityType(.distanceSwimming), HKQuantityType(.distanceCycling)]
            .compactMap { w.statistics(for: $0)?.sumQuantity()?.doubleValue(for: .meter()) }.first ?? 0
        self.init(date: w.startDate, kind: kind, name: type.displayName, minutes: w.duration / 60, km: distance / 1000)
        (avgHR, maxHR) = HealthWorkout.heartRate(of: w)
        calories = w.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie())
        measured = ActivityMetrics(w)
        healthID = w.uuid
        indoor = (w.metadata?[HKMetadataKeyIndoorWorkout] as? Bool) ?? (w.metadata?[HKMetadataKeyIndoorWorkout] as? NSNumber)?.boolValue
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
