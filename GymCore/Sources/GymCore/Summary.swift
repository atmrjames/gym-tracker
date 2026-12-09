import Foundation

/// The end-of-workout summary and the compact text copied to the AI (spec sections 4 and 9).
/// Built from plain values so the rules are testable on any platform; the app fills it from SwiftData.
public struct WorkoutSummary: Equatable, Sendable {
    public struct Exercise: Equatable, Sendable {
        public var name: String
        public var primaryMuscles: [Muscle]
        public var sets: [SetRecord]
        public var effortRPE: Double?
        public var tags: [String]
        public var notes: String?
        /// Completed working sets of this exercise in earlier workouts, any order (for PRs).
        public var history: [SetRecord]
        /// Completed working sets from the most recent earlier workout (for "vs last").
        public var lastTime: [SetRecord]

        public init(name: String, primaryMuscles: [Muscle] = [], sets: [SetRecord], effortRPE: Double? = nil,
                    tags: [String] = [], notes: String? = nil, history: [SetRecord] = [], lastTime: [SetRecord] = []) {
            self.name = name; self.primaryMuscles = primaryMuscles; self.sets = sets; self.effortRPE = effortRPE
            self.tags = tags; self.notes = notes; self.history = history; self.lastTime = lastTime
        }

        var done: [SetRecord] { sets.filter { $0.status == .completed } }
        var working: [SetRecord] { done.filter { $0.kind == .working } }
    }

    public enum Record: Equatable, Sendable {
        case heaviest(exercise: String, kg: Double, previous: Double?)
        case mostReps(exercise: String, reps: Int, atKg: Double?, previous: Int?)

        public var text: String {
            switch self {
            case let .heaviest(e, kg, prev):
                "\(e): heaviest \(Self.kg(kg))" + (prev.map { " (was \(Self.kg($0)))" } ?? "")
            case let .mostReps(e, reps, kg, prev):
                "\(e): \(reps) reps" + (kg.map { " at \(Self.kg($0))" } ?? "") + (prev.map { " (was \($0))" } ?? "")
            }
        }

        static func kg(_ v: Double) -> String { WorkoutSummary.number(v) + " kg" }
    }

    public var name: String
    public var startedAt: Date?
    public var endedAt: Date?
    public var sessionRPE: Double?
    public var notes: String?
    public var exercises: [Exercise]

    public init(name: String, startedAt: Date?, endedAt: Date?, sessionRPE: Double? = nil, notes: String? = nil,
                exercises: [Exercise]) {
        self.name = name; self.startedAt = startedAt; self.endedAt = endedAt; self.sessionRPE = sessionRPE
        self.notes = notes; self.exercises = Self.merged(exercises)
    }

    /// One entry per exercise: a ramp-only block and its superset, or an exercise repeated later, read as one line.
    static func merged(_ exercises: [Exercise]) -> [Exercise] {
        var result: [Exercise] = []
        for e in exercises {
            guard let i = result.firstIndex(where: { $0.name == e.name }) else { result.append(e); continue }
            result[i].sets += e.sets
            result[i].effortRPE = e.effortRPE ?? result[i].effortRPE
            result[i].tags += e.tags.filter { !result[i].tags.contains($0) }
            result[i].notes = [result[i].notes, e.notes].compactMap { $0 }.joined(separator: "; ").nilIfEmpty
            if result[i].primaryMuscles.isEmpty { result[i].primaryMuscles = e.primaryMuscles }
        }
        return result
    }

    public var durationS: Double? {
        guard let startedAt, let endedAt else { return nil }
        return endedAt.timeIntervalSince(startedAt)
    }

    public var completedSets: Int { exercises.reduce(0) { $0 + $1.done.count } }
    public var skippedSets: Int { exercises.reduce(0) { $0 + $1.sets.filter { $0.status == .skipped }.count } }

    /// Reps × kg over completed working sets (ramps and warm-ups left out).
    public var volumeKg: Double {
        exercises.flatMap(\.working).reduce(0) { $0 + Double($1.reps ?? 0) * ($1.weightKg ?? 0) }
    }

