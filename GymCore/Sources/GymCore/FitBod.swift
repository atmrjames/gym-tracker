import Foundation

/// One row of FitBod's WorkoutExport.csv (11 columns). Values are kept as FitBod wrote them so the legacy
/// export can be written back byte for byte.
public struct FitBodRow: Equatable, Hashable, Sendable {
    public var date: String          // "2026-12-06 07:57:07 +0000"; one session shares one timestamp
    public var exercise: String
    public var reps: Int
    public var weightKg: Double
    public var durationS: Double
    public var distanceM: Double
    public var incline: Double
    public var resistance: Double
    public var isWarmup: Bool
    public var note: String
    public var multiplier: Double

    public init(date: String, exercise: String, reps: Int, weightKg: Double, durationS: Double = 0, distanceM: Double = 0,
                incline: Double = 0, resistance: Double = 0, isWarmup: Bool = false, note: String = "", multiplier: Double = 1) {
        self.date = date; self.exercise = exercise; self.reps = reps; self.weightKg = weightKg
        self.durationS = durationS; self.distanceM = distanceM; self.incline = incline; self.resistance = resistance
        self.isWarmup = isWarmup; self.note = note; self.multiplier = multiplier
    }
}

/// Session timestamp + exercise + occurrence index within that session, so identical rows (three sets of
/// 10 x 10 kg) stay three sets and re-imports add nothing (spec section 14).
public struct FitBodIdentity: Hashable, Sendable, CustomStringConvertible {
    public var date: String
    public var exercise: String
    public var occurrence: Int
    public var description: String { "\(date) | \(exercise) | #\(occurrence + 1)" }
}

public enum FitBod {
    public static let columns = ["Date", "Exercise", "Reps", "Weight(kg)", "Duration(s)", "Distance(m)", "Incline",
                                 "Resistance", "isWarmup", "Note", "multiplier"]

    public struct ParseError: Error, Equatable, CustomStringConvertible {
        public var line: Int?
        public var message: String
        public var description: String { "\(line.map { "Row \($0): " } ?? "")\(message)" }
    }

    public static func parse(_ text: String) throws -> [FitBodRow] {
        let table = CSVTable(text: text)
        let missing = columns.filter { !table.has($0) }
        guard missing.isEmpty else { throw ParseError(line: nil, message: "Not a FitBod export: missing \(missing.joined(separator: ", ")).") }
        return try (0..<table.rows.count).map { r in
            func v(_ c: String) -> String { table.value(c, row: r) }
            func d(_ c: String) throws -> Double {
                guard let x = Double(v(c)) else { throw ParseError(line: r + 1, message: "\(c) \"\(v(c))\" isn't a number.") }
                return x
            }
            guard let reps = Int(v("Reps")) else { throw ParseError(line: r + 1, message: "Reps \"\(v("Reps"))\" isn't a whole number.") }
            guard !v("Date").isEmpty, !v("Exercise").isEmpty else { throw ParseError(line: r + 1, message: "Date or Exercise is blank.") }
            return FitBodRow(date: v("Date"), exercise: v("Exercise"), reps: reps, weightKg: try d("Weight(kg)"),
                             durationS: try d("Duration(s)"), distanceM: try d("Distance(m)"), incline: try d("Incline"),
                             resistance: try d("Resistance"), isWarmup: v("isWarmup").lowercased() == "true",
                             note: v("Note"), multiplier: try d("multiplier"))
        }
    }

    /// FitBod's own layout: LF line endings, no final newline, a space before Reps and multiplier.
    public static func write(_ rows: [FitBodRow]) -> String {
        let lines = rows.map { r in
            [r.date, r.exercise, " \(r.reps)", "\(r.weightKg)", "\(r.durationS)", "\(r.distanceM)", "\(r.incline)",
             "\(r.resistance)", r.isWarmup ? "true" : "false", r.note, " \(r.multiplier)"]
        }
        return CSV.write([columns] + lines, trailingNewline: false)
    }

    public static func identities(_ rows: [FitBodRow]) -> [FitBodIdentity] {
        var counts: [String: Int] = [:]
        return rows.map { row in
            let key = row.date + "\u{1F}" + row.exercise
            let n = counts[key, default: 0]
            counts[key] = n + 1
            return FitBodIdentity(date: row.date, exercise: row.exercise, occurrence: n)
        }
    }

    /// Sessions in file order (FitBod writes newest first); rows keep their order within a session.
    public static func sessions(_ rows: [FitBodRow]) -> [(date: String, rows: [FitBodRow])] {
        var order: [String] = []
        var grouped: [String: [FitBodRow]] = [:]
        for row in rows {
            if grouped[row.date] == nil { order.append(row.date) }
            grouped[row.date, default: []].append(row)
        }
        return order.map { ($0, grouped[$0]!) }
    }

