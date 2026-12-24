import Foundation

/// GymApp_Library_v1.csv: one row per exercise. The app writes it with what it knows; the AI fills in muscles,
/// preference and precautions once; the app reads it back (spec sections 5, 11 and 14).
/// Lists (aliases, muscles) are separated by semicolons. A blank cell leaves that field unchanged on import.
public enum LibraryCSV {
    public static let formatVersion = 1
    public static let columns = ["FormatVersion", "Exercise", "Aliases", "Equipment", "Measurement", "WeightMode",
                                 "SideMode", "PrimaryMuscles", "SecondaryMuscles", "TertiaryMuscles", "Preference", "DefaultRestS",
                                 "Precautions", "Notes", "Link"]
    /// Written for the AI's context only; ignored on import.
    public static let infoColumns = ["TimesLogged", "LastLogged"]

    public struct Usage: Sendable {
        public var sets: Int
        public var last: String
        public init(sets: Int, last: String) { self.sets = sets; self.last = last }
    }

    public static func write(_ library: ExerciseLibrary, usage: [String: Usage] = [:]) -> String {
        func list(_ m: [Muscle]) -> String { m.map(\.displayName).joined(separator: "; ") }
        let sorted = library.exercises.sorted {
            let a = usage[$0.name]?.sets ?? 0, b = usage[$1.name]?.sets ?? 0
            return a != b ? a > b : $0.name < $1.name
        }
        let body = sorted.map { e -> [String] in
            ["\(formatVersion)", e.name, e.aliases.joined(separator: "; "), e.equipmentNames.joined(separator: "; "), e.measurement.rawValue,
             e.weightMode?.rawValue ?? "", e.sideMode?.rawValue ?? "", list(e.primaryMuscles), list(e.secondaryMuscles), list(e.tertiaryMuscles),
             e.preference?.rawValue ?? "", e.defaultRestS.map(String.init) ?? "", e.precautions ?? "", e.notes ?? "",
             e.link ?? "", usage[e.name].map { "\($0.sets)" } ?? "0", usage[e.name]?.last ?? ""]
        }
        return CSV.write([columns + infoColumns] + body)
    }

    public struct Import: Sendable {
        public var library: ExerciseLibrary
        public var added: [String]
        public var updated: [String]
        /// Exercises absorbed into another because the file lists them as its alias: "Machine Leg Press → Leg Press".
        public var merged: [String]
        public var issues: [ImportIssue]
        public var errors: [ImportIssue] { issues.filter { $0.severity == .error } }
    }

