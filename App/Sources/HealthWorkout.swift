import CoreLocation
import Foundation
import HealthKit
import SwiftData
import GymCore
import GymStore

/// Saves each finished app workout to Apple Health once, with its session effort as the Apple Fitness effort
/// score, and reads its calories back for the summary. Until the Watch app records the workout live (next
/// round), the workout is written when it ends, from its start and end times.
@MainActor
enum HealthWorkout {
    static let store = HKHealthStore()
    private static let askedKey = "health.write.asked"
    private static let effort = HKQuantityType(.workoutEffortScore)

    /// Only workouts logged in the app; FitBod history and hand-added workouts may already be in Health.
    static func belongsInHealth(_ w: Workout) -> Bool {
        !w.isTest && w.statusRaw == WorkoutStatus.completed.rawValue && w.startedAt != nil && w.endedAt != nil
            && (w.sourceRaw == WorkoutSource.app.rawValue || w.sourceRaw == WorkoutSource.plan.rawValue)
            && w.executionOrder.contains { $0.status == .completed }
    }

    /// Kept out of Apple Health (James, 15 Dec); he deletes them from the app after trying something.
    nonisolated static func isTestPlan(_ planID: String?) -> Bool { planID?.hasPrefix("test-") == true }

    static func authorise() async -> Bool {
        guard HKHealthStore.isHealthDataAvailable() else { return false }
        let share: Set<HKSampleType> = [HKObjectType.workoutType(), effort]
        let read: Set<HKObjectType> = [HKObjectType.workoutType(), effort, HKQuantityType(.estimatedWorkoutEffortScore),
                                       HKQuantityType(.activeEnergyBurned), HKQuantityType(.heartRate)]
        do {
            try await store.requestAuthorization(toShare: share, read: read)
            UserDefaults.standard.set(true, forKey: askedKey)
            return store.authorizationStatus(for: HKObjectType.workoutType()) == .sharingAuthorized
        } catch { return false }
    }

    /// Called when a workout ends. Idempotent: the workout carries the app's ID, so a retry finds it.
    static func save(_ w: Workout, _ context: ModelContext) async {
        guard belongsInHealth(w), w.healthKitWorkoutID == nil, await authorise(),
              let start = w.startedAt, let end = w.endedAt else { return }
        do {
            let hk: HKWorkout
            // `??` takes an autoclosure, which can't await: look the two up in turn.
            var found = try await find(uid: w.uid)
            if found == nil { found = try await overlappingWorkout(w.isWholeRide ? [.cycling] : [.traditionalStrengthTraining, .functionalStrengthTraining], start: start, end: end) }
            if let existing = found {
                hk = existing   // already saved, or recorded by a Watch: one Health workout per session
            } else if WatchLink.shared.recorded(w.uid) {
                return          // the Watch saves it; it reaches the iPhone's Health a little later, so try again then
            } else {
                let configuration = HKWorkoutConfiguration()
                configuration.activityType = w.isWholeRide ? .cycling : .functionalStrengthTraining
                configuration.locationType = .indoor
                let builder = HKWorkoutBuilder(healthStore: store, configuration: configuration, device: .local())
                try await builder.beginCollection(at: start)
                var metadata: [String: Any] = [HKMetadataKeyExternalUUID: w.uid.uuidString, HKMetadataKeyWorkoutBrandName: w.title,
                                               HKMetadataKeyIndoorWorkout: true]
                if let t = w.temperatureC { metadata[HKMetadataKeyWeatherTemperature] = HKQuantity(unit: .degreeCelsius(), doubleValue: t) }
                if let h = w.humidity { metadata[HKMetadataKeyWeatherHumidity] = HKQuantity(unit: .percent(), doubleValue: h * 100) }
                try await builder.addMetadata(metadata)
                try await builder.endCollection(at: end)
                guard let saved = try await builder.finishWorkout() else { return }
                hk = saved
            }
            w.healthKitWorkoutID = hk.uuid
            await heartRatePerSet(w)
            try? context.save()
            if let rpe = w.sessionRPE { await relate(rpe, to: hk) }
            Exporter.shared.schedule()
        } catch {
            // Tried again at the next launch.
        }
    }

    /// The summary's effort grid: Apple Fitness shows it on the workout; choosing again replaces it.
    static func effortChanged(_ w: Workout) async {
        guard let rpe = w.sessionRPE, let id = w.healthKitWorkoutID, let hk = try? await workout(id) else { return }
        await relate(rpe, to: hk)
    }

