import Foundation

public struct ImportIssue: Equatable, Sendable, CustomStringConvertible {
    public enum Severity: String, Sendable { case error, warning }
    public var severity: Severity
    public var line: Int?        // 1-based data row; nil for file-level problems
    public var message: String

    public var description: String { "\(severity) \(line.map { "row \($0)" } ?? "file"): \(message)" }
}

public struct PlanImport: Sendable {
    public var plan: Plan?
    public var issues: [ImportIssue]
    public var errors: [ImportIssue] { issues.filter { $0.severity == .error } }
    public var warnings: [ImportIssue] { issues.filter { $0.severity == .warning } }
    /// Nothing incomplete is saved without explicit confirmation: errors block saving outright.
    public var canSave: Bool { plan != nil && errors.isEmpty }
}

/// Reads a FormatVersion 1 plan (spec sections 6 and 14) and validates it for the import preview.
public enum PlanParser {
    public static let supportedVersions: Set<Int> = [1]
    public static let requiredColumns = ["FormatVersion", "PlanID", "WorkoutName", "Block", "BlockType", "RoundNo",
                                         "Order", "Exercise", "SetType", "SetNo"]

    public static func parse(_ pasted: String, library: ExerciseLibrary = ExerciseLibrary()) -> PlanImport {
        var issues: [ImportIssue] = []
        func error(_ line: Int?, _ m: String) { issues.append(ImportIssue(severity: .error, line: line, message: m)) }
        func warn(_ line: Int?, _ m: String) { issues.append(ImportIssue(severity: .warning, line: line, message: m)) }

        let table = CSVTable(text: stripCodeFences(pasted))
        guard !table.header.isEmpty, !table.rows.isEmpty else {
            error(nil, "No CSV rows found.")
            return PlanImport(plan: nil, issues: issues)
        }
        let missing = requiredColumns.filter { !table.has($0) }
        guard missing.isEmpty else {
            error(nil, "Missing required column\(missing.count > 1 ? "s" : ""): \(missing.joined(separator: ", ")).")
            return PlanImport(plan: nil, issues: issues)
        }

        // Version first: each version has its own parser, and an unknown one is rejected outright.
        let versions = Set((0..<table.rows.count).map { table.value("FormatVersion", row: $0) })
        guard versions.count == 1, let version = Int(versions.first!), supportedVersions.contains(version) else {
            error(nil, "Unsupported FormatVersion \(versions.sorted().joined(separator: ", ")). This app reads version 1.")
            return PlanImport(plan: nil, issues: issues)
        }

        // Workout-level fields must match on every row.
        func workoutField(_ column: String, required: Bool) -> String? {
            let values = (0..<table.rows.count).map { table.value(column, row: $0) }
            let distinct = Array(Set(values))
            if distinct.count > 1 { error(nil, "\(column) differs between rows (\(distinct.sorted().joined(separator: " / "))).") }
            let value = values.first ?? ""
            if required && value.isEmpty { error(nil, "\(column) is blank.") }
            return value.isEmpty ? nil : value
        }
        let planID = workoutField("PlanID", required: true) ?? ""
        let workoutName = workoutField("WorkoutName", required: true) ?? ""
        let workoutDate = workoutField("WorkoutDate", required: false)
        let gym = workoutField("Gym", required: false)
        let estText = workoutField("EstMinutes", required: false)
        let estMinutes = estText.flatMap { Int($0) }
        if estText != nil && estMinutes == nil { error(nil, "EstMinutes isn't a whole number.") }

        // Row by row: types and ranges.
        var rows: [PlanRow] = []
        for r in 0..<table.rows.count {
            let line = r + 1
            func v(_ c: String) -> String { table.value(c, row: r) }
            func int(_ c: String, required: Bool, min: Int = 0) -> Int? {
                let s = v(c)
                if s.isEmpty { if required { error(line, "\(c) is blank.") }; return nil }
                guard let n = Int(s), n >= min else { error(line, "\(c) must be a whole number of \(min) or more, not \"\(s)\"."); return nil }
                return n
            }
            func double(_ c: String) -> Double? {
                let s = v(c)
                if s.isEmpty { return nil }
                guard let d = Double(s), d >= 0, d.isFinite else { error(line, "\(c) must be a number of 0 or more, not \"\(s)\"."); return nil }
                return d
            }
            func choice<T: RawRepresentable & CaseIterable>(_ c: String, _ type: T.Type, required: Bool) -> T? where T.RawValue == String {
                let s = v(c)
                if s.isEmpty { if required { error(line, "\(c) is blank.") }; return nil }
                if let t = T(rawValue: s) { return t }
                if let t = T.allCases.first(where: { $0.rawValue.lowercased() == s.lowercased() }) { return t }
                error(line, "\(c) \"\(s)\" isn't one of \(T.allCases.map(\.rawValue).joined(separator: ", ")).")
                return nil
            }

            let block = int("Block", required: true, min: 1)
            let blockType = choice("BlockType", BlockType.self, required: true)
            let roundNo = int("RoundNo", required: true, min: 1)
            let order = int("Order", required: true, min: 1)
            let exercise = v("Exercise")
            if exercise.isEmpty { error(line, "Exercise is blank.") }
            let setType = choice("SetType", SetType.self, required: true)
            let setNo = int("SetNo", required: true, min: 1)
            var reps: RepRange?
            if !v("TargetReps").isEmpty {
                reps = RepRange(v("TargetReps"))
                if reps == nil { error(line, "TargetReps \"\(v("TargetReps"))\" should look like 10-12 or 8.") }
            }
            let rir = int("TargetRIR", required: false)
            if let rir, rir > 4 { error(line, "TargetRIR is 0 to 4 (4 means 4 or more), not \(rir).") }
            let weight = double("TargetWeightKg")
            let duration = double("TargetDurationS")
            // One cadence, or a range to stay in, 85-95 (James, 26 Dec).
            var cadence: RepRange?
            var exactCadence: Double?
            if v("TargetCadenceRpm").contains("-") {
                cadence = RepRange(v("TargetCadenceRpm"))
                if cadence == nil { error(line, "TargetCadenceRpm \"\(v("TargetCadenceRpm"))\" should look like 85-95 or 90.") }
            } else { exactCadence = double("TargetCadenceRpm") }
            let rest = int("RestS", required: false)
            let sideRest = int("SideRestS", required: false)
            let weightMode = choice("WeightMode", WeightMode.self, required: false)
            let sideMode = choice("SideMode", SideMode.self, required: false)
            if reps == nil && duration == nil { warn(line, "\(exercise) has no TargetReps or TargetDurationS.") }
            if weightMode == .bodyweight && weight != nil { warn(line, "\(exercise) is bodyweight but has a TargetWeightKg.") }

            guard let block, let blockType, let roundNo, let order, let setType, let setNo, !exercise.isEmpty else { continue }
            func text(_ c: String) -> String? { v(c).isEmpty ? nil : v(c) }
            rows.append(PlanRow(line: line, block: block, blockType: blockType, roundNo: roundNo, order: order,
                                exercise: exercise, exerciseID: v("ExerciseID").isEmpty ? nil : v("ExerciseID"),
                                weightMode: weightMode, sideMode: sideMode, setType: setType, setNo: setNo,
                                targetReps: reps, targetWeightKg: weight, targetDurationS: duration, targetRIR: rir,
                                restS: rest, cue: text("Cue"), progression: text("Progression"), planNote: text("PlanNote"),
                                sideRestS: sideRest, targetLevel: double("TargetLevel"), targetCadenceRpm: cadence.map { Double($0.min) } ?? exactCadence,
                                targetCadenceMaxRpm: cadence.flatMap { $0.max > $0.min ? Double($0.max) : nil }))
        }
        guard rows.count == table.rows.count else { return PlanImport(plan: nil, issues: issues) }

        checkStructure(rows, error: error, warn: warn)
        let linked = linkRampBlocks(rows)
        checkExerciseFields(rows, linked: linked, warn: warn)
        checkLibrary(rows, library: library, warn: warn)

        var plan = Plan(formatVersion: version, planID: planID, workoutName: workoutName, workoutDate: workoutDate,
                        estMinutes: estMinutes, rows: rows, linkedBlocks: linked)
        plan.gym = gym
        return PlanImport(plan: plan, issues: issues)
    }

