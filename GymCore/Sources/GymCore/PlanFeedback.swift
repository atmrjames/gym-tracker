import Foundation

/// How James actually did his planned workouts, for Claude to learn from (James, 15 Dec: feed my edits back, such
/// as rest, reps, weights, exercises, notes and RIR, so it sees how I got on and learns my preferences).
/// The sets already sync with their targets; this sums up the habits per exercise so Claude doesn't have to.
public enum PlanFeedback {
    struct Tally {
        var sessions = Set<UUID>()
        var planned = 0, done = 0, skipped = 0, added = 0
        var kgDelta: [Double] = [], above = 0, below = 0, withRange = 0
        var rir: [Double] = [], targetRIR: [Double] = []
        var tags: [String: Int] = [:]
    }

    /// Lines for the context pack, the exercises with the most to say first. Planned workouts from the last
    /// `days` only (ones with a plan ID: Claude's or ChatGPT's plans).
    public static func lines(_ workouts: [WorkoutRecord], now: Date = .now, days: Int = 56) -> [String] {
        let since = now.addingTimeInterval(-Double(days) * 86400)
        var tallies: [String: Tally] = [:]
        var names: [String: String] = [:]
        let duration = DurationModel.learn(workouts.filter { ($0.startedAt ?? .distantPast) >= since })
        for w in workouts where w.status == .completed && w.planID != nil && (w.startedAt ?? .distantPast) >= since {
            for e in w.blocks.flatMap(\.exercises) {
                let k = DurationModel.key(e.exercise)
                names[k] = e.exercise
                var t = tallies[k] ?? Tally()
                t.sessions.insert(w.id)
                for s in e.sets where s.kind == .working {
                    let wasPlanned = s.targetReps != nil || s.targetWeightKg != nil || s.targetDurationS != nil
                    if wasPlanned { t.planned += 1 } else if s.status == .completed { t.added += 1 }
                    if s.status == .skipped { t.skipped += 1 }
                    guard s.status == .completed else { continue }
                    t.done += 1
                    if let kg = s.weightKg, let target = s.targetWeightKg, target > 0 { t.kgDelta.append(kg - target) }
                    if let reps = s.reps, let r = s.targetReps {
                        t.withRange += 1
                        if reps > r.max { t.above += 1 } else if reps < r.min { t.below += 1 }
                    }
                    if let rir = s.targetRIR { t.targetRIR.append(Double(rir)) }
                }
                if let rpe = e.effortRPE { t.rir.append(10 - rpe) }
                for tag in e.feedbackTags { t.tags[tag, default: 0] += 1 }
                tallies[k] = t
            }
        }
        func avg(_ xs: [Double]) -> Double { xs.reduce(0, +) / Double(xs.count) }
        func kg(_ v: Double) -> String { (v > 0 ? "+" : "") + (v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v)) + " kg" }
        var out: [(score: Int, line: String)] = []
        for (k, t) in tallies {
            var notes: [String] = []
            var score = 0
            if t.kgDelta.count >= 2, abs(avg(t.kgDelta)) >= 1 {
                notes.append("weight \(kg(avg(t.kgDelta))) vs plan on average"); score += t.kgDelta.count
            }
            if t.withRange >= 2, t.above + t.below > 0 {
                if t.above > 0 { notes.append("reps above the range in \(t.above) of \(t.withRange) sets") }
                if t.below > 0 { notes.append("reps below the range in \(t.below) of \(t.withRange) sets") }
                score += t.above + t.below
            }
            if t.skipped > 0 { notes.append("\(t.skipped) planned set\(t.skipped == 1 ? "" : "s") skipped"); score += t.skipped }
            if t.added > 0 { notes.append("\(t.added) set\(t.added == 1 ? "" : "s") added"); score += t.added }
            if !t.rir.isEmpty, !t.targetRIR.isEmpty, abs(avg(t.rir) - avg(t.targetRIR)) >= 1 {
                notes.append(String(format: "RIR %.0f vs %.0f planned", avg(t.rir), avg(t.targetRIR))); score += t.rir.count
            }
            if let drift = duration.restDrift[k], abs(drift) >= 20 {
                notes.append("rests about \(Int(abs(drift).rounded())) s \(drift > 0 ? "longer" : "shorter") than planned"); score += 2
            }
            let tags = t.tags.filter { $0.value >= 2 }.sorted { $0.value > $1.value }.map { "\"\($0.key)\" ×\($0.value)" }
            if !tags.isEmpty { notes.append("tagged " + tags.joined(separator: ", ")); score += tags.count }
            guard !notes.isEmpty else { continue }
            let n = t.sessions.count
            out.append((score, "- \(names[k] ?? k) (\(n) session\(n == 1 ? "" : "s")): " + notes.joined(separator: "; ") + "."))
        }
        return out.sorted { ($0.score, $1.line) > ($1.score, $0.line) }.prefix(25).map(\.line)
    }
}
