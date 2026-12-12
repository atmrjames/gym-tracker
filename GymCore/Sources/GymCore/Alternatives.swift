/// Exercises to swap in for another mid-workout (James, 12 Dec): the ones that work the same muscles.
extension ExerciseLibrary {
    /// Best first: shared primary muscles count most, then shared secondary ones, then the same way of measuring
    /// (reps and weight, time…); preferred exercises before occasional, low-priority last. Avoided exercises
    /// and ones with no primary muscle in common are left out.
    public func alternatives(to name: String, limit: Int = 8) -> [ExerciseRef] {
        guard let base = match(name) else { return [] }
        let primary = Set(base.primaryMuscles)
        let secondary = Set(base.secondaryMuscles)
        guard !primary.isEmpty else { return [] }
        func rank(_ p: ExercisePreference?) -> Int {
            switch p { case .preferred: 0; case .occasional, nil: 1; case .low: 2; case .avoid: 3 }
        }
        let scored: [(ref: ExerciseRef, score: Int)] = exercises.compactMap { e in
            guard e.name != base.name, e.preference != .avoid else { return nil }
            let shared = primary.intersection(e.primaryMuscles).count
            guard shared > 0 else { return nil }
            let score = shared * 4
                + secondary.intersection(e.secondaryMuscles + e.primaryMuscles).count
                + primary.intersection(e.secondaryMuscles).count
                + (e.measurement == base.measurement ? 2 : 0)
            return (e, score)
        }
        return scored.sorted {
            if $0.score != $1.score { return $0.score > $1.score }
            let a = rank($0.ref.preference), b = rank($1.ref.preference)
            if a != b { return a < b }
            return $0.ref.name < $1.ref.name
        }
        .prefix(limit).map(\.ref)
    }
}
