import Foundation

/// How recovered each muscle is from recent training, for the recovery map and the context pack.
///
/// Each completed working set adds load to the muscles it trains: 1 to each primary muscle, 0.5 to each secondary
/// and 0.25 to each tertiary, scaled down for easy sets (more than 3 reps in reserve) and cardio machines. Load
/// fades exponentially, faster for small muscles than large ones. Freshness is 1 − load ÷ capacity, so about six
/// hard sets leave a large muscle at 40% straight after, about 75% a day later and about 90% two days later.
public struct MuscleRecovery: Sendable, Equatable {
    public enum Status: String, Sendable, CaseIterable {
        case ready, recovering, fatigued
        public var label: String {
            switch self {
            case .ready: "Ready"
            case .recovering: "Recovering"
            case .fatigued: "Fatigued"
            }
        }
    }

    public var muscle: Muscle
    /// 0 (just trained hard) to 1 (fully recovered).
    public var freshness: Double
    /// Remaining load in hard-set equivalents.
    public var load: Double
    public var lastTrained: Date?
    /// Hard-set equivalents from the most recent workout that trained it.
    public var lastSets: Double
    /// The exercises of that workout that trained it, most load first.
    public var lastExercises: [String]
    /// When it will be ready again (freshness 90%); nil when it already is.
    public var readyAt: Date?

    public var status: Status { freshness >= Recovery.readyLevel ? .ready : freshness >= 0.6 ? .recovering : .fatigued }
    public var percent: Int { Int((freshness * 100).rounded()) }
}

public enum Recovery {
    public static let readyLevel = 0.9
    /// Only workouts this recent still matter: after a week even a hard session has faded below 5%.
    public static let window: TimeInterval = 7 * 86_400

    public static func isLarge(_ m: Muscle) -> Bool {
        switch m {
        case .chest, .lats, .upperBack, .lowerBack, .glutes, .quads, .hamstrings: true
        default: false
        }
    }
    /// Hours for load to fall to 1/e (37%).
    public static func tau(_ m: Muscle) -> Double { isLarge(m) ? 30 : 22 }
    /// Load at which a muscle counts as 0% fresh.
    public static func capacity(_ m: Muscle) -> Double { isLarge(m) ? 10 : 8 }

    /// One workout's load on each muscle, with the exercises behind it.
    struct Hit { var date: Date; var load: [Muscle: Double]; var exercises: [Muscle: [String: Double]]; var fromHealth = false }

    public static func compute(_ workouts: [WorkoutRecord], library: ExerciseLibrary, now: Date = .now,
                               cardio: [Activity] = []) -> [MuscleRecovery] {
        let hits = (hits(workouts, library: library, from: now.addingTimeInterval(-window), to: now)
                    + cardioHits(cardio, from: now.addingTimeInterval(-window), to: now)).sorted { $0.date > $1.date }
        return Muscle.allCases.map { m in
            var load = 0.0
            for h in hits { if let l = h.load[m] { load += l * exp(-now.timeIntervalSince(h.date) / 3600 / tau(m)) } }
            let last = hits.first { $0.load[m] != nil }
            let freshness = max(0, min(1, 1 - load / capacity(m)))
            let readyLoad = (1 - readyLevel) * capacity(m)
            let readyAt = load > readyLoad ? now.addingTimeInterval(tau(m) * log(load / readyLoad) * 3600) : nil
            return MuscleRecovery(muscle: m, freshness: freshness, load: load, lastTrained: last?.date,
                                  lastSets: last?.load[m] ?? 0,
                                  lastExercises: (last?.exercises[m] ?? [:]).sorted { $0.value > $1.value }.map(\.key),
                                  readyAt: readyAt)
        }
    }