    /// Primary muscles of exercises with at least one completed working set, in first-trained order.
    public var musclesWorked: [Muscle] {
        var seen = Set<Muscle>()
        return exercises.filter { !$0.working.isEmpty }.flatMap(\.primaryMuscles).filter { seen.insert($0).inserted }
    }

    /// One record per exercise at most: a heavier load beats more reps. Needs earlier history to compare against.
    public var records: [Record] {
        exercises.compactMap { e in
            let now = e.working.filter { ($0.reps ?? 0) > 0 }
            guard !now.isEmpty, !e.history.isEmpty else { return nil }
            let before = e.history.filter { ($0.reps ?? 0) > 0 }
            if let top = now.compactMap(\.weightKg).max(), top > 0 {
                let prevTop = before.compactMap(\.weightKg).max()
                if prevTop == nil || top > prevTop! { return .heaviest(exercise: e.name, kg: top, previous: prevTop) }
                // More reps than ever at this load or heavier.
                for set in now.sorted(by: { ($0.weightKg ?? 0) > ($1.weightKg ?? 0) }) {
                    guard let kg = set.weightKg, let reps = set.reps else { continue }
                    let prev = before.filter { ($0.weightKg ?? 0) >= kg }.compactMap(\.reps).max()
                    if let prev, reps > prev { return .mostReps(exercise: e.name, reps: reps, atKg: kg, previous: prev) }
                }
                return nil
            }
            guard now.allSatisfy({ $0.weightKg == nil || $0.weightKg == 0 }),
                  let best = now.compactMap(\.reps).max(), let prev = before.compactMap(\.reps).max(), best > prev
            else { return nil }
            return .mostReps(exercise: e.name, reps: best, atKg: nil, previous: prev)
        }
    }

    // MARK: Compact text (spec section 9)

    /// Header line, then one line per exercise, e.g.
    /// "Machine Bench Press: ramps 65 x 6, 105 x 3 | 140 x 12, 12, 11 | RPE 8 (RIR 2) | +1 rep vs last".
    public func text(calendar: Calendar = .current) -> String {
        var header: [String] = []
        if let startedAt {
            let f = DateFormatter()
            f.calendar = calendar; f.timeZone = calendar.timeZone; f.locale = Locale(identifier: "en_AU")
            f.dateFormat = "EEE d MMM yyyy"
            header.append(f.string(from: startedAt))
        }
        if !name.isEmpty { header.append(name) }
        if let d = durationS { header.append("\(Int((d / 60).rounded())) min") }
        if volumeKg > 0 { header.append("volume \(Self.number(volumeKg.rounded())) kg") }
        if let sessionRPE { header.append("session effort \(Self.number(sessionRPE))/10") }
        var lines = [header.joined(separator: " · ")]
        for e in exercises where !e.done.isEmpty || !e.sets.isEmpty {
            lines.append(Self.line(e))
        }
        let prs = records
        if !prs.isEmpty { lines.append("PRs: " + prs.map(\.text).joined(separator: "; ")) }
        if let notes, !notes.isEmpty { lines.append("Notes: \(notes)") }
        return lines.joined(separator: "\n")
    }

    public static func line(_ e: Exercise) -> String {
        var parts: [String] = []
        let before = e.done.filter { $0.kind != .working }
        if !before.isEmpty {
            let ramps = before.filter { $0.kind == .ramp }, other = before.filter { $0.kind != .ramp }
            if !ramps.isEmpty { parts.append("ramps " + group(ramps)) }
            if !other.isEmpty { parts.append("warm-up " + group(other)) }
        }
        if !e.working.isEmpty { parts.append(group(e.working)) }
        let skipped = e.sets.filter { $0.status == .skipped }.count
        if skipped > 0 { parts.append(e.done.isEmpty ? "skipped" : "\(skipped) skipped") }
        if let rpe = e.effortRPE { parts.append("RPE \(number(rpe)) (RIR \(number(10 - rpe)))") }
        if let change = planChange(e) { parts.append(change) }
        if let vs = versusLast(e) { parts.append(vs) }
        if !e.tags.isEmpty { parts.append(e.tags.joined(separator: ", ").lowercased()) }
        if let notes = e.notes, !notes.isEmpty { parts.append(notes) }
        return "\(e.name): " + parts.joined(separator: " | ")
    }