    /// Paste tolerates surrounding Markdown code fences and text around them.
    public static func stripCodeFences(_ text: String) -> String {
        let lines = text.components(separatedBy: .newlines)
        guard let open = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("```") }) else { return text }
        let rest = lines[(open + 1)...]
        let close = rest.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("```") }) ?? lines.endIndex
        return lines[(open + 1)..<close].joined(separator: "\n")
    }

    // MARK: Structure (spec 14: row order is execution order)

    static func checkStructure(_ rows: [PlanRow], error: (Int?, String) -> Void, warn: (Int?, String) -> Void) {
        var seenBlocks = Set<Int>()
        var start = 0
        while start < rows.count {
            let block = rows[start].block
            var end = start
            while end + 1 < rows.count && rows[end + 1].block == block { end += 1 }
            let blockRows = Array(rows[start...end])
            if seenBlocks.contains(block) { error(rows[start].line, "Block \(block) appears again after other blocks; keep a block's rows together.") }
            if let last = seenBlocks.max(), block < last { error(rows[start].line, "Block \(block) comes after block \(last); blocks must run in order.") }
            seenBlocks.insert(block)
            checkBlock(blockRows, error: error, warn: warn)
            start = end + 1
        }
    }

    static func checkBlock(_ rows: [PlanRow], error: (Int?, String) -> Void, warn: (Int?, String) -> Void) {
        let block = rows[0].block
        let type = rows[0].blockType
        for row in rows where row.blockType != type {
            error(row.line, "Block \(block) mixes BlockType \(type.rawValue) and \(row.blockType.rawValue).")
            return
        }
        var setCounts: [String: Int] = [:]   // per exercise and SetType within the block's occurrence
        func checkSetNo(_ row: PlanRow) {
            let key = "\(row.exercise.lowercased())|\(row.setType.rawValue)"
            let expected = (setCounts[key] ?? 0) + 1
            setCounts[key] = expected
            if row.setNo != expected { warn(row.line, "SetNo \(row.setNo) for \(row.exercise) \(row.setType.rawValue) should be \(expected).") }
        }

        if type == .single {
            let names = Set(rows.map { $0.exercise.lowercased() })
            if names.count > 1 { error(rows[0].line, "Single block \(block) holds more than one exercise; use a superset or separate blocks.") }
            for row in rows where row.roundNo != 1 || row.order != 1 {
                error(row.line, "Single block \(block) rows must have RoundNo 1 and Order 1.")
            }
            rows.forEach(checkSetNo)
            return
        }

        // Superset or circuit: rounds in order, each listing every exercise in Order.
        var exercises: [String] = []
        var expectedRound = 1, expectedOrder = 1
        for row in rows {
            if row.roundNo == expectedRound + 1 && expectedOrder > 1 {
                if expectedOrder - 1 != exercises.count {
                    error(row.line, "Round \(expectedRound) of block \(block) lists \(expectedOrder - 1) of \(exercises.count) exercises.")
                }
                expectedRound += 1
                expectedOrder = 1
            }
            guard row.roundNo == expectedRound && row.order == expectedOrder else {
                error(row.line, "Block \(block) expected round \(expectedRound) order \(expectedOrder) here, found round \(row.roundNo) order \(row.order).")
                return
            }
            if expectedRound == 1 {
                exercises.append(row.exercise.lowercased())
            } else if row.order > exercises.count || exercises[row.order - 1] != row.exercise.lowercased() {
                error(row.line, "Round \(row.roundNo) of block \(block) has \(row.exercise) at Order \(row.order), which round 1 doesn't.")
            }
            checkSetNo(row)
            expectedOrder += 1
        }
        // Warm-ups stay on their own (James, 16 Dec). A warning, so the plan still opens and he can take it out.
        for group in Dictionary(grouping: rows, by: { $0.exercise.lowercased() }).values.sorted(by: { $0[0].line < $1[0].line })
        where group.allSatisfy({ $0.setType == .warmup || $0.setType == .mobility }) {
            warn(group[0].line, "\(group[0].exercise) is a warm-up in \(type.rawValue) block \(block); warm-ups go in their own single block.")
        }
        if Set(exercises).count < 2 { error(rows[0].line, "\(type.rawValue.capitalized) block \(block) needs two or more exercises.") }
        if expectedRound > 1 && expectedOrder - 1 != exercises.count {
            error(rows.last!.line, "Last round of block \(block) lists \(expectedOrder - 1) of \(exercises.count) exercises.")
        }
    }

    // MARK: Linking and exercise-level fields

    /// A ramp-only or warm-up-only single block links to the next block holding the same exercise.
    static func linkRampBlocks(_ rows: [PlanRow]) -> [Int: Int] {
        let blocks = Dictionary(grouping: rows, by: \.block)
        var links: [Int: Int] = [:]
        for (block, blockRows) in blocks where blockRows[0].blockType == .single
            && blockRows.allSatisfy({ $0.setType == .ramp || $0.setType == .warmup }) {
            let name = blockRows[0].exercise.lowercased()
            if let target = rows.first(where: { $0.block > block && $0.exercise.lowercased() == name })?.block {
                links[block] = target
            }
        }
        return links
    }

    /// First non-blank value wins within a linked occurrence; a different later value is a warning.
    static func checkExerciseFields(_ rows: [PlanRow], linked: [Int: Int], warn: (Int?, String) -> Void) {
        func occurrence(_ row: PlanRow) -> String { "\(linked[row.block] ?? row.block)|\(row.exercise.lowercased())" }
        var first: [String: [String: String]] = [:]
        for row in rows {
            let key = occurrence(row)
            let fields: [(String, String?)] = [("Cue", row.cue), ("Progression", row.progression), ("ExerciseID", row.exerciseID),
                                               ("WeightMode", row.weightMode?.rawValue), ("SideMode", row.sideMode?.rawValue)]
            for (name, value) in fields {
                guard let value else { continue }
                if let existing = first[key]?[name] {
                    if existing != value { warn(row.line, "\(name) for \(row.exercise) differs from its first row; the first (\"\(existing)\") is used.") }
                } else {
                    first[key, default: [:]][name] = value
                }
            }
        }
    }

    // MARK: Library and loads

    static func checkLibrary(_ rows: [PlanRow], library: ExerciseLibrary, warn: (Int?, String) -> Void) {
        guard !library.exercises.isEmpty else { return }
        var reported = Set<String>()
        var modes: [String: WeightMode] = [:]
        for row in rows {
            let name = row.exercise.lowercased()
            if let mode = row.weightMode, modes[name] == nil { modes[name] = mode }
            if library.match(row.exercise) == nil && !reported.contains(name) {
                reported.insert(name)
                warn(row.line, "\(row.exercise) isn't in your library: map it to an existing exercise or create it.")
            }
            guard let kg = row.targetWeightKg,
                  let equipment = library.equipment(for: row.exercise, weightMode: row.weightMode ?? modes[name]),
                  !equipment.isAvailable(kg) else { continue }
            let (lower, higher) = equipment.nearest(to: kg)
            let options = [lower, higher].compactMap { $0.map { format($0) } }.joined(separator: " or ")
            warn(row.line, "\(format(kg)) kg isn't available on \(equipment.name) for \(row.exercise); choose \(options).")
        }
    }

    public static func format(_ kg: Double) -> String {
        kg == kg.rounded() ? String(Int(kg)) : String(kg)
    }
}
