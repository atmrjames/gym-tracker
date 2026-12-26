import Foundation

public extension Activity {
    /// How much of a day this was: its active calories (James, 26 Dec: the day takes the highest-calorie one). Where
    /// Health has none (FitBod's older gym sessions), a typical 6 kcal a minute, and a usual session's length for a gym
    /// workout with no times either.
    var load: Double {
        if let calories, calories > 0 { return calories }
        return (minutes == 0 && kind == .gym ? 45 : minutes) * 6
    }

    /// What it would be called if picked for a day.
    var dayType: DayPlan {
        switch kind {
        case .gym: .gym
        case .run: .run(avgHR: avgHR)
        case .walk: .walk
        case .swim: .swim
        case .football: .football
        case .golf: .golf
        case .other: name == "Cycling" ? (indoor == true ? .cycleIndoor : .cycleOutdoor) : .other
        }
    }

    /// Two records of one session (the Watch's and FitBod's, or Health's and the app's): they overlap, or, when one
    /// has no length to go by, start within 15 minutes. Two real sessions one after the other are two: a 3-minute
    /// warm-up ride used to swallow the hour-long one that began 11 minutes later (James, 26 Dec).
    static func sameSession(_ a: Date, _ aEnd: Date, _ b: Date, _ bEnd: Date) -> Bool {
        if min(aEnd, bEnd) > max(a, b) { return true }
        let noLength = min(aEnd.timeIntervalSince(a), bEnd.timeIntervalSince(b)) < 60
        return noLength && abs(a.timeIntervalSince(b)) < 15 * 60
    }
}

public extension DayPlan {
    /// Any run is a run whatever its intensity, and any ride a ride.
    func sameType(as other: DayPlan) -> Bool { self == other || isRun && other.isRun || isRide && other.isRide }
}

/// Which of a day's activities stands for it in the calendar, the streak tiles and the widgets.
public enum MainActivity {
    /// Each day's main activity: the type picked by hand if it was done that day; else the one with the most
    /// calories, from those that count towards the cycle if any do. Keyed by the start of the day.
    public static func byDay(_ activities: [Activity], picks: [String: DayPlan] = [:], calendar: Calendar = .current) -> [Date: Activity] {
        var picked: [Date: DayPlan] = [:]
        for (key, plan) in picks {
            if let day = DayPlan.date(fromKey: key, calendar: calendar) { picked[calendar.startOfDay(for: day)] = plan }
        }
        var best: [Date: Activity] = [:]
        for a in activities {
            let day = calendar.startOfDay(for: a.date)
            guard let b = best[day] else { best[day] = a; continue }
            func rank(_ x: Activity) -> (Int, Int, Double) {
                (picked[day].map { $0.sameType(as: x.dayType) } == true ? 1 : 0, x.counts ? 1 : 0, x.load)
            }
            if rank(a) > rank(b) { best[day] = a }
        }
        return best
    }

    /// The different types logged on a day, most calories first, to pick the main one from.
    public static func types(on day: Date, in activities: [Activity], calendar: Calendar = .current) -> [DayPlan] {
        var out: [DayPlan] = []
        for a in activities.filter({ calendar.isDate($0.date, inSameDayAs: day) }).sorted(by: { $0.load > $1.load })
        where !out.contains(where: { $0.sameType(as: a.dayType) }) { out.append(a.dayType) }
        return out
    }
}
