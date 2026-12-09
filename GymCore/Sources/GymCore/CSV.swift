import Foundation

/// RFC 4180 CSV: quoted fields may hold commas, quotes ("") and line breaks. Accepts LF or CRLF and a leading BOM.
public enum CSV {
    public static func parse(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        var chars = Array(text.unicodeScalars)
        if chars.first == "\u{FEFF}" { chars.removeFirst() }
        var i = 0
        func endField() { row.append(field); field = "" }
        func endRow() { endField(); rows.append(row); row = [] }
        while i < chars.count {
            let c = chars[i]
            if inQuotes {
                if c == "\"" {
                    if i + 1 < chars.count, chars[i + 1] == "\"" { field.unicodeScalars.append("\""); i += 1 }
                    else { inQuotes = false }
                } else {
                    field.unicodeScalars.append(c)
                }
            } else {
                switch c {
                case "\"": inQuotes = true
                case ",": endField()
                case "\r":
                    if i + 1 < chars.count, chars[i + 1] == "\n" { i += 1 }
                    endRow()
                case "\n": endRow()
                default: field.unicodeScalars.append(c)
                }
            }
            i += 1
        }
        if !field.isEmpty || !row.isEmpty { endRow() }
        // Drop wholly blank lines.
        return rows.filter { !($0.count == 1 && $0[0].trimmingCharacters(in: .whitespaces).isEmpty) }
    }

    /// Quotes a field only when it needs it.
    public static func escape(_ field: String) -> String {
        guard field.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) else { return field }
        return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    public static func write(_ rows: [[String]], lineEnding: String = "\n", trailingNewline: Bool = true) -> String {
        let body = rows.map { $0.map(escape).joined(separator: ",") }.joined(separator: lineEnding)
        return trailingNewline ? body + lineEnding : body
    }
}

/// A CSV with a header row, read by column name.
public struct CSVTable: Sendable {
    public let header: [String]
    public let rows: [[String]]
    private let index: [String: Int]

    public init(text: String) {
        let all = CSV.parse(text)
        header = (all.first ?? []).map { $0.trimmingCharacters(in: .whitespaces) }
        rows = Array(all.dropFirst())
        var index: [String: Int] = [:]
        for (i, name) in header.enumerated() where index[name] == nil { index[name] = i }
        self.index = index
    }

    public func has(_ column: String) -> Bool { index[column] != nil }

    /// Trimmed value, or "" when the column or cell is missing.
    public func value(_ column: String, row: Int) -> String {
        guard let c = index[column], c < rows[row].count else { return "" }
        return rows[row][c].trimmingCharacters(in: .whitespaces)
    }
}

/// Which of the app's CSV files a text is, from its header, so a wrong pick gets a helpful message.
public enum CSVKind: String, Sendable {
    case fitbodExport, library, plan, richText, unknown

    public static func detect(_ text: String) -> CSVKind {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("{\\rtf") { return .richText }
        let header = Set(CSVTable(text: PlanParser.stripCodeFences(text)).header)
        if header.isSuperset(of: ["Date", "Exercise", "multiplier"]) { return .fitbodExport }
        if header.isSuperset(of: ["FormatVersion", "PlanID"]) { return .plan }
        if header.isSuperset(of: ["FormatVersion", "Exercise"]) { return .library }
        return .unknown
    }

    public var fileDescription: String {
        switch self {
        case .fitbodExport: "a FitBod export (WorkoutExport.csv)"
        case .library: "an exercise library file"
        case .plan: "a workout plan"
        case .richText: "rich text (saved from TextEdit or Notes), not plain CSV"
        case .unknown: "not one of the app's CSV files"
        }
    }
}