    /// Merges the file into `base`. Rows with errors are skipped; everything else applies.
    public static func parse(_ text: String, into base: ExerciseLibrary) -> Import {
        var library = base
        var added: [String] = [], updated: [String] = [], merged: [String] = [], issues: [ImportIssue] = []
        func error(_ line: Int?, _ m: String) { issues.append(ImportIssue(severity: .error, line: line, message: m)) }
        func warn(_ line: Int?, _ m: String) { issues.append(ImportIssue(severity: .warning, line: line, message: m)) }

        let table = CSVTable(text: PlanParser.stripCodeFences(text))
        guard table.has("FormatVersion"), table.has("Exercise") else {
            error(nil, "Missing required columns FormatVersion and Exercise.")
            return Import(library: library, added: [], updated: [], merged: [], issues: issues)
        }
        var seen: Set<String> = []
        for r in table.rows.indices {
            let line = r + 1
            func v(_ c: String) -> String { table.value(c, row: r) }
            guard v("FormatVersion") == "\(formatVersion)" else { error(line, "Unsupported FormatVersion \(v("FormatVersion"))."); continue }
            let name = v("Exercise")
            guard !name.isEmpty else { error(line, "Exercise is blank."); continue }
            guard seen.insert(ExerciseLibrary.key(name)).inserted else { error(line, "\(name) appears twice."); continue }

            var rowErrors = false
            func parseEnum<T: RawRepresentable>(_ column: String, _ type: T.Type) -> T? where T.RawValue == String {
                let text = v(column)
                guard !text.isEmpty else { return nil }
                if let value = T(rawValue: text) ?? T(rawValue: text.prefix(1).lowercased() + text.dropFirst()) { return value }
                error(line, "\(column) '\(text)' isn't recognised."); rowErrors = true; return nil
            }
            func muscles(_ column: String) -> [Muscle]? {
                let parts = v(column).split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                guard !parts.isEmpty else { return nil }
                var out: [Muscle] = []
                for p in parts {
                    if let m = Muscle(text: p) { if !out.contains(m) { out.append(m) } }
                    else { warn(line, "\(name): muscle '\(p)' isn't in the list, so it was left out.") }
                }
                return out
            }
            let measurement = parseEnum("Measurement", Measurement.self)
            let weightMode = parseEnum("WeightMode", WeightMode.self)
            let sideMode = parseEnum("SideMode", SideMode.self)
            let preference = parseEnum("Preference", ExercisePreference.self)
            var rest: Int?
            if !v("DefaultRestS").isEmpty {
                if let s = Int(v("DefaultRestS")), s >= 0 { rest = s } else { error(line, "DefaultRestS '\(v("DefaultRestS"))' isn't whole seconds."); rowErrors = true }
            }
            if rowErrors { continue }

            let existing = library.match(name)
            var e = existing ?? ExerciseRef(name: name)
            if existing != nil, existing!.name != name {
                warn(line, "\(name) matched \(existing!.name) by alias; updated that exercise.")
            }
            let aliases = v("Aliases").split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            let fileNames = Set(table.rows.indices.map { ExerciseLibrary.key(table.value("Exercise", row: $0)) })
            var absorbed: [String] = []
            for a in aliases where !e.aliases.contains(where: { ExerciseLibrary.key($0) == ExerciseLibrary.key(a) }) && ExerciseLibrary.key(a) != ExerciseLibrary.key(e.name) {
                if let other = library.match(a), ExerciseLibrary.key(other.name) != ExerciseLibrary.key(e.name) {
                    // An alias naming another exercise merges it in, unless the file also keeps that one as its own row.
                    if fileNames.contains(ExerciseLibrary.key(other.name)) {
                        warn(line, "Alias '\(a)' is also listed as its own exercise; left out.")
                    } else {
                        for n in [other.name] + other.aliases where !e.aliases.contains(n) { e.aliases.append(n) }
                        absorbed.append(other.name)
                        merged.append("\(other.name) → \(e.name)")
                    }
                } else {
                    e.aliases.append(a)
                }
            }
            for name in absorbed { library.remove(named: name) }
            let equipment = v("Equipment").split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && !["bodyweight", "none"].contains($0.lowercased()) }
            if !v("Equipment").isEmpty {
                e.equipmentNames = equipment.map { Equipment.named($0)?.name ?? $0 }
                for item in equipment where Equipment.named(item) == nil {
                    warn(line, "\(name): equipment '\(item)' isn't in your gym; kept as written.")
                }
                // The piece that carries the load is the one checked against plan weights.
                e.equipment = equipment.compactMap { Equipment.named($0) }.first { !$0.availableKg.isEmpty }
            }
            if let measurement { e.measurement = measurement }
            if let weightMode { e.weightMode = weightMode; e.needsConfirmation = false }
            if let sideMode { e.sideMode = sideMode }
            if let m = muscles("PrimaryMuscles") { e.primaryMuscles = m }
            if let m = muscles("SecondaryMuscles") { e.secondaryMuscles = m }
            if let m = muscles("TertiaryMuscles") { e.tertiaryMuscles = m }
            if let preference { e.preference = preference }
            if let rest { e.defaultRestS = rest }
            for (column, path) in [("Precautions", \ExerciseRef.precautions), ("Notes", \.notes), ("Link", \.link)] where !v(column).isEmpty {
                e[keyPath: path] = v(column)
            }
            if e.primaryMuscles.isEmpty && e.measurement != .durationDistance && e.measurement != .duration {
                warn(line, "\(name) has no primary muscles.")
            }
            library.upsert(e, matching: existing?.name ?? name)
            if existing == nil { added.append(name) } else if existing != e { updated.append(e.name) }
        }
        return Import(library: library, added: added, updated: updated, merged: merged, issues: issues)
    }
}

public extension LibraryCSV {
    /// Sets logged and last date per exercise, from FitBod history.
    static func usage(fromFitBod rows: [FitBodRow]) -> [String: Usage] {
        var out: [String: Usage] = [:]
        for r in rows {
            let day = String(r.date.prefix(10))
            var u = out[r.exercise] ?? Usage(sets: 0, last: day)
            u.sets += 1
            if day > u.last { u.last = day }
            out[r.exercise] = u
        }
        return out
    }
}
