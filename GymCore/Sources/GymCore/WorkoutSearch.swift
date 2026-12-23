import Foundation

/// Finds past workouts by name, by an exercise in them, by when they were, or by a mix: "lat pulldown december",
/// "14 dec", "push monday". Words of small talk that Siri passes on ("my workouts with …") are ignored.
public enum WorkoutSearch {
    static let months = ["january", "february", "march", "april", "may", "june", "july", "august", "september",
                         "october", "november", "december"]
    static let weekdays = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
    private static let filler: Set<String> = ["my", "the", "a", "all", "workout", "workouts", "session", "sessions", "with",
                                              "from", "in", "on", "of", "for", "where", "when", "i", "did", "and"]

    public struct Query: Equatable, Sendable {
        /// What's left once the date is taken out: matched against the name and exercises.
        public var text = ""
        public var day: Int?
        public var month: Int?
        public var year: Int?
        public var weekday: Int?

        public init(_ raw: String) {
            let words = raw.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
            // A month or weekday in full or cut short after three letters ("dec", "decem").
            func place(_ w: String, in names: [String]) -> Int? {
                w.count >= 3 ? names.firstIndex { $0.hasPrefix(w) }.map { $0 + 1 } : nil
            }
            let hasMonth = words.contains { place($0, in: months) != nil }
            var rest: [String] = []
            for w in words {
                if month == nil, let m = place(w, in: months) { month = m; continue }
                if weekday == nil, let d = place(w, in: weekdays) { weekday = d; continue }
                if w.count == 4, let y = Int(w), (2000...2100).contains(y) { year = y; continue }
                // A number is only a day beside a month: "14 december", "december 14th".
                let digits = ["st", "nd", "rd", "th"].contains(String(w.suffix(2))) ? String(w.dropLast(2)) : w
                if hasMonth, day == nil, let d = Int(digits), (1...31).contains(d) { day = d; continue }
                if !filler.contains(w) { rest.append(w) }
            }
            text = rest.joined(separator: " ")
        }
    }

    static func onDate(_ q: Query, _ date: Date?, calendar: Calendar) -> Bool {
        guard q.day != nil || q.month != nil || q.year != nil || q.weekday != nil else { return true }
        guard let date else { return false }
        let c = calendar.dateComponents([.year, .month, .day, .weekday], from: date)
        return (q.day ?? c.day) == c.day && (q.month ?? c.month) == c.month && (q.year ?? c.year) == c.year
            && (q.weekday ?? c.weekday) == c.weekday
    }

    /// The items that match, in the order given. Each distinct name is looked at once: years of workouts share a
    /// few hundred exercises.
    public static func find<T>(_ raw: String, in items: [T], calendar: Calendar, name: (T) -> String,
                               exercises: (T) -> [String], date: (T) -> Date?) -> [T] {
        let q = Query(raw)
        var known: [String: Bool] = [:]
        func hit(_ candidate: String) -> Bool {
            if let k = known[candidate] { return k }
            let m = ExerciseSearch.matches(q.text, name: candidate)
            known[candidate] = m
            return m
        }
        return items.filter { item in
            onDate(q, date(item), calendar: calendar)
                && (q.text.isEmpty || hit(name(item)) || exercises(item).contains(where: hit))
        }
    }
}

public extension ExerciseSearch {
    /// The matches with the closest first: the exact name, then an exact other name, then names starting with the
    /// query, then the rest, each in the order given (most used first, say).
    static func ranked<T>(_ query: String, _ items: [T], name: (T) -> String, aliases: (T) -> [String]) -> [T] {
        let q = normalise(query, grouping: false)
        guard !q.isEmpty else { return items }
        func rank(_ item: T) -> Int? {
            guard matches(query, name: name(item), aliases: aliases(item)) else { return nil }
            let n = normalise(name(item), grouping: false)
            if n == q { return 0 }
            if aliases(item).contains(where: { normalise($0, grouping: false) == q }) { return 1 }
            return n.starts(with: q) ? 2 : 3
        }
        return items.enumerated().compactMap { i, item in rank(item).map { (rank: $0, i: i, item: item) } }
            .sorted { ($0.rank, $0.i) < ($1.rank, $1.i) }.map(\.item)
    }
}
