import Foundation

/// Search that knows common alternative names (James, 15 Dec: "machine bench press could just be bench press, or
/// chest press"). Names and the query are put into a common form, each group of equivalent phrases becoming one
/// token, then every word of the query must appear in the name or one of its aliases.
public enum ExerciseSearch {
    /// Equivalent phrases, each group searched as one.
    static let groups: [[String]] = [
        ["bench press", "chest press"],
        ["overhead press", "shoulder press", "military press", "ohp"],
        ["lat pulldown", "pulldown", "pull down"],
        ["romanian deadlift", "rdl", "stiff leg deadlift"],
        ["leg curl", "hamstring curl"],
        ["leg extension", "quad extension"],
        ["pec deck", "chest fly", "chest flye", "fly", "flye", "butterfly"],
        ["rear delt fly", "reverse fly", "reverse pec deck", "rear delt"],
        ["pushdown", "push down", "tricep pushdown", "triceps pushdown"],
        ["bicep curl", "biceps curl", "curl"],
        ["pull up", "pullup", "chin up", "chinup"],
        ["split squat", "lunge"],
        ["hip thrust", "glute bridge"],
        ["calf raise", "calf raises", "calves"],
        ["crunch", "sit up", "situp", "ab crunch"],
        ["hip abduction", "abductor", "abduction"],
        ["hip adduction", "adductor", "adduction"],
        ["back extension", "hyperextension"],
        ["farmers walk", "farmer walk", "farmers carry", "farmer carry"],
        ["stationary bike", "exercise bike", "bike", "cycling"],
        ["rowing machine", "rower", "erg"],
        ["dumbbell", "db"],
        ["barbell", "bb"],
        ["kettlebell", "kb"],
        ["triceps", "tricep"],
        ["biceps", "bicep"],
    ]

    /// Longest phrases first, so "rear delt fly" wins over "fly".
    private static let phrases: [(phrase: [String], token: String)] = groups.enumerated()
        .flatMap { i, g in g.map { (phrase: $0.split(separator: " ").map(String.init), token: "§\(i)") } }
        .sorted { $0.phrase.count > $1.phrase.count }

    /// Lower case words with each known phrase replaced by its group's token.
    static func normalise(_ text: String, grouping: Bool = true) -> [String] {
        let cleaned = text.lowercased().replacingOccurrences(of: "'", with: "")
            .map { $0.isLetter || $0.isNumber ? $0 : " " }
        var words = String(cleaned).split(separator: " ").map(String.init)
        var out: [String] = []
        while !words.isEmpty {
            if grouping, let hit = phrases.first(where: { words.starts(with: $0.phrase) }) {
                out.append(hit.token)
                words.removeFirst(hit.phrase.count)
            } else {
                out.append(words.removeFirst())
            }
        }
        return out
    }

    /// Whether the query finds this exercise: each query word starts a word of its name or an alias (a group
    /// token must match exactly).
    public static func matches(_ query: String, name: String, aliases: [String] = []) -> Bool {
        let grouped = normalise(query), plain = normalise(query, grouping: false)
        guard !plain.isEmpty else { return true }
        func found(_ q: [String], in words: [String]) -> Bool {
            q.allSatisfy { w in words.contains { $0 == w || (!w.hasPrefix("§") && !$0.hasPrefix("§") && $0.hasPrefix(w)) } }
        }
        // By alternative names ("chest press" finds Machine Bench Press), word for word ("curl" finds Leg Curl),
        // or part-typed against any alternative wording ("chest p" finds it too: James, 17 Dec).
        return ([name] + aliases).contains { candidate in
            found(grouped, in: normalise(candidate)) || found(plain, in: normalise(candidate, grouping: false))
                || variants(candidate).contains { found(plain, in: $0) }
        }
    }

    /// The name written every way its known phrases can be said: "Machine Bench Press" is also
    /// "machine chest press". At most 64 variants.
    static func variants(_ name: String) -> [[String]] {
        var out: [[String]] = [[]]
        for token in normalise(name) {
            let options: [[String]]
            if token.hasPrefix("§"), let i = Int(token.dropFirst()) {
                options = groups[i].map { $0.split(separator: " ").map(String.init) }
            } else {
                options = [[token]]
            }
            out = out.flatMap { v in options.map { v + $0 } }
            if out.count > 64 { out = Array(out.prefix(64)) }
        }
        return out
    }
}
