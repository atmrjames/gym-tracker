import Foundation

/// One exercise's history: sessions, personal records and trend series (spec section 3, exercise detail).
public struct ExerciseProgress: Equatable, Sendable {
    public struct Session: Equatable, Sendable, Identifiable {
        public var id: UUID          // the workout
        public var date: Date
        public var sets: [SetRecord] // completed, in order
        public var effortRPE: Double?
        /// What it was done with, for an exercise done several ways ("Press station", "Dumbbell pairs + Adjustable bench").
        public var equipment: String?

        public init(id: UUID, date: Date, sets: [SetRecord], effortRPE: Double? = nil, equipment: String? = nil) {
            self.id = id; self.date = date; self.sets = sets.filter { $0.status == .completed }; self.effortRPE = effortRPE
            self.equipment = equipment
        }

        public var working: [SetRecord] { sets.filter { $0.kind == .working } }
        public var topKg: Double? { working.compactMap(\.weightKg).filter { $0 > 0 }.max() }
        public var volumeKg: Double { working.reduce(0) { $0 + Double($1.reps ?? 0) * ($1.weightKg ?? 0) } }
        public var bestReps: Int? { working.compactMap(\.reps).max() }
        public var totalDurationS: Double { sets.compactMap(\.durationS).reduce(0, +) }
        /// "140 x 12, 12, 11 · RIR 2" (working sets; all sets when there are no working ones).
        public var line: String {
            let shown = working.isEmpty ? sets : working
            return WorkoutSummary.group(shown) + (effortRPE.map { " · RIR \(PlanParser.format(10 - $0))" } ?? "")
        }
    }

    public struct Best: Equatable, Sendable {
        public var reps: Int?
        public var kg: Double?
        public var date: Date
    }

    public enum Metric: String, CaseIterable, Sendable, Identifiable {
        case topWeight = "Top weight", volume = "Volume", bestReps = "Best reps", duration = "Time"
        public var id: Self { self }
    }

    /// Newest first.
    public var sessions: [Session]

    public init(_ sessions: [Session]) {
        // One session per workout (a ramp block and its superset are one), newest first.
        var merged: [UUID: Session] = [:]
        for s in sessions {
            if var m = merged[s.id] { m.sets += s.sets; m.effortRPE = s.effortRPE ?? m.effortRPE; merged[s.id] = m } else { merged[s.id] = s }
        }
        self.sessions = merged.values.filter { !$0.sets.isEmpty }.sorted { $0.date > $1.date }
    }

    /// The equipment its sessions used, most recent first (only when it was done more than one way).
    public var equipmentUsed: [String] {
        let names = sessions.compactMap(\.equipment).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        return names.count > 1 ? names : []
    }

    /// Only the sessions done with this equipment: dumbbell kg per hand and stack kg don't belong on one chart.
    public func only(_ equipment: String?) -> ExerciseProgress {
        guard let equipment else { return self }
        return ExerciseProgress(sessions.filter { $0.equipment == equipment })
    }

    /// Heaviest working set (most reps at that weight breaks ties).
    public var heaviest: Best? {
        best { a, b in (a.weightKg ?? 0, a.reps ?? 0) < (b.weightKg ?? 0, b.reps ?? 0) }.flatMap { ($0.kg ?? 0) > 0 ? $0 : nil }
    }

    /// Biggest single set by reps × kg.
    public var bestSet: Best? {
        best { a, b in Double(a.reps ?? 0) * (a.weightKg ?? 0) < Double(b.reps ?? 0) * (b.weightKg ?? 0) }
            .flatMap { ($0.kg ?? 0) > 0 && ($0.reps ?? 0) > 0 ? $0 : nil }
    }

    /// Most reps in one working set (bodyweight exercises' main record).
    public var mostReps: Best? {
        best { a, b in (a.reps ?? 0, a.weightKg ?? 0) < (b.reps ?? 0, b.weightKg ?? 0) }.flatMap { ($0.reps ?? 0) > 0 ? $0 : nil }
    }

    /// Most reps achieved at each weight, heaviest first: the "reps at weight" records.
    public var repsAtWeight: [Best] {
        var best: [Double: Best] = [:]
        for s in sessions.reversed() {
            for set in s.working {
                guard let kg = set.weightKg, kg > 0, let reps = set.reps, reps > 0 else { continue }
                if reps > (best[kg]?.reps ?? 0) { best[kg] = Best(reps: reps, kg: kg, date: s.date) }
            }
        }
        return best.values.sorted { ($0.kg ?? 0) > ($1.kg ?? 0) }
    }

    /// Oldest first, for charts; sessions without a value are left out.
    public func series(_ metric: Metric, since: Date = .distantPast) -> [(date: Date, value: Double)] {
        sessions.reversed().filter { $0.date >= since }.compactMap { s in
            let v: Double? = switch metric {
            case .topWeight: s.topKg
            case .volume: s.volumeKg > 0 ? s.volumeKg : nil
            case .bestReps: s.bestReps.map(Double.init)
            case .duration: s.totalDurationS > 0 ? s.totalDurationS / 60 : nil
            }
            return v.map { (s.date, $0) }
        }
    }

    /// Metrics with data, in display order.
    public var metrics: [Metric] { Metric.allCases.filter { !series($0).isEmpty } }

    /// Earliest set wins a tie, so a record keeps the date it was first set.
    private func best(_ less: (SetRecord, SetRecord) -> Bool) -> Best? {
        var result: (set: SetRecord, date: Date)?
        for s in sessions.reversed() {
            for set in s.working where result == nil || less(result!.set, set) { result = (set, s.date) }
        }
        return result.map { Best(reps: $0.set.reps, kg: $0.set.weightKg, date: $0.date) }
    }
}