    /// One muscle's freshness over a period, sampled every `step`, with the workouts that loaded it
    /// (James, 16 Dec: a fatigue chart over time per muscle). Pass workouts from a week before `from` on, so the
    /// first days carry what came before.
    public static func history(_ workouts: [WorkoutRecord], library: ExerciseLibrary, muscle m: Muscle,
                               from: Date, to: Date, step: TimeInterval = 3 * 3600, cardio: [Activity] = []) -> FatigueHistory {
        // Rides, runs and swims from Health too, as the map counts them (James, 19 Dec: today's ride missing).
        let hits = (hits(workouts, library: library, from: from.addingTimeInterval(-window), to: to)
                    + cardioHits(cardio, from: from.addingTimeInterval(-window), to: to))
            .filter { $0.load[m] != nil }.sorted { $0.date < $1.date }
        var points: [FatigueHistory.Point] = []
        var t = from
        func freshness(at t: Date) -> Double {
            var load = 0.0
            for h in hits where h.date <= t { load += h.load[m]! * exp(-t.timeIntervalSince(h.date) / 3600 / tau(m)) }
            return max(0, min(1, 1 - load / capacity(m)))
        }
        while t <= to {
            points.append(.init(date: t, freshness: freshness(at: t)))
            t.addTimeInterval(step)
        }
        // The low point straight after each workout, so the chart's dips are sharp rather than smeared.
        for h in hits where h.date >= from && h.date <= to {
            points.append(.init(date: h.date.addingTimeInterval(-1), freshness: freshness(at: h.date.addingTimeInterval(-1))))
            points.append(.init(date: h.date, freshness: freshness(at: h.date)))
        }
        if points.last.map({ $0.date < to }) ?? true { points.append(.init(date: to, freshness: freshness(at: to))) }
        points.sort { $0.date < $1.date }
        let inRange = hits.filter { $0.date >= from && $0.date <= to }
        let marks = inRange.map { h in
            FatigueHistory.Workout(date: h.date, sets: h.load[m]!, fromHealth: h.fromHealth,
                                   name: (h.exercises[m] ?? [:]).max { $0.value < $1.value }?.key ?? "")
        }
        // What loaded it, newest first, heaviest first within a workout (James, 19 Dec: recent activities per muscle).
        let entries = inRange.reversed().flatMap { h in
            (h.exercises[m] ?? [:]).sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
                .map { FatigueHistory.Entry(date: h.date, name: $0.key, sets: $0.value, fromHealth: h.fromHealth) }
        }
        return FatigueHistory(points: points, workouts: marks, entries: entries)
    }

    /// Each completed workout's load per muscle between two dates, newest first.
    static func hits(_ workouts: [WorkoutRecord], library: ExerciseLibrary, from: Date, to now: Date) -> [Hit] {
        var hits: [Hit] = []
        for w in workouts where w.status == .completed {
            guard let start = w.startedAt, start <= now, start > from else { continue }
            var hit = Hit(date: start, load: [:], exercises: [:])
            for e in w.blocks.flatMap(\.exercises) {
                guard let ref = library.match(e.exercise) else { continue }
                let cls = ExerciseClass(ref)
                if cls.region == .mobility { continue }
                let sets = e.sets.filter { $0.status == .completed && $0.kind == .working }
                guard !sets.isEmpty else { continue }
                // A bike or rower logged by time still counts as cardio when the library gives it leg muscles.
                let cardio = cls.region == .cardio || (ref.measurement == .duration && ExerciseClass(ExerciseRef(name: ref.name)).region == .cardio)
                var factor = cardio ? 0.3 : 1.0
                if let rpe = e.effortRPE, rpe < 7 { factor *= 0.6 }
                let weights = ref.primaryMuscles.map { ($0, 1.0) } + ref.secondaryMuscles.map { ($0, 0.5) }
                    + ref.tertiaryMuscles.map { ($0, 0.25) }
                for (m, weight) in weights {
                    // A muscle listed twice counts once, at its strongest role.
                    let add = Double(sets.count) * factor * weight
                    let current = hit.exercises[m]?[ref.name] ?? 0
                    if add > current {
                        hit.load[m, default: 0] += add - current
                        hit.exercises[m, default: [:]][ref.name] = add
                    }
                }
                // Sets logged later in a long workout still date from its start: close enough at this scale.
            }
            if !hit.load.isEmpty { hits.append(hit) }
        }
        hits.sort { $0.date > $1.date }
        return hits
    }

    /// Runs, swims, rides and games from Apple Health tire muscles too (James, 14 Dec: cardio into recovery).
    /// Each 10 minutes counts like a working set times the share below; harder sessions (effort 7+) a third more.
    static let cardioLoad: [Activity.Kind: [Muscle: Double]] = [
        .run: [.quads: 0.6, .hamstrings: 0.4, .calves: 0.8, .glutes: 0.4, .hipFlexors: 0.3],
        .football: [.quads: 0.7, .hamstrings: 0.6, .calves: 0.8, .glutes: 0.5, .hipFlexors: 0.4, .adductors: 0.4],
        .swim: [.lats: 0.6, .frontDelts: 0.4, .sideDelts: 0.3, .upperBack: 0.4, .triceps: 0.3],
        .walk: [.calves: 0.15, .quads: 0.1],
        .golf: [.obliques: 0.3, .lowerBack: 0.2],
    ]

