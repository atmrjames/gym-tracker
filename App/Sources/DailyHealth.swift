import Foundation
import HealthKit
import GymCore

/// Body weight, HRV, resting heart rate and sleep per day from Apple Health, for Claude (Claude, 20 Dec: plans
/// shouldn't depend on the Google Sheets pipeline). Read only; sent with the library as kind "health", one item a day.
@MainActor enum DailyHealth {
    static let types: Set<HKObjectType> = [
        HKQuantityType(.bodyMass), HKQuantityType(.heartRateVariabilitySDNN), HKQuantityType(.restingHeartRate),
        HKCategoryType(.sleepAnalysis),
    ]
    private static var asked = false

    /// Shows the Health prompt once, off the sync, then syncs again so the days go to Claude.
    static func askIfNeeded() {
        guard !asked, HKHealthStore.isHealthDataAvailable() else { return }
        asked = true
        Task { @MainActor in
            try? await HealthWorkout.store.requestAuthorization(toShare: Set<HKSampleType>(), read: types)
            CloudSync.shared.schedule(after: 1)
        }
    }

    /// The last `days` days, oldest first, as library items keyed by day ("2026-12-20").
    static func items(days: Int = 30) async -> [SyncLibraryItem] {
        guard HKHealthStore.isHealthDataAvailable() else { return [] }
        let store = HealthWorkout.store
        // Never wait for the Health prompt inside a sync: an unanswered prompt held the whole sync, plans included
        // (20 Dec). Ask on the side; once answered, sync again.
        let status = try? await store.statusForAuthorizationRequest(toShare: Set<HKSampleType>(), read: types)
        guard status == .unnecessary else {
            askIfNeeded()
            return []
        }
        let cal = Calendar.current
        let from = cal.date(byAdding: .day, value: -days, to: cal.startOfDay(for: .now))!
        let window = HKQuery.predicateForSamples(withStart: from, end: nil)
        func quantities(_ id: HKQuantityTypeIdentifier) async -> [HKQuantitySample] {
            (try? await HKSampleQueryDescriptor(predicates: [.quantitySample(type: HKQuantityType(id), predicate: window)],
                                                sortDescriptors: [SortDescriptor(\.startDate)]).result(for: store)) ?? []
        }
        var days: [String: [String: JSONValue]] = [:]
        func key(_ d: Date) -> String { DayPlan.key(d, calendar: cal) }
        func average(_ samples: [HKQuantitySample], _ unit: HKUnit, _ field: String, digits: Double) {
            for (day, group) in Dictionary(grouping: samples, by: { key($0.startDate) }) {
                let mean = group.map { $0.quantity.doubleValue(for: unit) }.reduce(0, +) / Double(group.count)
                days[day, default: [:]][field] = .number((mean * digits).rounded() / digits)
            }
        }
        // The day's last weigh-in.
        for s in await quantities(.bodyMass) { days[key(s.startDate), default: [:]]["weightKg"] = .number((s.quantity.doubleValue(for: .gramUnit(with: .kilo)) * 10).rounded() / 10) }
        average(await quantities(.heartRateVariabilitySDNN), .secondUnit(with: .milli), "hrvMs", digits: 1)
        average(await quantities(.restingHeartRate), HKUnit.count().unitDivided(by: .minute()), "restingHR", digits: 1)
        // Sleep: time asleep (core, deep, REM or unspecified) counted to the day he woke up.
        let sleep = (try? await HKSampleQueryDescriptor(predicates: [.categorySample(type: HKCategoryType(.sleepAnalysis), predicate: window)],
                                                        sortDescriptors: [SortDescriptor(\.startDate)]).result(for: store)) ?? []
        let asleep: Set<Int> = [HKCategoryValueSleepAnalysis.asleepCore.rawValue, HKCategoryValueSleepAnalysis.asleepDeep.rawValue,
                                HKCategoryValueSleepAnalysis.asleepREM.rawValue, HKCategoryValueSleepAnalysis.asleepUnspecified.rawValue]
        // The Watch and another sleep app can both record a night: overlapping time counts once.
        func hours(_ samples: [HKCategorySample]) -> [String: Double] {
            var byDay: [String: [(Date, Date)]] = [:]
            for s in samples { byDay[key(s.endDate), default: []].append((s.startDate, s.endDate)) }
            return byDay.mapValues { spans in
                var total = 0.0, end = Date.distantPast
                for (a, b) in spans.sorted(by: { $0.0 < $1.0 }) {
                    let from = max(a, end)
                    if b > from { total += b.timeIntervalSince(from) }
                    end = max(end, b)
                }
                return total / 3600
            }
        }
        let asleepSamples = sleep.filter { asleep.contains($0.value) }
        let slept = hours(asleepSamples), deep = hours(asleepSamples.filter { $0.value == HKCategoryValueSleepAnalysis.asleepDeep.rawValue })
        for (day, h) in slept {
            days[day, default: [:]]["sleepH"] = .number((h * 10).rounded() / 10)
            if let d = deep[day] { days[day]!["deepSleepH"] = .number((d * 10).rounded() / 10) }
        }
        // When he fell asleep and woke (Claude, 20 Dec: bedtime is a training priority): the night's first and last
        // asleep moments, counted to the day he woke, as local times ("22:47").
        let clock = DateFormatter(); clock.dateFormat = "HH:mm"; clock.locale = Locale(identifier: "en_AU_POSIX")
        for (day, group) in Dictionary(grouping: asleepSamples, by: { key($0.endDate) }) {
            guard let first = group.map(\.startDate).min(), let last = group.map(\.endDate).max() else { continue }
            days[day, default: [:]]["sleepStart"] = .string(clock.string(from: first))
            days[day]!["sleepEnd"] = .string(clock.string(from: last))
        }
        // Today's figures are still coming in: marked partial, and the flag goes once the day is over.
        let today = key(.now)
        if days[today] != nil { days[today]!["partial"] = .bool(true) }
        return days.keys.sorted().map { SyncLibraryItem(kind: "health", key: $0, doc: days[$0]!) }
    }
}
