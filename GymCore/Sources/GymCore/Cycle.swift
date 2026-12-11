import Foundation

/// Something that may make a day active: a gym workout from the app, or a workout from Apple Health.
public struct Activity: Equatable, Sendable, Codable {
    public enum Kind: String, Sendable, Codable { case gym, run, swim, football, walk, other }
    public var date: Date
    public var kind: Kind
    public var name: String
    public var minutes: Double
    public var km: Double
    /// From Apple Health: the effort rated in Fitness (or Apple's estimate), and the weather saved with it.
    public var effort: Double? = nil
    public var effortEstimated = false
    public var temperatureC: Double? = nil
    public var humidity: Double? = nil
    public var weatherCondition: String? = nil

    public init(date: Date, kind: Kind, name: String, minutes: Double = 0, km: Double = 0) {
        self.date = date; self.kind = kind; self.name = name; self.minutes = minutes; self.km = km
    }

    /// Spec section 8: gym, any run, swim or football; walks only over 10 km; anything else from 20 minutes.
    public var counts: Bool {
        switch kind {
        case .gym, .run, .swim, .football: true
        case .walk: km > 10
        case .other: minutes >= 20
        }
    }
}

public extension Activity {
    /// A completed app or FitBod workout. FitBod logged runs and walks as one-exercise "workouts", so those are
    /// read as the cardio they were.
    init?(workout w: WorkoutRecord) {
        guard w.status == .completed, let date = w.startedAt else { return nil }
        let done = w.blocks.flatMap(\.exercises).filter { $0.sets.contains { $0.status == .completed } }
        guard !done.isEmpty else { return nil }
        let names = Set(done.map { $0.exercise.lowercased() })
        let sets = done.flatMap(\.sets).filter { $0.status == .completed }
        let km = sets.compactMap(\.distanceM).reduce(0, +) / 1000
        let minutes = w.endedAt.map { $0.timeIntervalSince(date) / 60 } ?? sets.compactMap(\.durationS).reduce(0, +) / 60
        self.init(date: date, kind: Activity.kind(exercises: names), name: w.name, minutes: minutes, km: km)
    }

    /// Exercise names in lower case.
    static func kind(exercises names: Set<String>) -> Kind {
        names == ["walking"] ? .walk : names == ["running"] ? .run : .gym
    }

    /// For the app's own models: the names of the exercises with a completed set.
    static func workout(date: Date, name: String, exercises: [String], minutes: Double, km: Double) -> Activity {
        Activity(date: date, kind: kind(exercises: Set(exercises.map { $0.lowercased() })), name: name, minutes: minutes, km: km)
    }

    /// "Tue 8 Dec 2026 Running, 32 min, 5.1 km"
    func line(calendar: Calendar) -> String {
        var parts = [name]
        if minutes > 0 { parts.append("\(Int(minutes.rounded())) min") }
        if km > 0 { parts.append(String(format: "%.1f km", km)) }
        parts += details
        let f = DateFormatter()
        f.calendar = calendar; f.timeZone = calendar.timeZone; f.locale = Locale(identifier: "en_AU"); f.dateFormat = "EEE d MMM yyyy"
        return "\(f.string(from: date)) " + parts.joined(separator: ", ") + (counts ? "" : " (light workout: doesn't count towards the cycle)")
    }

    /// "effort 6 (Moderate)", "effort 5 (estimated)", then the weather.
    public var details: [String] {
        var out: [String] = []
        if let e = effort {
            let n = Int(e.rounded())
            let band = switch n { case ...3: "Easy"; case 4...6: "Moderate"; case 7...8: "Hard"; default: "All out" }
            out.append("effort \(n) (" + band + (effortEstimated ? ", estimated" : "") + ")")
        }
        if let t = temperatureC { out.append(WorkoutSummary.weatherText(temperatureC: t, humidity: humidity, condition: weatherCondition)) }
        return out
    }
}

/// The 3-on/1-off cycle (spec section 8): three active days, then a rest day, flexibly spaced. A cycle breaks
/// (and the streak resets) when more than two extra rest days fall inside it.
public struct CycleStatus: Equatable, Sendable {
    /// Active days so far in the current cycle, 0 to 3.
    public var active: Int
    /// Extra rest days used in the current cycle, 0 to 2.
    public var restUsed: Int
    /// Complete cycles in a row.
    public var streak: Int
    public var longest: Int

    public var restDue: Bool { active == 3 }
    public var summary: String {
        restDue ? "3 of 3 active, rest day due" : "\(active) of 3 active" + (restUsed > 0 ? ", \(restUsed) of 2 spare rest days used" : "")
    }

    public init(active: Int = 0, restUsed: Int = 0, streak: Int = 0, longest: Int = 0) {
        self.active = active; self.restUsed = restUsed; self.streak = streak; self.longest = longest
    }

    /// Walks the days from the first active day to today. Today only counts if it's already active (the day
    /// isn't over, so it isn't a rest day yet).
    public static func compute(_ activities: [Activity], today: Date = .now, calendar: Calendar = .current) -> CycleStatus {
        let days = Set(activities.filter(\.counts).map { calendar.startOfDay(for: $0.date) })
        guard var day = days.min() else { return CycleStatus() }
        let end = calendar.startOfDay(for: today)
        var s = CycleStatus()
        while day <= end {
            if days.contains(day) {
                if s.active == 3 {                     // no rest day taken: the cycle still counts, a new one starts
                    s.close()
                }
                s.active += 1
            } else if day < end {
                if s.active == 3 { s.close() }         // the cycle's rest day
                else if s.restUsed == 2 { s.streak = 0; s.active = 0; s.restUsed = 0 }   // a third extra rest day
                else { s.restUsed += 1 }
            }
            day = calendar.date(byAdding: .day, value: 1, to: day)!
        }
        return s
    }

    private mutating func close() {
        streak += 1
        longest = max(longest, streak)
        active = 0
        restUsed = 0
    }
}

/// Active days for a month calendar.
public enum ActivityCalendar {
    public enum Mark: Equatable, Sendable { case gym, other, notCounted }

    public static func marks(_ activities: [Activity], calendar: Calendar = .current) -> [Date: Mark] {
        var result: [Date: Mark] = [:]
        for a in activities {
            let day = calendar.startOfDay(for: a.date)
            let mark: Mark = !a.counts ? .notCounted : a.kind == .gym ? .gym : .other
            switch (result[day], mark) {
            case (.gym, _): continue
            case (.other, .notCounted): continue
            default: result[day] = mark
            }
        }
        return result
    }
}
