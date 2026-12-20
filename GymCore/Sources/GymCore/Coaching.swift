import Foundation

/// Working sets per muscle this week against his targets (Claude, 20 Dec: e.g. side delts 8-10). A completed
/// working set counts 1 for each primary muscle and 0.5 for each secondary one, over the last 7 days.
public enum WeeklySets {
    public struct Target: Codable, Equatable, Sendable, Hashable {
        public var min: Int
        public var max: Int
        public init(min: Int, max: Int) { self.min = min; self.max = max }
    }

    public struct Entry: Equatable, Sendable {
        public var muscle: Muscle
        public var sets: Double
        public var target: Target?
        /// below, within or above the target; nil without one.
        public var state: String? {
            guard let t = target else { return nil }
            return sets < Double(t.min) ? "below" : sets > Double(t.max) ? "above" : "on target"
        }
    }

    public static func compute(_ workouts: [WorkoutRecord], library: ExerciseLibrary, targets: [Muscle: Target] = [:],
                               now: Date = .now, days: Int = 7) -> [Entry] {
        let from = now.addingTimeInterval(-Double(days) * 86400)
        var count: [Muscle: Double] = [:]
        for w in workouts where w.status == .completed {
            guard let d = w.startedAt, d > from, d <= now else { continue }
            for e in w.blocks.flatMap(\.exercises) {
                let n = Double(e.sets.filter { $0.status == .completed && $0.kind == .working }.count)
                guard n > 0, let ref = library.match(e.exercise) else { continue }
                for m in ref.primaryMuscles { count[m, default: 0] += n }
                for m in ref.secondaryMuscles { count[m, default: 0] += n / 2 }
            }
        }
        return Muscle.allCases.compactMap { m in
            let s = count[m] ?? 0
            guard s > 0 || targets[m] != nil else { return nil }
            return Entry(muscle: m, sets: s, target: targets[m])
        }
    }

    public static func lines(_ entries: [Entry]) -> [String] {
        entries.sorted { ($0.target == nil ? 1 : 0, -$0.sets) < ($1.target == nil ? 1 : 0, -$1.sets) }.map { e in
            let n = PlanParser.format((e.sets * 2).rounded() / 2)
            guard let t = e.target, let state = e.state else { return "- \(e.muscle.displayName): \(n)" }
            return "- \(e.muscle.displayName): \(n) of \(t.min)-\(t.max) (\(state))"
        }
    }

    /// Targets as stored in settings: {"sideDelts": [8, 10]}.
    public static func targets(json: String?) -> [Muscle: Target] {
        guard let data = json?.data(using: .utf8),
              let raw = try? JSONDecoder().decode([String: [Int]].self, from: data) else { return [:] }
        var out: [Muscle: Target] = [:]
        for (k, v) in raw { if let m = Muscle(rawValue: k), v.count == 2 { out[m] = Target(min: v[0], max: v[1]) } }
        return out
    }
}

/// Exercises that have stopped moving (Claude, 20 Dec): the same top set for 3+ sessions, or at the heaviest load
/// his gym has for the way he does it. Suggestions stay within what the gym allows.
public enum Stalls {
    public struct Entry: Equatable, Sendable {
        public var exercise: String
        public var reason: String
        public var suggestions: [String]
        /// For ranking: sessions stuck (at the gym's heaviest counts as more).
        public var weight: Int = 0
    }

    /// The top working set of a session: heaviest weight, most reps at it.
    static func top(_ e: ExerciseEntry) -> (kg: Double, reps: Int)? {
        let sets = e.sets.filter { $0.status == .completed && $0.kind == .working && ($0.reps ?? 0) > 0 }
        guard let kg = sets.compactMap(\.weightKg).max() else { return nil }
        let reps = sets.filter { $0.weightKg == kg }.compactMap(\.reps).max() ?? 0
        return (kg, reps)
    }

