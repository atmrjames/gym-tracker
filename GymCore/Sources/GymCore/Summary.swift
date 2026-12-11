import Foundation

/// The end-of-workout summary and the compact text copied to the AI (spec sections 4 and 9).
/// Built from plain values so the rules are testable on any platform; the app fills it from SwiftData.
public struct WorkoutSummary: Equatable, Sendable {
    public struct Exercise: Equatable, Sendable {
        public var name: String
        public var primaryMuscles: [Muscle]
        public var sets: [SetRecord]
        public var effortRPE: Double?
        /// The right side's effort when logged per side.
        public var effortRPERight: Double?
        public var tags: [String]
        public var notes: String?
        /// Completed working sets of this exercise in earlier workouts, any order (for PRs).
        public var history: [SetRecord]
        /// Completed working sets from the most recent earlier workout that had any, whichever app logged it (for "vs last").
        public var lastTime: [SetRecord]
        public var lastDate: Date?
        /// How many times the logged weight counts towards volume: 2 for two dumbbells or reps on each side.
        public var volumeFactor: Double
        /// "Superset 3" when the exercise's working sets were in a superset or circuit.
        public var group: String?

        public init(name: String, primaryMuscles: [Muscle] = [], sets: [SetRecord], effortRPE: Double? = nil,
                    tags: [String] = [], notes: String? = nil, history: [SetRecord] = [], lastTime: [SetRecord] = [],
                    lastDate: Date? = nil, volumeFactor: Double = 1, group: String? = nil, effortRPERight: Double? = nil) {
            self.effortRPERight = effortRPERight
            self.name = name; self.primaryMuscles = primaryMuscles; self.sets = sets; self.effortRPE = effortRPE
            self.tags = tags; self.notes = notes; self.history = history; self.lastTime = lastTime
            self.lastDate = lastDate; self.volumeFactor = volumeFactor; self.group = group
        }

