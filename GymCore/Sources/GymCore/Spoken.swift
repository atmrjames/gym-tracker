import Foundation

/// Sets, dates and rests as Siri should say them: "3 sets at 65 kilos: 10, 10 and 8 reps". The app's own short
/// forms ("10 × 65 kg", "1:30") are read out badly.
public enum Spoken {
    public static func list(_ items: [String]) -> String {
        guard let last = items.last, items.count > 1 else { return items.first ?? "" }
        return items.dropLast().joined(separator: ", ") + " and " + last
    }

    private static func plural(_ n: Int, _ unit: String) -> String { "\(n) \(unit)\(n == 1 ? "" : "s")" }

    public static func kilos(_ kg: Double, perHand: Bool = false) -> String {
        "\(PlanParser.format(kg)) \(kg == 1 ? "kilo" : "kilos")" + (perHand ? " per hand" : "")
    }

    /// "45 seconds", "1 minute 30 seconds", "1 hour 5 minutes".
    public static func duration(_ seconds: Double) -> String {
        let t = Int(seconds.rounded())
        let h = t / 3600, m = t / 60 % 60, s = t % 60
        let parts = h > 0 ? [plural(h, "hour"), m > 0 ? plural(m, "minute") : nil]
            : [m > 0 ? plural(m, "minute") : nil, s > 0 || m == 0 ? plural(s, "second") : nil]
        return parts.compactMap { $0 }.joined(separator: " ")
    }

    public static func distance(_ metres: Double) -> String {
        metres < 1000 ? plural(Int(metres.rounded()), "metre") : "\(PlanParser.format((metres / 10).rounded() / 100)) kilometres"
    }

    /// "today", "yesterday", "on Monday" within the last week, else "on 14 December", with the year if it's another one.
    public static func day(_ date: Date, now: Date, calendar: Calendar) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        if days == 0 { return "today" }
        if days == 1 { return "yesterday" }
        let c = calendar.dateComponents([.year, .month, .day, .weekday], from: date)
        if (2...6).contains(days) { return "on " + WorkoutSearch.weekdays[c.weekday! - 1].capitalized }
        let year = calendar.component(.year, from: now) == c.year ? "" : " \(c.year!)"
        return "on \(c.day!) \(WorkoutSearch.months[c.month! - 1].capitalized)\(year)"
    }

    /// One completed set: "10 reps at 65 kilos", "left 10, right 8 reps at 12 kilos", "45 seconds".
    static func done(_ s: SetRecord, perHand: Bool) -> String {
        var parts: [String] = []
        let kg = s.weightKg.flatMap { $0 > 0 ? $0 : nil }
        if let reps = s.reps {
            if let right = s.repsRight {
                if let kg, let kgRight = s.weightKgRight, kgRight != kg {
                    parts.append("left \(plural(reps, "rep")) at \(kilos(kg)), right \(plural(right, "rep")) at \(kilos(kgRight))")
                } else {
                    parts.append((right == reps ? "\(plural(reps, "rep")) each side" : "left \(reps), right \(plural(right, "rep"))")
                                 + (kg.map { " at " + kilos($0, perHand: perHand) } ?? ""))
                }
            } else {
                parts.append(plural(reps, "rep") + (kg.map { " at " + kilos($0, perHand: perHand) } ?? ""))
            }
        } else if let kg {
            parts.append(kilos(kg, perHand: perHand))
        }
        if let d = s.distanceM, d > 0 { parts.append(distance(d)) }
        if let t = s.durationS, t > 0 { parts.append((parts.isEmpty ? "" : "in ") + duration(t)) }
        return parts.isEmpty ? "done" : parts.joined(separator: " ")
    }

    /// An exercise's completed sets, as short as they allow.
    public static func done(_ sets: [SetRecord], perHand: Bool = false) -> String {
        guard let first = sets.first else { return "" }
        let each = sets.map { done($0, perHand: perHand) }
        if sets.count == 1 { return each[0] }
        if each.allSatisfy({ $0 == each[0] }) { return "\(sets.count) sets of \(each[0])" }
        let repsOnly = sets.allSatisfy { $0.reps != nil && $0.repsRight == nil && ($0.durationS ?? 0) == 0 && ($0.distanceM ?? 0) == 0 }
        if repsOnly, sets.allSatisfy({ $0.weightKg == first.weightKg }) {
            let at = first.weightKg.flatMap { $0 > 0 ? " at " + kilos($0, perHand: perHand) : nil } ?? ""
            return "\(sets.count) sets\(at): \(list(sets.map { String($0.reps!) })) reps"
        }
        return "\(sets.count) sets: \(list(each))"
    }

    /// What a set still to do asks for: numbers already filled in for it, else its target. Empty when it has neither.
    public static func target(_ s: SetRecord, perHand: Bool = false, eachSide: Bool = false) -> String {
        var parts: [String] = []
        if let reps = s.reps ?? (s.targetReps.flatMap { $0.min == $0.max ? $0.min : nil }) {
            parts.append(plural(reps, "rep") + (eachSide ? " each side" : ""))
        } else if let r = s.targetReps {
            parts.append("\(r.min) to \(r.max) reps" + (eachSide ? " each side" : ""))
        }
        if let t = s.durationS ?? s.targetDurationS, t > 0 { parts.append((parts.isEmpty ? "" : "for ") + duration(t)) }
        if let kg = s.weightKg ?? s.targetWeightKg, kg > 0 { parts.append((parts.isEmpty ? "" : "at ") + kilos(kg, perHand: perHand)) }
        if let l = s.targetLevel { parts.append((parts.isEmpty ? "" : "at ") + "level \(PlanParser.format(l))") }
        let said = parts.joined(separator: " ")
        guard let rpm = Ride.rpm(s.targetCadenceRpm, s.targetCadenceMaxRpm)?.replacingOccurrences(of: "-", with: " to ") else { return said }
        return said.isEmpty ? rpm : said + ", " + rpm
    }

    /// "Lat Pulldown, set 2 of 3: 10 to 12 reps at 65 kilos." `number` counts sets of the same sort (ramps and
    /// warm-ups are warm-up sets).
    public static func next(_ exercise: String, set s: SetRecord, number: Int, of count: Int,
                            perHand: Bool = false, eachSide: Bool = false) -> String {
        let sort = s.kind == .ramp || s.kind == .warmup ? "warm-up set" : "set"
        let which = s.kind == .mobility && count == 1 ? "" : count == 1 ? ", one \(sort)" : ", \(sort) \(number) of \(count)"
        let what = target(s, perHand: perHand, eachSide: eachSide)
        return exercise + which + (what.isEmpty ? "." : ": \(what).")
    }
}
