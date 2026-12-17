import Foundation

/// Muscles trained less than usual lately (James, 14 Dec: a neglect map, the last 14 days against the 8-week
/// average, with suggestions in the app and for Claude). Load counts as in Recovery: working sets, primary 1,
/// secondary 0.5, tertiary 0.25.
public enum Neglect {
    public struct Entry: Sendable, Equatable {
        public var muscle: Muscle
        /// Load in the last 14 days, and the average per 14 days over the 8 weeks before.
        public var recent: Double
        public var usual: Double
        /// recent / usual: 1 is as usual, 0.3 is well under.
        public var ratio: Double
        public var exercises: [String]
    }

    public static func compute(_ workouts: [WorkoutRecord], library: ExerciseLibrary, now: Date = .now) -> [Entry] {
        let day = 86400.0
        let recentFrom = now.addingTimeInterval(-14 * day), usualFrom = recentFrom.addingTimeInterval(-56 * day)
        let hits = Recovery.hits(workouts, library: library, from: usualFrom, to: now)
        var recent: [Muscle: Double] = [:], usual: [Muscle: Double] = [:], used: [Muscle: [String: Double]] = [:]
        for h in hits {
            for (m, l) in h.load {
                if h.date > recentFrom { recent[m, default: 0] += l } else { usual[m, default: 0] += l / 4 }
                for (name, v) in h.exercises[m] ?? [:] { used[m, default: [:]][name, default: 0] += v }
            }
        }
        return Muscle.allCases.compactMap { m in
            guard let u = usual[m], u >= 2 else { return nil }   // too little history to say
            let r = recent[m] ?? 0
            return Entry(muscle: m, recent: r, usual: u, ratio: r / u,
                         exercises: (used[m] ?? [:]).sorted { $0.value > $1.value }.prefix(3).map(\.key))
        }
        .sorted { $0.ratio < $1.ratio }
    }

    /// For the context pack: the muscles at under 60% of their usual load.
    public static func lines(_ entries: [Entry]) -> [String] {
        entries.filter { $0.ratio < 0.6 }.map { e in
            "- \(e.muscle.displayName): \(Int(e.recent.rounded())) sets' worth in 14 days, usually \(Int(e.usual.rounded()))"
                + (e.exercises.isEmpty ? "" : " (usually from " + e.exercises.joined(separator: ", ") + ")") + "."
        }
    }
}
