import Foundation

/// What James plans to do on a day (James, 12 Dec: pick today or a later day on the calendar and set rest, run,
/// swim, gym and so on). Stored by calendar day ("2026-12-14").
public enum DayPlan: String, Codable, Sendable, CaseIterable {
    case gym, run, swim, walk, football, golf, other, rest

    public var label: String {
        switch self {
        case .gym: "Gym"
        case .run: "Run"
        case .swim: "Swim"
        case .walk: "Walk"
        case .football: "Football"
        case .golf: "Golf"
        case .other: "Other"
        case .rest: "Rest"
        }
    }

    /// Whether the day would count as active for the 3-on/1-off cycle (a walk might not; golf never does).
    public var active: Bool { self != .rest && self != .golf && self != .walk }

    public static func key(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    public static func date(fromKey key: String, calendar: Calendar = .current) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    /// Warnings for the plan against the rolling cycle: four active days in a row (the fourth should be rest), or
    /// two rest days in four. `done` is each past day's activity; days without a plan are left out of the check.
    public static func warnings(plans: [String: DayPlan], done: [Date: Bool], from today: Date, days: Int = 14,
                                calendar: Calendar = .current) -> [String] {
        let start = calendar.startOfDay(for: today)
        var out: [String] = []
        // Active or not for each day from 3 days ago: past days from what was done, today and later from the plan.
        var flags: [(date: Date, active: Bool?)] = []
        for i in -3..<days {
            let d = calendar.date(byAdding: .day, value: i, to: start)!
            if let plan = plans[key(d, calendar: calendar)], i >= 0 { flags.append((d, plan.active)) }
            else if i < 0 || (i == 0 && done[d] == true) { flags.append((d, done[d] ?? false)) }
            else { flags.append((d, nil)) }
        }
        let fmt = DateFormatter()
        fmt.calendar = calendar; fmt.timeZone = calendar.timeZone; fmt.locale = Locale(identifier: "en_AU")
        fmt.dateFormat = "EEE d MMM"
        for i in 3..<flags.count {
            let window = flags[(i - 3)...i]
            guard window.allSatisfy({ $0.active != nil }) else { continue }
            let active = window.filter { $0.active == true }.count
            if active == 4 { out.append("\(fmt.string(from: flags[i].date)) would be a 4th active day in a row: the cycle has a rest day after 3.") }
            if active < 3 { out.append("\(fmt.string(from: flags[i].date)): only \(active) active days in the 4 to then, so the streak would break.") }
        }
        return out
    }
}