    /// Active calories during the workout, from whatever recorded them (usually the Watch).
    static func calories(_ w: Workout) async -> Double? {
        guard UserDefaults.standard.bool(forKey: askedKey), let start = w.startedAt, let end = w.endedAt else { return nil }
        let descriptor = HKStatisticsQueryDescriptor(
            predicate: .quantitySample(type: HKQuantityType(.activeEnergyBurned),
                                       predicate: HKQuery.predicateForSamples(withStart: start, end: end, options: [])),
            options: .cumulativeSum)
        let kcal = try? await descriptor.result(for: store)?.sumQuantity()?.doubleValue(for: .kilocalorie())
        return kcal.flatMap { $0 > 0 ? $0 : nil }
    }

    /// At launch: finish any recent workout whose save didn't go through (no signal, app killed, Health busy).
    static func retryUnsaved(_ context: ModelContext) async {
        guard UserDefaults.standard.bool(forKey: askedKey) else { return }
        let since = Date.now.addingTimeInterval(-7 * 86_400)
        let unsaved = (try? context.fetch(FetchDescriptor<Workout>(predicate: #Predicate {
            $0.statusRaw == "completed" && $0.healthKitWorkoutID == nil && $0.sourceRaw != "fitbod"
        }))) ?? []
        for w in unsaved where (w.endedAt ?? .distantPast) > since && belongsInHealth(w) { await save(w, context) }
    }

    struct BackfillReport: Sendable {
        var checked = 0, noHealthWorkout = 0, rated = 0, estimated = 0, weather = 0, weatherKit = 0, weatherMissing = 0, symbols = 0
        var heartRate = 0, endTimes = 0
        var text: String {
            "Checked \(checked) workouts. Effort added to \(rated + estimated)"
                + (estimated > 0 ? " (\(estimated) estimated by Apple)" : "") + "; weather added to \(weather + weatherKit)" + (weatherKit > 0 ? " (\(weatherKit) from Apple Weather's history for where you are now)" : "") + "."
                + (symbols > 0 ? " Conditions added to \(symbols)." : "")
                + (heartRate > 0 ? " Average heart rate added to \(heartRate)." : "")
                + (noHealthWorkout > 0 ? " \(noHealthWorkout) have no matching workout in Health." : "")
                + (weatherMissing > 0 ? " \(weatherMissing) still have no weather." : "")
        }
    }

    /// Fills finished workouts' missing session effort and weather from the matching workout in Apple Health (as
    /// Fitness shows them): the effort you rated, else Apple's estimate, else a rating saved at that time but not
    /// linked; weather from the workout's own metadata. Never overwrites what the app has. Runs once in full, then
    /// at most daily over the last 30 days; Data › Fill from Apple Health runs it in full again.
    @discardableResult
    static func backfill(_ context: ModelContext, full: Bool = false) async -> BackfillReport? {
        guard UserDefaults.standard.bool(forKey: askedKey) else { return nil }
        // v8: heart rate also from the Watch's readings over the session, when Health's copy of the workout has no
        // average (FitBod's copies, 20 Nov on): one full pass.
        let lastKey = "health.backfill.v8"
        let last = full ? nil : UserDefaults.standard.object(forKey: lastKey) as? Date
        if let last, last > .now.addingTimeInterval(-20 * 3600) { return nil }
        _ = await authorise()   // asks once more for Apple's estimated effort, added in this version
        let since = last.map { $0.addingTimeInterval(-30 * 86_400) } ?? .distantPast
        // The "anything missing" test is done here: in the #Predicate it was too much for the type checker.
        guard let all = try? context.fetch(FetchDescriptor<Workout>(predicate: #Predicate {
            $0.statusRaw == "completed" && $0.startedAt != nil
        })) else { return nil }
        // v5 took end times from Health workouts left running for days: clear any FitBod end it set that gives
        // a session over 3 hours or under 3 minutes (FitBod's own export has none), so this pass redoes them.
        if !UserDefaults.standard.bool(forKey: "health.endfix.v6") {
            for w in all where w.sourceRaw == WorkoutSource.fitbod.rawValue {
                if let s = w.startedAt, let e = w.endedAt, !(180...3 * 3600).contains(e.timeIntervalSince(s)) { w.endedAt = nil }
            }
            try? context.save()
            UserDefaults.standard.set(true, forKey: "health.endfix.v6")
        }
        let candidates = all.filter {
            ($0.sessionRPE == nil || $0.temperatureC == nil || $0.weatherSymbol == nil || $0.avgHeartRate == nil
                || $0.activeCalories == nil || $0.endedAt == nil)
                && ($0.startedAt ?? .distantPast) >= since
        }
        var report = BackfillReport()
        guard !candidates.isEmpty else { UserDefaults.standard.set(Date.now, forKey: lastKey); return report }
        let when = HKQuery.predicateForSamples(withStart: since == .distantPast ? nil : since.addingTimeInterval(-86_400), end: nil)
        guard let health = try? await HKSampleQueryDescriptor(predicates: [.workout(when)], sortDescriptors: [])
            .result(for: store) else { return nil }
        // Not the proof-of-concept app's test workouts, nor anything under 3 minutes.
        let usable = health.filter { $0.sourceRevision.source.bundleIdentifier != "com.atmrjames.gympoc" && $0.duration >= 180 }
        let gym = usable.filter { gymTypes.contains($0.workoutActivityType) }
        var here: CLLocation?? = nil   // looked up once, only if Health has no weather for something
        for w in candidates {
            guard let start = w.startedAt else { continue }
            report.checked += 1
            // FitBod's export included runs, walks and swims from Health as one-exercise workouts: when no gym
            // workout matches, those match any type.
            var hk = match(start: start, end: w.endedAt, in: gym)
            if hk == nil, w.exerciseNames.count == 1 { hk = match(start: start, end: w.endedAt, in: usable) }
            if hk == nil { report.noHealthWorkout += 1 }
            if w.endedAt == nil, let hk, hk.endDate > start, (180...3 * 3600).contains(hk.duration) {
                // FitBod's export has no end time: Health's copy of the session does (James, 11 Dec: gym rows had
                // no duration).
                w.endedAt = start.addingTimeInterval(hk.duration)
                report.endTimes += 1
            }
            if w.avgHeartRate == nil, let hk {
                (w.avgHeartRate, w.maxHeartRate) = heartRate(of: hk)
                if w.avgHeartRate != nil { report.heartRate += 1 }
            }
            if w.avgHeartRate == nil {
                // No Health workout, but the sets have the Watch's readings: their average.
                let hrs = w.executionOrder.compactMap(\.avgHR)
                if !hrs.isEmpty {
                    w.avgHeartRate = (hrs.reduce(0, +) / Double(hrs.count)).rounded()
                    w.maxHeartRate = w.executionOrder.compactMap(\.maxHR).max()
                    report.heartRate += 1
                }
            }
            if w.avgHeartRate == nil, let end = w.endedAt, end > start, start > .now.addingTimeInterval(-2 * 365 * 86_400) {
                // Health's workout had no average (FitBod's copies don't carry one), but the Watch was measuring
                // all along: the readings over the session, as the heart-rate chart shows them (James, 12 Dec:
                // rows only showed heart rate after the workout had been opened).
                let readings = await heartRates(from: start, to: end)
                if !readings.isEmpty {
                    w.avgHeartRate = (readings.map(\.bpm).reduce(0, +) / Double(readings.count)).rounded()
                    w.maxHeartRate = readings.map(\.bpm).max()
                    report.heartRate += 1
                }
            }
            if w.activeCalories == nil, let hk {
                w.activeCalories = hk.statistics(for: HKQuantityType(.activeEnergyBurned))?.sumQuantity()?.doubleValue(for: .kilocalorie())
            }
            if w.sessionRPE == nil, let hk, let e = await effort(for: hk) {
                w.sessionRPE = e.score.rounded()
                if e.estimated { report.estimated += 1 } else { report.rated += 1 }
            }
            if w.temperatureC == nil {
                if let hk, let weather = HealthWeather(hk) {
                    w.temperatureC = weather.temperatureC
                    w.humidity = weather.humidity
                    w.weatherCondition = weather.condition
                    w.weatherSymbol = weather.symbol
                    report.weather += 1
                } else if start > weatherKitHistoryStarts {
                    // No weather in Health (an indoor workout the Watch didn't record): Apple Weather's history for
                    // that hour, where the phone is now (the gym is nearby).
                    if here == nil { here = .some(await WorkoutWeather.location()) }
                    if let location = here ?? nil, let c = try? await WorkoutWeather.conditions(at: location, on: start) {
                        w.temperatureC = c.temperature
                        w.humidity = c.humidity
                        w.weatherCondition = c.condition
                        w.weatherSymbol = c.symbol
                        report.weatherKit += 1
                    } else {
                        report.weatherMissing += 1
                    }
                } else {
                    report.weatherMissing += 1
                }
            }
            if w.temperatureC != nil, w.weatherSymbol == nil, start > weatherKitHistoryStarts {
                // Health's weather often has no condition: take the condition and symbol from Apple Weather's
                // history, keeping Health's temperature.
                if here == nil { here = .some(await WorkoutWeather.location()) }
                if let location = here ?? nil, let c = try? await WorkoutWeather.conditions(at: location, on: start) {
                    w.weatherCondition = c.condition
                    w.weatherSymbol = c.symbol
                    report.symbols += 1
                }
            }
            if report.checked % 100 == 0 { try? context.save() }
        }
        try? context.save()
        if report.rated + report.estimated + report.weather + report.weatherKit + report.symbols > 0 { Exporter.shared.schedule() }
        if report.heartRate + report.endTimes > 0 { await ActivityLog.shared.refresh(context.container, force: true) }
        UserDefaults.standard.set(Date.now, forKey: lastKey)
        return report
    }

    /// Apple Weather's hourly history goes back to August 2021.
    private static let weatherKitHistoryStarts = DateComponents(calendar: .current, year: 2021, month: 8, day: 1).date!

    /// Workout types a gym session is saved as (FitBod, the Watch's Workout app, this app); not runs or rides.
    private static let gymTypes: Set<HKWorkoutActivityType> = [
        .traditionalStrengthTraining, .functionalStrengthTraining, .coreTraining, .crossTraining,
        .highIntensityIntervalTraining, .mixedCardio, .flexibility, .other,
    ]

    /// The Health workout that overlaps this one most; else the one starting nearest it within two hours (FitBod's
    /// times can be the end, or a few minutes out).
    private static func match(start: Date, end: Date?, in health: [HKWorkout]) -> HKWorkout? {
        let finish = max(end ?? start.addingTimeInterval(3600), start.addingTimeInterval(60))
        func overlap(_ hk: HKWorkout) -> TimeInterval { min(finish, hk.endDate).timeIntervalSince(max(start, hk.startDate)) }
        if let best = health.filter({ overlap($0) > 0 }).max(by: { overlap($0) < overlap($1) }) { return best }
        return health.filter { abs($0.startDate.timeIntervalSince(start)) < 2 * 3600 || abs($0.endDate.timeIntervalSince(start)) < 2 * 3600 }
            .min { abs($0.startDate.timeIntervalSince(start)) < abs($1.startDate.timeIntervalSince(start)) }
    }

    /// The effort Fitness shows for a workout: the one rated, else Apple's estimate, else a rating saved during it.
    static func effort(for hk: HKWorkout) async -> (score: Double, estimated: Bool)? {
        let related = HKQuery.predicateForWorkoutEffortSamplesRelated(workout: hk, activity: nil)
        if let v = await latest(effort, related) { return (v, false) }
        if let v = await latest(estimatedEffort, related) { return (v, true) }
        let during = HKQuery.predicateForSamples(withStart: hk.startDate.addingTimeInterval(-60), end: hk.endDate.addingTimeInterval(60))
        if let v = await latest(effort, during) { return (v, false) }
        return nil
    }

    private static let estimatedEffort = HKQuantityType(.estimatedWorkoutEffortScore)

    private static func latest(_ type: HKQuantityType, _ predicate: NSPredicate) async -> Double? {
        let samples = try? await HKSampleQueryDescriptor(predicates: [.quantitySample(type: type, predicate: predicate)],
                                                         sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)], limit: 1)
            .result(for: store)
        return samples?.first?.quantity.doubleValue(for: .appleEffortScore())
    }

    /// Average and peak heart rate for each set, from its start to when it was logged (needs the Watch).
    static func heartRatePerSet(_ w: Workout) async {
        guard let start = w.startedAt, let end = w.endedAt else { return }
        let sets = w.executionOrder.filter { $0.status == .completed && $0.avgHR == nil }
        let windows = sets.compactMap { s in s.startedAt.flatMap { a in s.loggedAt.map { HeartRate.Window(id: s.uid, start: a, end: $0) } } }
        guard !windows.isEmpty else { return }
        let readings = await heartRates(from: start, to: end)
        let results = HeartRate.perSet(readings, windows: windows)
        for s in sets { if let r = results[s.uid] { s.avgHR = r.avg; s.maxHR = r.max } }
        // The whole workout's too, so the recent list shows it straight away (James, 12 Dec).
        if w.avgHeartRate == nil, !readings.isEmpty {
            w.avgHeartRate = (readings.map(\.bpm).reduce(0, +) / Double(readings.count)).rounded()
            w.maxHeartRate = readings.map(\.bpm).max()
        }
    }

    /// Health's average and peak heart rate for a workout, in bpm.
    nonisolated static func heartRate(of hk: HKWorkout) -> (avg: Double?, max: Double?) {
        let stats = hk.statistics(for: HKQuantityType(.heartRate))
        let bpm = HKUnit.count().unitDivided(by: .minute())
        return (stats?.averageQuantity()?.doubleValue(for: bpm), stats?.maximumQuantity()?.doubleValue(for: bpm))
    }

    static func heartRates(from start: Date, to end: Date) async -> [HeartRate.Reading] {
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end)
        let bpm = HKUnit.count().unitDivided(by: .minute())
        return await withCheckedContinuation { continuation in
            let readings = ReadingCollector()
            let query = HKQuantitySeriesSampleQuery(quantityType: HKQuantityType(.heartRate), predicate: predicate) { _, quantity, interval, _, done, error in
                if let quantity, let interval { readings.append(HeartRate.Reading(date: interval.start, bpm: quantity.doubleValue(for: bpm))) }
                if done || error != nil, let all = readings.finish() { continuation.resume(returning: all) }
            }
            store.execute(query)
            // With no readings (or no permission) the query may never call back: give up after a few seconds with
            // what it has, so the heart-rate chart doesn't spin for ever.
            DispatchQueue.global().asyncAfter(deadline: .now() + 6) {
                if let all = readings.finish() {
                    store.stop(query)
                    continuation.resume(returning: all)
                }
            }
        }
    }

    /// Gathers the query's readings across its callbacks (which HealthKit may call on any thread), and hands them
    /// over exactly once.
    private final class ReadingCollector: @unchecked Sendable {
        private let lock = NSLock()
        private var readings: [HeartRate.Reading] = []
        private var finished = false

        func append(_ r: HeartRate.Reading) { lock.withLock { readings.append(r) } }

        /// The readings the first time it's called; nil after that.
        func finish() -> [HeartRate.Reading]? {
            lock.withLock {
                guard !finished else { return nil }
                finished = true
                return readings
            }
        }
    }

    private static func relate(_ rpe: Double, to hk: HKWorkout) async {
        let sample = HKQuantitySample(type: effort, quantity: HKQuantity(unit: .appleEffortScore(), doubleValue: min(10, max(1, rpe))),
                                      start: hk.startDate, end: hk.endDate)
        try? await store.relateWorkoutEffortSample(sample, with: hk, activity: nil)
    }

    private static func find(uid: UUID) async throws -> HKWorkout? {
        let predicate = HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeyExternalUUID, allowedValues: [uid.uuidString])
        return try await HKSampleQueryDescriptor(predicates: [.workout(predicate)], sortDescriptors: [], limit: 1)
            .result(for: store).first
    }

    private static func workout(_ id: UUID) async throws -> HKWorkout? {
        try await HKSampleQueryDescriptor(predicates: [.workout(HKQuery.predicateForObject(with: id))], sortDescriptors: [], limit: 1)
            .result(for: store).first
    }

    /// A workout of the same sort from another app (say the Watch's Workout app) covering most of this one.
    private static func overlappingWorkout(_ types: [HKWorkoutActivityType], start: Date, end: Date) async throws -> HKWorkout? {
        let window = HKQuery.predicateForSamples(withStart: start.addingTimeInterval(-3600), end: end.addingTimeInterval(3600))
        let candidates = try await HKSampleQueryDescriptor(predicates: [.workout(window)], sortDescriptors: []).result(for: store)
        let length = max(end.timeIntervalSince(start), 1)
        return candidates.first { hk in
            types.contains(hk.workoutActivityType)
                && (min(hk.endDate, end).timeIntervalSince(max(hk.startDate, start))) / length > 0.5
        }
    }
}

extension Workout {
    /// Started from Home's "Start test workout".
    var isTest: Bool { HealthWorkout.isTestPlan(planID) }
}