    /// Other Health workouts by name: rides, the elliptical, rowing and boxing (James, 19 Dec: cycling too).
    static let namedLoad: [String: [Muscle: Double]] = [
        "cycling": [.quads: 0.7, .glutes: 0.3, .hamstrings: 0.3, .calves: 0.3],
        "elliptical": [.quads: 0.4, .glutes: 0.3, .hamstrings: 0.2, .calves: 0.2],
        "rowing": [.lats: 0.4, .upperBack: 0.4, .quads: 0.4, .biceps: 0.2, .lowerBack: 0.2],
        "boxing": [.frontDelts: 0.4, .sideDelts: 0.3, .triceps: 0.2, .obliques: 0.3],
    ]

    /// How a Health workout loads each muscle, per 10 minutes; nil when it doesn't count.
    public static func load(for a: Activity) -> [Muscle: Double]? {
        cardioLoad[a.kind] ?? namedLoad.first { a.name.lowercased().contains($0.key) }?.value
    }

    /// The kinds of Health workout that work a muscle, by name as Health gives it ("Running", "Swimming"), most first.
    public static func activities(for muscle: Muscle) -> [String] {
        let names: [Activity.Kind: String] = [.run: "Running", .football: "Football", .swim: "Swimming", .walk: "Walking", .golf: "Golf"]
        let all = cardioLoad.compactMap { k, v in v[muscle].map { (names[k] ?? k.rawValue.capitalized, $0) } }
            + namedLoad.compactMap { k, v in v[muscle].map { (k.capitalized, $0) } }
        return all.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }.map(\.0)
    }

    static func cardioHits(_ cardio: [Activity], from: Date, to now: Date) -> [Hit] {
        cardio.compactMap { a in
            guard a.date > from, a.date <= now, let shares = load(for: a), a.minutes >= 10 else { return nil }
            let units = a.minutes / 10 * ((a.effort ?? 5) >= 7 ? 1.33 : 1)
            var hit = Hit(date: a.date, load: [:], exercises: [:], fromHealth: true)
            for (m, share) in shares {
                hit.load[m] = units * share
                hit.exercises[m] = [a.name: units * share]
            }
            return hit
        }
    }

    /// Freshness of a group: its least recovered muscle, so "Shoulders 50%" means at least one head is that tired.
    public static func groups(_ muscles: [MuscleRecovery]) -> [(group: MuscleGroup, freshness: Double)] {
        var out: [MuscleGroup: Double] = [:]
        for m in muscles { out[MuscleGroup(m.muscle)] = min(out[MuscleGroup(m.muscle)] ?? 1, m.freshness) }
        return MuscleGroup.allCases.compactMap { g in out[g].map { (g, $0) } }
    }

    /// "Ready: chest, back. Recovering: quads 72% (ready Sun 9 am)." for the context pack.
    public static func lines(_ muscles: [MuscleRecovery], now: Date, calendar: Calendar) -> [String] {
        let tired = muscles.filter { $0.status != .ready }.sorted { $0.freshness < $1.freshness }
        let fmt = DateFormatter()
        fmt.calendar = calendar; fmt.timeZone = calendar.timeZone; fmt.locale = Locale(identifier: "en_AU")
        fmt.dateFormat = "EEE h a"
        var out = tired.map { m in
            "- \(m.muscle.displayName): \(m.percent)% (\(m.status.label.lowercased()); ready around \(m.readyAt.map(fmt.string) ?? "now")"
                + (m.lastExercises.isEmpty ? "" : "; last: \(m.lastExercises.prefix(3).joined(separator: ", "))") + ")"
        }
        let ready = muscles.filter { $0.status == .ready }.map(\.muscle.displayName)
        out.append("- Ready (90%+): " + (ready.isEmpty ? "none" : ready.joined(separator: ", ")) + ".")
        return out
    }
}

/// A muscle's freshness over time, and the workouts that loaded it.
public struct FatigueHistory: Sendable, Equatable {
    public struct Point: Sendable, Equatable { public var date: Date; public var freshness: Double }
    public struct Workout: Sendable, Equatable {
        public var date: Date; public var sets: Double
        /// A Health workout (a ride, a run), named as Health names it; else a gym workout and its biggest exercise here.
        public var fromHealth = false; public var name = ""
    }
    /// One exercise (or Health workout) that loaded the muscle, in set-equivalents.
    public struct Entry: Sendable, Equatable {
        public var date: Date; public var name: String; public var sets: Double; public var fromHealth: Bool
    }
    public var points: [Point]
    public var workouts: [Workout]
    /// Newest first.
    public var entries: [Entry] = []
}
