import Foundation

/// What James says he did on a past day, where the log has it wrong or missing (James, 23 Dec: edit a previous
/// day's activity from the calendar and the streak). It stands in for that day's workouts in the calendar and the
/// 3-on/1-off cycle; the workouts themselves aren't touched. Stored by calendar day, as plans are.
public enum DayEdits {
    /// The activities with each edited day's replaced. A rest day has none. Any other day has what was set (the
    /// logged session of that type if there is one, for its own numbers) and still its light workouts.
    public static func apply(_ edits: [String: DayPlan], to activities: [Activity], calendar: Calendar = .current) -> [Activity] {
        guard !edits.isEmpty else { return activities }
        var byDay: [Date: DayPlan] = [:]
        for (key, plan) in edits {
            if let day = DayPlan.date(fromKey: key, calendar: calendar) { byDay[calendar.startOfDay(for: day)] = plan }
        }
        var logged = Set<Date>()
        var out = activities.filter { a in
            let day = calendar.startOfDay(for: a.date)
            guard let plan = byDay[day] else { return true }
            guard let set = plan.activity(on: day, calendar: calendar) else { return false }
            if a.kind == set.kind, a.counts || !set.counts, a.kind != .other || (a.name == "Cycling") == plan.isRide {
                logged.insert(day)
                return true
            }
            return !a.counts
        }
        for (day, plan) in byDay where !logged.contains(day) {
            if let a = plan.activity(on: day, calendar: calendar) { out.append(a) }
        }
        return out
    }

    /// "- Mon 21 Dec 2026: Swim" for the context pack, oldest first.
    public static func lines(_ edits: [String: DayPlan], since: Date, calendar: Calendar = .current) -> [String] {
        edits.sorted { $0.key < $1.key }.compactMap { key, plan in
            guard let day = DayPlan.date(fromKey: key, calendar: calendar), day >= since else { return nil }
            return "- \(HistoryCSV.day(day)): \(plan.label)"
        }
    }
}

public extension DayPlan {
    /// The day's activity when it's set by hand, at midday; nil for a rest day.
    func activity(on day: Date, calendar: Calendar = .current) -> Activity? {
        let (kind, name): (Activity.Kind, String) = switch self {
        case .gym: (.gym, "Gym")
        case .run, .runZ2, .runZ3, .runAllOut: (.run, "Running")
        case .swim: (.swim, "Swimming")
        case .walk: (.walk, "Walking")
        case .football: (.football, "Football")
        case .golf: (.golf, "Golf")
        case .cycleIndoor, .cycleOutdoor: (.other, "Cycling")
        case .other, .rest, .breakDay, .injured, .sick, .holiday, .busy: (.other, "Workout")
        }
        guard !isRestLike else { return nil }
        let noon = calendar.date(bySettingHour: 12, minute: 0, second: 0, of: day) ?? day
        // Other exercise counts from 20 minutes; he set it as the day's activity, so it does.
        var a = Activity(date: noon, kind: kind, name: name, minutes: kind == .other ? 20 : 0)
        if isRide { a.indoor = self == .cycleIndoor }
        return a
    }
}

public extension DayPlan {
    /// Whether that day's plan has been done: something of its type is logged on it. Any run does for a run of any
    /// intensity, and any ride for a ride. A rest day is never done.
    func isDone(on day: Date, in activities: [Activity], calendar: Calendar = .current) -> Bool {
        guard let planned = activity(on: day, calendar: calendar) else { return false }
        return activities.contains { a in
            guard a.kind == planned.kind, calendar.isDate(a.date, inSameDayAs: day) else { return false }
            return a.kind != .other || a.name.localizedCaseInsensitiveContains("cycling") == isRide
        }
    }
}
