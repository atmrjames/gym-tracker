import Foundation

/// Something that may make a day active: a gym workout from the app, or a workout from Apple Health.
public struct Activity: Hashable, Sendable, Codable {
    public enum Kind: String, Sendable, Codable, CaseIterable { case gym, run, walk, swim, football, golf, other }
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
    /// Average and peak heart rate across the workout (Apple Health), in bpm.
    public var avgHR: Double? = nil
    public var maxHR: Double? = nil
    public var calories: Double? = nil
    /// The rest of what the Watch measured, as HealthFit exports it (James, 14 Dec).
    public var measured: ActivityMetrics? = nil
    /// Apple Health's workout, to open it again for its heart rate.
    public var healthID: UUID? = nil
    /// Indoors (Health's indoor flag): an indoor ride, a treadmill run (James, 19 Dec).
    public var indoor: Bool? = nil
    /// "Indoor Cycling" for an indoor ride, else the name (James, 19 Dec).
    public var title: String { indoor == true && kind != .swim && kind != .gym ? "Indoor " + name : name }
    public var end: Date { date.addingTimeInterval(minutes * 60) }

    public init(date: Date, kind: Kind, name: String, minutes: Double = 0, km: Double = 0) {
        self.date = date; self.kind = kind; self.name = name; self.minutes = minutes; self.km = km
    }

    /// Spec section 8: gym, any run, swim or football; walks only over 10 km; golf never (James, 11 Dec: a light
    /// workout); anything else from 20 minutes.
    public var counts: Bool {
        switch kind {
        case .gym, .run, .swim, .football: true
        case .walk: km > 10
        case .golf: false
        case .other: minutes >= 20
        }
    }
}

/// A workout's averages beyond time, distance and heart rate. Each is nil when the Watch didn't measure it.
public struct ActivityMetrics: Hashable, Sendable, Codable {
    public var climbM: Double?
    public var descentM: Double?
    public var avgSpeedKmh: Double?
    public var maxSpeedKmh: Double?
    public var avgPowerW: Double?
    public var maxPowerW: Double?
    /// Steps a minute on foot, pedal turns a minute on a bike.
    public var cadence: Double?
    public var strideM: Double?
    public var verticalOscillationCm: Double?
    public var groundContactMs: Double?
    public var steps: Double?
    public var totalKcal: Double?
    public var avgMETs: Double?

    public init() {}
    public var isEmpty: Bool { self == ActivityMetrics() }

    /// "climb 84 m", "power 251 W (max 340)", … for the context pack.
    public var parts: [String] {
        func n(_ v: Double, _ d: Int = 0) -> String { String(format: "%.\(d)f", v) }
        return [climbM.map { "climb \(n($0)) m" },
                avgPowerW.map { "power \(n($0)) W" + (maxPowerW.map { " (max \(n($0)))" } ?? "") },
                cadence.map { "cadence \(n($0))/min" },
                strideM.map { "stride \(n($0, 2)) m" },
                verticalOscillationCm.map { "vertical oscillation \(n($0, 1)) cm" },
                groundContactMs.map { "ground contact \(n($0)) ms" }].compactMap { $0 }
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
        self = Activity.workout(date: date, name: w.name, exercises: Array(names), minutes: minutes, km: km)
    }

    /// Exercise names in lower case.
    static func kind(exercises names: Set<String>) -> Kind {
        if names == ["walking"] { return .walk }
        if names == ["running"] { return .run }
        if names == ["swimming"] { return .swim }
        // Only a bike session, stretches aside: a ride, as Apple Health has it (James, 26 Dec).
        let work = names.filter { Stretches.named($0) == nil }
        return !work.isEmpty && work.allSatisfy { Ride.named($0, cardio: !$0.contains("crunch")) } ? .other : .gym
    }

    /// For the app's own models: the names of the exercises with a completed set.
    static func workout(date: Date, name: String, exercises: [String], minutes: Double, km: Double) -> Activity {
        let kind = kind(exercises: Set(exercises.map { $0.lowercased() }))
        var a = Activity(date: date, kind: kind, name: kind == .other ? "Cycling" : name, minutes: minutes, km: km)
        if kind == .other { a.indoor = true }
        return a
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
        if let t = temperatureC {
            out.append(WorkoutSummary.weatherText(temperatureC: t, humidity: humidity, condition: weatherCondition))
            if let h = humidity { out.append("dew point \(Int(Comfort.dewPoint(temperatureC: t, humidity: h).rounded()))°C") }
        }
        if let measured { out += measured.parts }
        return out
    }
}

/// The 3-on/1-off rhythm as a rolling check (James, 11 Dec): any four days in a row should hold at least three
/// active days. After three active days in a row the next day is a rest day; otherwise it's an active day.
/// The streak counts days in a row whose last four days met that.
public struct CycleStatus: Equatable, Sendable {
    /// The three days before today, oldest first: active or not.
    public var recent: [Bool]
    /// Already active today.
    public var today: Bool
    /// Days in a row that met 3-on/1-off, up to today (or yesterday while today could still go either way).
    public var streak: Int
    public var longest: Int

    /// Active days among the three before today.
    public var active: Int { recent.filter { $0 }.count }
    /// Three days on in a row: today is the rest day.
    public var restDue: Bool { active == 3 && !today }
    /// Active days in the last four, today included.
    public var lastFour: Int { active + (today ? 1 : 0) }

    public var summary: String {
        if restDue { return "3 days on, rest day today" }
        if today { return "active today, \(lastFour) of the last 4 days" }
        return "\(active) of the last 3 days active, active day today"
    }

    public init(recent: [Bool] = [false, false, false], today: Bool = false, streak: Int = 0, longest: Int = 0) {
        self.recent = recent; self.today = today; self.streak = streak; self.longest = longest
    }

    public static func compute(_ activities: [Activity], today now: Date = .now, calendar: Calendar = .current) -> CycleStatus {
        let days = Set(activities.filter(\.counts).map { calendar.startOfDay(for: $0.date) })
        let end = calendar.startOfDay(for: now)
        func day(_ offset: Int, from d: Date) -> Date { calendar.date(byAdding: .day, value: offset, to: d)! }
        var s = CycleStatus(recent: (1...3).reversed().map { days.contains(day(-$0, from: end)) }, today: days.contains(end))
        guard var d = days.min() else { return s }
        d = day(3, from: d)   // the first day with four days behind it that could meet the rule
        var run = 0
        while d <= end {
            let met = (0...3).filter { days.contains(day(-$0, from: d)) }.count >= 3
            if met {
                run += 1
                s.longest = max(s.longest, run)
            } else if d < end {
                run = 0
            }
            // Today unmet isn't a break yet: the day isn't over.
            d = day(1, from: d)
        }
        s.streak = run
        return s
    }
}

/// Active days for a month calendar.
public enum ActivityCalendar {
    public enum Mark: Equatable, Sendable { case gym, other, notCounted }

    /// By each day's main activity (MainActivity): gym, or something else that counts. A day whose main one was picked
    /// by hand and is light still counts if anything else that day does.
    public static func marks(_ activities: [Activity], picks: [String: DayPlan] = [:], calendar: Calendar = .current) -> [Date: Mark] {
        let active = Set(activities.filter(\.counts).map { calendar.startOfDay(for: $0.date) })
        let main = MainActivity.byDay(activities, picks: picks, calendar: calendar)
        return Dictionary(uniqueKeysWithValues: main.map { day, a in
            (day, !active.contains(day) ? .notCounted : a.kind == .gym ? .gym : .other)
        })
    }
}