    /// "140 x 12, 12, 11" with a new weight starting a new run: "60 x 10, 65 x 8, 8". Timed sets as m:ss.
    static func group(_ sets: [SetRecord]) -> String {
        var runs: [(kg: Double?, values: [String])] = []
        for s in sets {
            let value: String
            if let reps = s.reps { value = "\(reps)" }
            else if let d = s.durationS { value = duration(d) + (s.distanceM.map { " \(number(($0 / 10).rounded() / 100)) km" } ?? "") }
            else { value = "?" }
            let kg = (s.weightKg ?? 0) > 0 ? s.weightKg : nil
            if let last = runs.last, last.kg == kg { runs[runs.count - 1].values.append(value) }
            else { runs.append((kg, [value])) }
        }
        return runs.map { run in
            guard let kg = run.kg else {
                return run.values.joined(separator: ", ") + (sets.first?.reps != nil ? " reps" : "")
            }
            return "\(number(kg)) x " + run.values.joined(separator: ", ")
        }.joined(separator: ", ")
    }

    /// Notes where the logged working sets differ from the plan's weight, or fall outside its rep range.
    static func planChange(_ e: Exercise) -> String? {
        let planned = e.working.filter { $0.targetWeightKg != nil || $0.targetReps != nil }
        guard !planned.isEmpty else { return nil }
        var notes: [String] = []
        let targetKg = Set(planned.compactMap(\.targetWeightKg))
        let usedKg = Set(planned.compactMap(\.weightKg))
        if !targetKg.isEmpty, !usedKg.isEmpty, targetKg != usedKg {
            notes.append("plan " + targetKg.sorted().map(number).joined(separator: "/") + " kg")
        }
        let below = planned.filter { s in s.reps.map { $0 < (s.targetReps?.min ?? 0) } ?? false }.count
        let above = planned.filter { s in s.reps.map { $0 > (s.targetReps?.max ?? .max) } ?? false }.count
        if below > 0 { notes.append("\(below) below rep range") }
        if above > 0 { notes.append("\(above) above rep range") }
        return notes.isEmpty ? nil : notes.joined(separator: ", ")
    }

    /// Heavier or lighter top weight than last time; at the same weight, the change in reps over the sets done
    /// both times, matched in order (so skipped sets don't count as lost reps).
    static func versusLast(_ e: Exercise) -> String? {
        guard !e.working.isEmpty, !e.lastTime.isEmpty else { return nil }
        let top = e.working.compactMap(\.weightKg).max() ?? 0
        let lastTop = e.lastTime.compactMap(\.weightKg).max() ?? 0
        if top != lastTop { return (top > lastTop ? "+" : "−") + number(abs(top - lastTop)) + " kg vs last" }
        let n = min(e.working.count, e.lastTime.count)
        let reps = e.working.prefix(n).compactMap(\.reps).reduce(0, +)
        let lastReps = e.lastTime.prefix(n).compactMap(\.reps).reduce(0, +)
        guard reps > 0 || lastReps > 0 else { return nil }
        let d = reps - lastReps
        return d == 0 ? "same as last" : "\(d > 0 ? "+" : "−")\(abs(d)) rep\(abs(d) == 1 ? "" : "s") vs last"
    }

    static func number(_ v: Double) -> String {
        v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v).replacingOccurrences(of: ".0", with: "")
    }

    static func duration(_ s: Double) -> String {
        let t = Int(s.rounded())
        return String(format: "%d:%02d", t / 60, t % 60)
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
