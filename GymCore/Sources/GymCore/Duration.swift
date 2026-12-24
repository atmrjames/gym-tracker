import Foundation

/// How long a workout takes, learnt from James's own logged sets (James, 15 Dec: predict a session's length from
/// the chosen exercises and how previous sessions actually went).
///
/// Each gap between two logged sets is put down to the later set: its planned rest plus an overhead (the set
/// itself, moving, chatting, resting longer or shorter than planned). The model keeps the median overhead per
/// exercise, separately for "same exercise again" and "first set after another exercise".
public struct DurationModel: Sendable, Equatable {
    public struct Key: Hashable, Sendable { public var exercise: String; public var follows: Bool }
    /// Median seconds on top of the planned rest, per exercise, and how many gaps it came from.
    public var overhead: [Key: Double] = [:]
    public var samples: [Key: Int] = [:]
    /// Medians across every exercise, for exercises never logged in the app.
    public var sameDefault: Double = 45
    public var changeDefault: Double = 120
    /// Actual rest (from the set being logged to the next one starting) minus planned rest, per exercise.
    public var restDrift: [String: Double] = [:]

    public init() {}

    static func key(_ name: String) -> String { name.lowercased().trimmingCharacters(in: .whitespaces) }
    static func median(_ xs: [Double]) -> Double? {
        guard !xs.isEmpty else { return nil }
        let s = xs.sorted(); let n = s.count
        return n % 2 == 1 ? s[n / 2] : (s[n / 2 - 1] + s[n / 2]) / 2
    }

    /// Learns from finished workouts logged in the app (FitBod imports have no per-set times).
    /// Gaps over 15 minutes (a pause, a forgotten log) and under 5 seconds (bulk logging) are left out.
    public static func learn(_ workouts: [WorkoutRecord]) -> DurationModel {
        var gaps: [Key: [Double]] = [:]
        var same: [Double] = [], change: [Double] = []
        var drift: [String: [Double]] = [:]
        for w in workouts where w.status == .completed && w.source != .fitbod {
            var sets: [(name: String, set: SetRecord)] = []
            for b in w.blocks {
                for e in b.exercises {
                    let name = key(e.exercise)
                    for s in e.sets where s.status == .completed && s.loggedAt != nil { sets.append((name, s)) }
                }
            }
            sets.sort { $0.set.loggedAt! < $1.set.loggedAt! }
            for (a, b) in zip(sets, sets.dropFirst()) {
                // Where the Watch's motion found both sets, from the end of one to the end of the next: a set
                // logged late or early doesn't shift the time (James, 17 Dec).
                let seen = a.set.motionEnd.flatMap { x in b.set.motionEnd.map { (from: x, to: $0) } }
                let gap = seen.map { $0.to.timeIntervalSince($0.from) } ?? b.set.loggedAt!.timeIntervalSince(a.set.loggedAt!)
                guard gap >= 5, gap <= 900 else { continue }
                let follows = a.name == b.name
                let rest = Double(a.set.restS ?? 0)
                let over = gap - rest
                gaps[Key(exercise: b.name, follows: follows), default: []].append(over)
                if follows { same.append(over) } else { change.append(over) }
                // The time the next set took is part of the gap; what's left past it is the rest actually taken.
                // The Watch's own start of the set gives the rest exactly; without it the set's length is a guess.
                let taken = seen.flatMap { s in b.set.motionStart.map { $0.timeIntervalSince(s.from) } }
                    ?? gap - (b.set.durationS ?? Double(b.set.reps ?? 8) * 3.5)
                if follows, a.set.restS != nil { drift[b.name, default: []].append(max(0, taken) - rest) }
            }
        }
        var m = DurationModel()
        for (k, v) in gaps { m.overhead[k] = median(v); m.samples[k] = v.count }
        m.sameDefault = median(same) ?? m.sameDefault
        m.changeDefault = median(change) ?? m.changeDefault
        for (k, v) in drift where v.count >= 3 { m.restDrift[k] = median(v) }
        return m
    }

    /// Seconds for the sets still planned in a workout, in the order they'll be done. The first set counts
    /// as a change of exercise, so it includes getting set up.
    /// `restLeft` is what's left of the rest before the next set, and `spent` the time already spent on it once
    /// the rest is over (James, 18 Dec: the finish time drifted ~10 min though he kept to time).
    public func predict(_ w: WorkoutRecord, onlyPlanned: Bool = true, restLeft: Double? = nil, spent: Double = 0) -> Double {
        let blocks = w.blocks.map { b in
            ExecutionOrder.Block(kind: b.kind, exercises: b.exercises.map { e in (name: e.exercise, sets: e.sets.map { (name: e.exercise, set: $0) }) })
        }
        let steps = ExecutionOrder.order(blocks, kind: { $0.set.kind }, round: { $0.set.roundNo })
        var total = 0.0
        var previous: (name: String, rest: Int?, endsRound: Bool)?
        var first = true
        for step in steps {
            let name = Self.key(step.set.name)
            let s = step.set.set
            defer { previous = (name, s.restS, step.endsRound) }
            if onlyPlanned && s.status != .planned { continue }
            let follows = previous?.name == name
            // In a superset no rest is taken mid-round.
            let rest = previous.map { ($0.endsRound ? Double($0.rest ?? 90) : 0) } ?? 0
            let k = Key(exercise: name, follows: follows)
            let fallback = follows ? sameDefault : changeDefault
            // An exercise seen only once or twice leans on the overall median.
            let own = overhead[k].map { o in
                let n = Double(samples[k] ?? 0)
                return (o * n + fallback * 2) / (n + 2)
            } ?? fallback
            if first {
                total += (restLeft ?? rest) + max(10, own - spent)
                first = false
            } else {
                total += rest + max(10, own)
            }
        }
        return total
    }
}