        /// Reps × kg over completed working sets, times the volume factor.
        public var volumeKg: Double { Self.volume(working, factor: volumeFactor) }
        /// A set logged per side counts each side once, whatever the factor.
        static func volume(_ sets: [SetRecord], factor: Double) -> Double {
            sets.reduce(0) { total, s in
                let left = Double(s.reps ?? 0) * (s.weightKg ?? 0)
                guard let right = s.repsRight else { return total + left * factor }
                return total + left + Double(right) * (s.weightKgRight ?? s.weightKg ?? 0)
            }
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
    public var estimatedMinutes: Int?
    public var exercises: [Exercise]
    /// Outside weather when the workout started: °C and relative humidity (0-1).
    public var temperatureC: Double?
    public var humidity: Double?
    public var weatherCondition: String?

    public init(name: String, startedAt: Date?, endedAt: Date?, sessionRPE: Double? = nil, notes: String? = nil,
                estimatedMinutes: Int? = nil, exercises: [Exercise]) {
        self.name = name; self.startedAt = startedAt; self.endedAt = endedAt; self.sessionRPE = sessionRPE
        self.notes = notes; self.estimatedMinutes = estimatedMinutes; self.exercises = Self.merged(exercises)
    }

    /// "Mostly cloudy, 31°C, 70% humidity"
    public var weather: String? {
        temperatureC.map { Self.weatherText(temperatureC: $0, humidity: humidity, condition: weatherCondition) }
    }

    public static func weatherText(temperatureC t: Double, humidity: Double?, condition: String? = nil) -> String {
        let c = condition.map { $0.prefix(1).uppercased() + $0.dropFirst().lowercased() + ", " } ?? ""
        return c + "\(Int(t.rounded()))°C" + (humidity.map { ", \(Int(($0 * 100).rounded()))% humidity" } ?? "")
    }

    /// Completed working sets and the working sets the plan had (planned sets that were skipped count too).
    public var workingSets: (done: Int, planned: Int) {
        let all = exercises.flatMap(\.sets).filter { $0.kind == .working }
        return (all.filter { $0.status == .completed }.count, all.count)
    }

    /// One entry per exercise: a ramp-only block and its superset, or an exercise repeated later, read as one line.
    static func merged(_ exercises: [Exercise]) -> [Exercise] {
        var result: [Exercise] = []
        for e in exercises {
            guard let i = result.firstIndex(where: { $0.name == e.name }) else { result.append(e); continue }
            result[i].sets += e.sets
            result[i].effortRPE = e.effortRPE ?? result[i].effortRPE
            result[i].effortRPERight = e.effortRPERight ?? result[i].effortRPERight
            result[i].tags += e.tags.filter { !result[i].tags.contains($0) }
            result[i].notes = [result[i].notes, e.notes].compactMap { $0 }.joined(separator: "; ").nilIfEmpty
            if result[i].primaryMuscles.isEmpty { result[i].primaryMuscles = e.primaryMuscles }
            result[i].group = result[i].group ?? e.group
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
    public var volumeKg: Double { exercises.reduce(0) { $0 + $1.volumeKg } }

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
        if let d = durationS {
            header.append("\(Int((d / 60).rounded())) min" + (estimatedMinutes.map { " (planned \($0))" } ?? ""))
        }
        let sets = workingSets
        if sets.planned > 0 { header.append(sets.done == sets.planned ? "\(sets.done) working sets" : "\(sets.done) of \(sets.planned) working sets") }
        if volumeKg > 0 { header.append("volume \(Self.number(volumeKg.rounded())) kg") }
        if let sessionRPE { header.append("session effort \(Self.number(sessionRPE))/10") }
        if let weather { header.append(weather) }
        var lines = [header.joined(separator: " · ")]
        var lastGroup: String?
        for e in exercises where !e.done.isEmpty || !e.sets.isEmpty {
            if let g = e.group, g != lastGroup {
                lines.append("\(g): " + exercises.filter { $0.group == g }.map(\.name).joined(separator: " + "))
            }
            lastGroup = e.group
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
            for (kind, label) in [(SetType.ramp, "ramps"), (.warmup, "warm-up"), (.mobility, "mobility")] {
                let sets = before.filter { $0.kind == kind }
                if !sets.isEmpty { parts.append(label + " " + group(sets)) }
            }
        }
        if !e.working.isEmpty { parts.append(group(e.working)) }
        let skipped = e.sets.filter { $0.status == .skipped }.count
        if skipped > 0 { parts.append(e.done.isEmpty ? "skipped" : "\(skipped) skipped") }
        if let rpe = e.effortRPE, let right = e.effortRPERight {
            parts.append("RIR left \(number(10 - rpe)), right \(number(10 - right))")
        } else if let rpe = e.effortRPE { parts.append("RPE \(number(rpe)) (RIR \(number(10 - rpe)))") }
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
            if let reps = s.reps { value = s.repsRight.map { "\(reps)/\($0)" } ?? "\(reps)" }
            else if let d = s.durationS { value = duration(d) + (s.distanceM.map { " \(number(($0 / 10).rounded() / 100)) km" } ?? "") }
            else { value = s.status == .completed ? "done" : "?" }
            let kg = (s.weightKg ?? 0) > 0 ? s.weightKg : nil
            if let right = s.weightKgRight, right != s.weightKg, let reps = s.reps {   // different weights per side
                runs.append((nil, ["\(number(s.weightKg ?? 0)) x \(reps) / \(number(right)) x \(s.repsRight ?? 0)"]))
                continue
            }
            if let last = runs.last, last.kg == kg { runs[runs.count - 1].values.append(value) }
            else { runs.append((kg, [value])) }
        }
        return runs.map { run in
            guard let kg = run.kg else {
                if run.values.first?.contains(" x ") == true { return run.values.joined(separator: ", ") }   // uneven sides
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
    /// The top set (heaviest, then most reps) against last time's, then working volume, so a heavier plan
    /// isn't read as progress on its own: "vs 8 Dec: top set 155 x 10 (same), volume +3%".
    public static func versusLast(_ e: Exercise) -> String? {
        let now = e.working.filter { ($0.reps ?? 0) > 0 }, before = e.lastTime.filter { ($0.reps ?? 0) > 0 }
        guard let top = topSet(now), let lastTop = topSet(before) else { return nil }
        let when = e.lastDate.map { "vs " + dayMonth($0) } ?? "vs last"
        var parts: [String] = []
        let topText = setText(top)
        if top.weightKg == lastTop.weightKg && top.reps == lastTop.reps && top.repsRight == lastTop.repsRight
            && top.weightKgRight == lastTop.weightKgRight { parts.append("top set \(topText) (same)") }
        else { parts.append("top set \(topText) (was \(setText(lastTop)))") }
        // The exercise's factor both times, so sets logged per side compare fairly with sets logged as one.
        let v = Exercise.volume(now, factor: e.volumeFactor), lastV = Exercise.volume(before, factor: e.volumeFactor)
        if v > 0, lastV > 0 {
            let pct = Int(((v / lastV - 1) * 100).rounded())
            parts.append(pct == 0 ? "volume same" : "volume \(pct > 0 ? "+" : "−")\(abs(pct))%")
        } else {
            let reps = now.reduce(0) { $0 + ($1.reps ?? 0) + ($1.repsRight ?? 0) }
            let lastReps = before.reduce(0) { $0 + ($1.reps ?? 0) + ($1.repsRight ?? 0) }
            if reps != lastReps { parts.append("reps \(lastReps) → \(reps)") }
        }
        if now.count != before.count { parts.append("\(now.count) set\(now.count == 1 ? "" : "s") (was \(before.count))") }
        return "\(when): " + parts.joined(separator: ", ")
    }

    static func topSet(_ sets: [SetRecord]) -> SetRecord? {
        sets.max { (($0.weightKg ?? 0), ($0.reps ?? 0)) < (($1.weightKg ?? 0), ($1.reps ?? 0)) }
    }

    static func setText(_ s: SetRecord) -> String {
        let reps = s.repsRight.map { "\(s.reps ?? 0)/\($0)" } ?? "\(s.reps ?? 0)"
        return (s.weightKg ?? 0) > 0 ? "\(number(s.weightKg!)) x \(reps)" : "\(reps) reps"
    }

    static func dayMonth(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_AU"); f.timeZone = HistoryCSV.timeZone; f.dateFormat = "d MMM"
        return f.string(from: d)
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
