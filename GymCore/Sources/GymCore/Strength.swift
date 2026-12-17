import Foundation

/// Which muscles are relatively strong or weak compared with James's own average (James, 15 Dec: a strength map).
///
/// Each lift's best estimated one-rep max (Epley, sets of 12 or fewer, last 12 weeks) is divided by what a typical
/// lifter moves on it relative to their barbell bench press, which turns every lift into a "bench equivalent".
/// His average bench equivalent across lifts is 1.0; a muscle's score is the average over the lifts that train it
/// as a primary muscle. Rough by nature: machines differ between gyms, so it compares his muscles with each other,
/// not with other people.
public enum Strength {
    public struct Lift: Sendable, Equatable {
        public var exercise: String
        public var e1RM: Double
        /// e1RM over the lift's typical ratio to a bench press, over his average of those.
        public var relative: Double
    }

    public struct MuscleScore: Sendable, Equatable {
        public var muscle: Muscle
        /// 1.0 = his average; 1.2 = 20% stronger than his average.
        public var score: Double
        public var lifts: [Lift]
    }

    /// Typical one-rep max as a share of a barbell bench press, matched on words in the exercise's name, most
    /// specific first. Dumbbell lifts are per dumbbell, as the app logs them.
    static let ratios: [(words: [String], ratio: Double)] = [
        (["romanian"], 1.1), (["stiff"], 1.1), (["deadlift"], 1.5), (["hack squat"], 1.5), (["front squat"], 1.0),
        (["goblet"], 0.5), (["split squat"], 0.5), (["lunge"], 0.5), (["squat"], 1.25), (["leg press"], 2.2),
        (["hip thrust"], 1.4), (["glute bridge"], 1.2), (["leg extension"], 0.85), (["leg curl"], 0.7),
        (["hamstring curl"], 0.7), (["calf"], 1.3), (["abduct"], 1.0), (["adduct"], 1.0),
        (["incline", "dumbbell"], 0.33), (["dumbbell", "bench"], 0.38), (["dumbbell", "press", "chest"], 0.38),
        (["incline"], 0.85), (["decline"], 1.05), (["chest press"], 1.0), (["bench"], 1.0),
        (["reverse fly"], 0.3), (["rear delt"], 0.3), (["dumbbell", "fly"], 0.15),
        (["pec deck"], 0.6), (["fly"], 0.6), (["flye"], 0.6),
        (["dumbbell", "shoulder press"], 0.27), (["arnold"], 0.25), (["overhead press"], 0.65),
        (["military"], 0.65), (["shoulder press"], 0.7),
        (["lateral raise"], 0.11), (["front raise"], 0.12), (["face pull"], 0.4),
        (["shrug"], 1.3), (["upright row"], 0.5),
        (["dumbbell", "row"], 0.45), (["pulldown"], 0.85), (["pull down"], 0.85), (["row"], 0.85), (["pullover"], 0.5),
        (["preacher"], 0.4), (["hammer"], 0.2), (["dumbbell", "curl"], 0.2), (["cable", "curl"], 0.4), (["curl"], 0.45),
        (["skull"], 0.4), (["french"], 0.4), (["overhead", "extension"], 0.35), (["pushdown"], 0.45), (["push-down"], 0.45),
        (["kickback"], 0.1), (["dip"], 0.9), (["crunch"], 0.6), (["ab "], 0.6), (["back extension"], 0.6),
    ]

    static func ratio(for name: String) -> Double? {
        let n = " " + name.lowercased() + " "
        return ratios.first { r in r.words.allSatisfy { n.contains($0) } }?.ratio
    }

    /// Epley, from sets of 1 to 12 reps.
    static func e1RM(kg: Double, reps: Int) -> Double? {
        guard kg > 0, (1...12).contains(reps) else { return nil }
        return kg * (1 + Double(reps) / 30)
    }

    public static func compute(_ workouts: [WorkoutRecord], library: ExerciseLibrary, now: Date = .now, weeks: Int = 12) -> [MuscleScore] {
        let since = now.addingTimeInterval(-Double(weeks) * 7 * 86400)
        var best: [String: (name: String, e1RM: Double)] = [:]
        for w in workouts where w.status == .completed && (w.startedAt ?? .distantPast) >= since {
            for e in w.blocks.flatMap(\.exercises) {
                let mode = e.weightMode ?? library.match(e.exercise)?.weightMode
                if mode == .bodyweight || mode == .assisted || mode == .bodyweightPlus { continue }
                for s in e.sets where s.status == .completed && s.kind == .working {
                    guard let kg = s.weightKg, let reps = s.reps, let v = e1RM(kg: kg, reps: reps) else { continue }
                    let k = e.exercise.lowercased()
                    if v > best[k]?.e1RM ?? 0 { best[k] = (e.exercise, v) }
                }
            }
        }
        // Each lift in bench equivalents, then relative to his average.
        var equivalents: [(name: String, e1RM: Double, eq: Double)] = []
        for (_, b) in best { if let r = ratio(for: b.name) { equivalents.append((b.name, b.e1RM, b.e1RM / r)) } }
        guard equivalents.count >= 3 else { return [] }
        let sorted = equivalents.map(\.eq).sorted()
        let average = sorted[sorted.count / 2]   // the median, so one odd machine doesn't move everything
        var perMuscle: [Muscle: [Lift]] = [:]
        for e in equivalents {
            guard let ref = library.match(e.name) else { continue }
            let lift = Lift(exercise: e.name, e1RM: e.e1RM, relative: e.eq / average)
            for m in ref.primaryMuscles { perMuscle[m, default: []].append(lift) }
        }
        return perMuscle.map { m, lifts in
            MuscleScore(muscle: m, score: lifts.map(\.relative).reduce(0, +) / Double(lifts.count),
                        lifts: lifts.sorted { $0.relative > $1.relative })
        }
        .sorted { $0.score > $1.score }
    }
}