    /// `sessions`: the exercise's sessions with their dates, newest first. Only exercises done in the last 6 weeks
    /// count (RC review, 20 Dec: July's shoulder press isn't stalled, just not done).
    public static func check(_ ref: ExerciseRef, sessions: [(date: Date, entry: ExerciseEntry)], equipment: [Equipment] = Equipment.gym,
                             now: Date = .now) -> Entry? {
        guard let last = sessions.first?.date, now.timeIntervalSince(last) <= 42 * 86400 else { return nil }
        let tops = sessions.prefix(6).compactMap { top($0.entry) }
        guard let latest = tops.first, latest.kg > 0 else { return nil }
        // The way he did it last, else the default way.
        let label = sessions.first?.entry.equipment
        let way = ref.options.first { $0.label == label } ?? ref.options.first
        let piece = way?.equipment.compactMap { Equipment.named($0, in: equipment) }.first { !$0.availableKg.isEmpty }
        let loads = piece?.loads.sorted() ?? []
        // At the top only after two sessions there with the reps no longer rising.
        let atTop = !loads.isEmpty && latest.kg >= loads.last! && tops.count >= 2 && tops[1].kg >= loads.last! && latest.reps <= tops[1].reps
        var same = 0
        for t in tops { if t.kg == latest.kg && t.reps == latest.reps { same += 1 } else { break } }
        guard atTop || same >= 3 else { return nil }
        let kg = PlanParser.format(latest.kg)
        let reason = atTop
            ? "at \(kg) kg, the heaviest \(piece!.name) the gym has, reps not rising"
            : "\(kg) kg x \(latest.reps) for \(same) sessions in a row"
        var tips: [String] = []
        if let next = loads.first(where: { $0 > latest.kg }), !atTop {
            tips.append("the next weight up, \(PlanParser.format(next)) kg, for fewer reps")
        }
        if atTop { tips.append("more reps at \(kg) kg (toward 20)") }
        let name = ref.name.lowercased()
        let loaded = [WeightMode.perSide, .stack, .total].contains(way?.weightMode ?? ref.weightMode ?? .total)
        if loaded { tips.append("a slower tempo (3 s down) or a pause at the hardest point") }
        if ref.measurement == .repsWeight || ref.measurement == .repsOnly { tips.append("1.5 reps") }
        // One side at a time only where it isn't already, on dumbbells or a pulley.
        let freeOrCable = (way?.equipment ?? []).contains { $0.lowercased().contains("dumbbell") || $0.lowercased().contains("pulley") }
        if loaded, freeOrCable, !name.contains("single"), !name.contains("one arm"), ref.sideMode != .eachSide, ref.sideMode != .alternating {
            tips.append("one arm or leg at a time")
        }
        if ["deadlift", "push-up", "push up", "calf raise", "split squat"].contains(where: name.contains) { tips.append("a deficit (more range)") }
        // Heavier elsewhere, only once this way has run out of weight (RC review, 20 Dec: a 200 kg stack is no
        // help to a 12 kg lateral raise).
        for o in ref.options where atTop && o != way {
            if let p = o.equipment.compactMap({ Equipment.named($0, in: equipment) }).first(where: { !$0.availableKg.isEmpty }),
               (p.loads.max() ?? 0) > latest.kg { tips.append("switch to \(o.label) (up to \(PlanParser.format(p.loads.max()!)) kg)"); break }
        }
        return Entry(exercise: ref.name, reason: reason, suggestions: tips, weight: atTop ? 100 : same)
    }

    /// Longest stuck first, at most `limit` (RC review, 20 Dec: 12 at once is too many to act on).
    public static func ranked(_ entries: [Entry], limit: Int = 6) -> (shown: [Entry], rest: [Entry]) {
        let sorted = entries.enumerated().sorted { ($0.element.weight, -$0.offset) > ($1.element.weight, -$1.offset) }.map(\.element)
        return (Array(sorted.prefix(limit)), Array(sorted.dropFirst(limit)))
    }

    public static func lines(_ entries: [Entry]) -> [String] {
        entries.map { "- \($0.exercise): \($0.reason). Try " + $0.suggestions.joined(separator: "; ") + "." }
    }
}

/// Pain scores (Claude, 20 Dec): 0-10 during an exercise he tagged with pain, and at a next-morning check-in. The
/// physio's limit is 2-3/10, so anything over 3 is flagged.
public enum PainLog {
    public static let limit = 3

    public struct Entry: Equatable, Sendable {
        public var date: Date
        public var exercise: String
        public var during: Int?
        public var nextDay: Int?
        public var over: Bool { max(during ?? 0, nextDay ?? 0) > PainLog.limit }
    }

    /// Exercises tagged Pain or scored, newest first.
    public static func entries(_ workouts: [WorkoutRecord], since: Date) -> [Entry] {
        workouts.filter { $0.status == .completed && ($0.startedAt ?? .distantPast) >= since }
            .sorted { $0.startedAt! > $1.startedAt! }
            .flatMap { w in
                w.blocks.flatMap(\.exercises).filter { $0.painScore != nil || $0.painNextDay != nil || $0.feedbackTags.contains("Pain") }
                    .map { Entry(date: w.startedAt!, exercise: $0.exercise, during: $0.painScore, nextDay: $0.painNextDay) }
            }
    }

