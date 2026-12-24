import Foundation

/// The import preview's choices (spec section 3): loads not on the equipment are never snapped, so the user
/// picks the lower or higher weight; unknown exercises are mapped to an existing one or created.
public enum PlanReview {
    public struct LoadProblem: Equatable, Sendable, Identifiable {
        public var line: Int
        public var exercise: String
        public var kg: Double
        public var equipment: String
        public var lower: Double?
        public var higher: Double?
        public var id: Int { line }
    }

    public static func loadProblems(_ plan: Plan, library: ExerciseLibrary) -> [LoadProblem] {
        plan.rows.compactMap { row in
            guard let kg = row.targetWeightKg,
                  let equipment = equipment(for: row, library: library),
                  !equipment.isAvailable(kg) else { return nil }
            let (lower, higher) = equipment.nearest(to: kg)
            return LoadProblem(line: row.line, exercise: row.exercise, kg: kg, equipment: equipment.name, lower: lower, higher: higher)
        }
    }

    /// The equipment a plan row means: the way its weight mode or old name points to, else the exercise's default
    /// way (its first option). James, 20 Dec: Chest Fly at 65 kg was checked against the dumbbells, not the machine.
    public static func equipment(for row: PlanRow, library: ExerciseLibrary) -> Equipment? {
        guard let ref = library.match(row.exercise) else { return library.equipment(for: row.exercise, weightMode: row.weightMode) }
        let way = ref.option(named: row.exercise, weightMode: row.weightMode) ?? ref.options.first
        if let way, let e = way.equipment.compactMap({ Equipment.named($0) }).first(where: { !$0.availableKg.isEmpty }) { return e }
        return library.equipment(for: row.exercise, weightMode: row.weightMode ?? way?.weightMode ?? ref.weightMode)
    }

    /// Exercise names the library doesn't know, in plan order.
    public static func unknownExercises(_ plan: Plan, library: ExerciseLibrary) -> [String] {
        var seen = Set<String>()
        return plan.rows.map(\.exercise).filter { library.match($0) == nil && seen.insert($0.lowercased()).inserted }
    }

    /// Applies the chosen loads (by row line) and exercise mapping (plan name → library name).
    public static func apply(_ plan: Plan, loads: [Int: Double], mapping: [String: String]) -> Plan {
        var out = plan
        for i in out.rows.indices {
            if let kg = loads[out.rows[i].line] { out.rows[i].targetWeightKg = kg }
            if let name = mapping.first(where: { $0.key.lowercased() == out.rows[i].exercise.lowercased() })?.value {
                out.rows[i].exercise = name
            }
        }
        return out
    }

    /// A new library entry for an exercise first seen in a plan, described by its rows.
    public static func newExercise(_ name: String, in plan: Plan) -> ExerciseRef {
        let rows = plan.rows.filter { $0.exercise.lowercased() == name.lowercased() }
        let timed = rows.contains { $0.targetDurationS != nil } && rows.allSatisfy { $0.targetReps == nil }
        let weighted = rows.contains { $0.targetWeightKg != nil }
        var ref = ExerciseRef(name: name, measurement: timed ? .duration : weighted ? .repsWeight : .repsOnly,
                              weightMode: rows.compactMap(\.weightMode).first)
        ref.sideMode = rows.compactMap(\.sideMode).first
        return ref
    }
}