    public static func date(_ text: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        return f.date(from: text)
    }
}

// MARK: Idempotent import

public struct FitBodImportDiff: Sendable {
    public var added: [(FitBodIdentity, FitBodRow)]
    public var unchanged: Int
    /// Same identity, different values: offered as corrections, never added as new sets.
    public var corrections: [(identity: FitBodIdentity, old: FitBodRow, new: FitBodRow)]
}

public extension FitBod {
    static func diff(existing: [FitBodIdentity: FitBodRow], incoming: [FitBodRow]) -> FitBodImportDiff {
        var diff = FitBodImportDiff(added: [], unchanged: 0, corrections: [])
        for (id, row) in zip(identities(incoming), incoming) {
            if let old = existing[id] {
                if old == row { diff.unchanged += 1 } else { diff.corrections.append((id, old, row)) }
            } else {
                diff.added.append((id, row))
            }
        }
        return diff
    }
}

// MARK: Reconciliation report

/// Weight mode suggested once at import from FitBod's multiplier, confirmed in the report.
public enum WeightModeSuggestion: Equatable, Sendable {
    case perSide                // multiplier 2 or 4
    case totalOrStack           // multiplier 1
    case bodyweightOrTimed      // multiplier 0
    case mixed([Double])        // the exercise used several multipliers
}

public struct ReconciliationReport: Sendable {
    public struct ExerciseLine: Sendable {
        public var name: String
        public var sets: Int
        public var warmups: Int
        public var sessions: Int
        public var lastDone: String
        public var suggestion: WeightModeSuggestion
        public var inLibrary: Bool
    }

    public var workouts: Int
    public var sets: Int
    public var warmupSets: Int
    public var timedOrDistanceSets: Int
    public var firstDate: String?
    public var lastDate: String?
    public var exercises: [ExerciseLine]

    public init(rows: [FitBodRow], library: ExerciseLibrary = ExerciseLibrary()) {
        let sessions = FitBod.sessions(rows)
        let dates = sessions.map(\.date).sorted()
        workouts = sessions.count
        sets = rows.count
        warmupSets = rows.filter(\.isWarmup).count
        timedOrDistanceSets = rows.filter { $0.durationS > 0 || $0.distanceM > 0 }.count
        firstDate = dates.first
        lastDate = dates.last
        exercises = Dictionary(grouping: rows, by: \.exercise).map { name, rs in
            let multipliers = Set(rs.map(\.multiplier)).sorted()
            let suggestion: WeightModeSuggestion
            switch multipliers {
            case [2], [4], [2, 4]: suggestion = .perSide
            case [1]: suggestion = .totalOrStack
            case [0]: suggestion = .bodyweightOrTimed
            default: suggestion = .mixed(multipliers)
            }
            return ExerciseLine(name: name, sets: rs.count, warmups: rs.filter(\.isWarmup).count,
                                sessions: Set(rs.map(\.date)).count, lastDone: rs.map(\.date).max() ?? "",
                                suggestion: suggestion, inLibrary: library.exercises.isEmpty || library.match(name) != nil)
        }.sorted { $0.sets != $1.sets ? $0.sets > $1.sets : $0.name < $1.name }
    }

    /// Markdown summary for the import screen and the milestone 3 acceptance check.
    public var markdown: String {
        var out = """
        # FitBod import reconciliation

        - Workouts: \(workouts)
        - Sets: \(sets) (\(warmupSets) warm-up, \(timedOrDistanceSets) timed or distance)
        - Dates: \(firstDate ?? "-") to \(lastDate ?? "-")
        - Exercises: \(exercises.count)

        | Exercise | Sets | Warm-up | Sessions | Last done | Weight mode (from multiplier) | In library |
        |---|---|---|---|---|---|---|

        """
        for e in exercises {
            let mode: String
            switch e.suggestion {
            case .perSide: mode = "per side"
            case .totalOrStack: mode = "total or stack (confirm)"
            case .bodyweightOrTimed: mode = "bodyweight or timed"
            case .mixed(let m): mode = "mixed \(m.map { String($0) }.joined(separator: "/")) (check)"
            }
            out += "| \(e.name) | \(e.sets) | \(e.warmups) | \(e.sessions) | \(e.lastDone.prefix(10)) | \(mode) | \(e.inLibrary ? "yes" : "new") |\n"
        }
        return out
    }
}