    /// The Pain watch (Claude, 20 Dec): each exercise tagged, scored or pain-tracked in the last 14 days, its scores
    /// oldest to newest, flagged when any is over the limit or they're rising session to session.
    public static func watch(_ workouts: [WorkoutRecord], library: [ExerciseRef], now: Date = .now, calendar: Calendar = .current) -> [String] {
        let since = now.addingTimeInterval(-14 * 86400)
        let tracked = Set(library.filter { $0.painTracked == true }.map { $0.name.lowercased() })
        var byExercise: [String: [(date: Date, during: Int?, next: Int?)]] = [:]
        var order: [String] = []
        for w in workouts.filter({ $0.status == .completed && ($0.startedAt ?? .distantPast) >= since }).sorted(by: { $0.startedAt! < $1.startedAt! }) {
            for e in w.blocks.flatMap(\.exercises) where e.painScore != nil || e.painNextDay != nil || e.feedbackTags.contains("Pain")
                || tracked.contains(e.exercise.lowercased()) {
                if byExercise[e.exercise] == nil { order.append(e.exercise) }
                byExercise[e.exercise, default: []].append((w.startedAt!, e.painScore, e.painNextDay))
            }
        }
        let f = DateFormatter(); f.calendar = calendar; f.timeZone = calendar.timeZone; f.dateFormat = "d MMM"
        return order.map { name in
            let s = byExercise[name]!
            let parts = s.map { x in
                f.string(from: x.date) + " " + ([x.during.map { "\($0)" } ?? "–", x.next.map { "\($0) next day" }].compactMap { $0 }.joined(separator: ", "))
            }
            let scores = s.compactMap { $0.during }
            var flags: [String] = []
            if s.contains(where: { max($0.during ?? 0, $0.next ?? 0) > limit }) { flags.append("OVER the physio's 2-3/10 limit") }
            if scores.count >= 2, zip(scores, scores.dropFirst()).allSatisfy({ $0 <= $1 }), scores.last! > scores.first! { flags.append("RISING") }
            if scores.isEmpty && s.allSatisfy({ $0.next == nil }) { flags.append("no scores logged") }
            return "- \(name): " + parts.joined(separator: "; ") + (flags.isEmpty ? "" : " (" + flags.joined(separator: ", ") + ")")
        }
    }

    public static func lines(_ entries: [Entry], calendar: Calendar) -> [String] {
        entries.map { e in
            let f = DateFormatter(); f.calendar = calendar; f.timeZone = calendar.timeZone; f.dateFormat = "d MMM"
            let scores = [e.during.map { "\($0)/10 during" } ?? "tagged, no score", e.nextDay.map { "\($0)/10 next morning" }].compactMap { $0 }
            return "- \(f.string(from: e.date)) \(e.exercise): \(scores.joined(separator: ", "))" + (e.over ? " (over the physio's 2-3/10 limit)" : "")
        }
    }
}

/// How his supersets went (Claude, 20 Dec): each pairing in the last 8 weeks, how often, and how often every
/// set was done, so plans keep what works.
public enum SupersetHistory {
    public static func lines(_ workouts: [WorkoutRecord], now: Date = .now) -> [String] {
        let from = now.addingTimeInterval(-56 * 86400)
        var seen: [String: (times: Int, full: Int, minutes: [Double])] = [:]
        for w in workouts where w.status == .completed && w.source != .fitbod && (w.startedAt ?? .distantPast) >= from {
            for b in w.blocks where b.kind != .single && b.exercises.count > 1 {
                let key = b.exercises.map(\.exercise).joined(separator: " + ")
                let sets = b.exercises.flatMap(\.sets).filter { $0.kind != .warmup }
                let full = !sets.isEmpty && sets.allSatisfy { $0.status == .completed }
                let times = sets.compactMap(\.loggedAt)
                var e = seen[key] ?? (0, 0, [])
                e.times += 1; if full { e.full += 1 }
                if let a = times.min(), let z = times.max() { e.minutes.append(z.timeIntervalSince(a) / 60) }
                seen[key] = e
            }
        }
        return seen.sorted { $0.value.times > $1.value.times }.prefix(12).map { k, v in
            let mins = v.minutes.isEmpty ? "" : ", about \(Int((v.minutes.reduce(0, +) / Double(v.minutes.count)).rounded())) min"
            return "- \(k): \(v.times) time\(v.times == 1 ? "" : "s"), every set done \(v.full) of \(v.times)\(mins)"
        }
    }
}
