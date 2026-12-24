import Foundation
import GymCore
import GymStore

extension Workout {
    var exerciseNames: [String] {
        var seen = Set<String>()
        return orderedBlocks.flatMap(\.orderedExercises).map(\.exerciseName).filter { seen.insert($0).inserted }
    }

    var completedSets: [WorkoutSet] {
        orderedBlocks.flatMap(\.orderedExercises).flatMap(\.orderedSets).filter { $0.statusRaw == SetStatus.completed.rawValue }
    }

    /// FitBod history has no names, so show what was trained.
    var title: String {
        if sourceRaw != WorkoutSource.fitbod.rawValue && !name.isEmpty { return name }
        return exerciseNames.prefix(3).joined(separator: ", ")
    }

    var displayDate: Date? { startedAt }
}

extension WorkoutSet {
    var kind: SetType { SetType(rawValue: kindRaw) ?? .working }

    /// "W  10 × 45 kg", "5:00", "3.2 km in 25:00".
    /// One dumbbell's weight, one in each hand (James, 18 Dec: say so, 15 kg per hand is 30 kg).
    var perHand: Bool {
        (workoutExercise?.weightModeRaw ?? workoutExercise?.exercise?.weightModeRaw) == WeightMode.perSide.rawValue
    }

    var summary: String {
        let hand = perHand ? " per hand" : ""
        var parts: [String] = []
        if let reps, let right = repsRight {   // logged side by side
            let kg = weightKg.map { " × " + Fmt.kg($0) } ?? ""
            let kgRight = (weightKgRight ?? weightKg).map { " × " + Fmt.kg($0) } ?? ""
            parts.append(weightKgRight == nil || weightKgRight == weightKg ? "L \(reps) R \(right)\(kg)" : "L \(reps)\(kg) R \(right)\(kgRight)")
        } else if let reps { parts.append(weightKg.map { "\(reps) × \(Fmt.kg($0))\(hand)" } ?? "\(reps) reps") }
        else if let weightKg { parts.append(Fmt.kg(weightKg) + hand) }
        if let distanceM, distanceM > 0 { parts.append(Fmt.km(distanceM)) }
        if let durationS, durationS > 0 { parts.append(Fmt.duration(durationS)) }
        if let resistanceLevel { parts.append("level \(PlanParser.format(resistanceLevel))") }
        if let cadenceRpm { parts.append("\(Int(cadenceRpm.rounded())) rpm") }
        if parts.isEmpty, let min = targetRepsMin {
            parts.append("target \(min == (targetRepsMax ?? min) ? "\(min)" : "\(min)-\(targetRepsMax!)")"
                         + (targetWeightKg.map { " × \(Fmt.kg($0))" } ?? ""))
        }
        return parts.joined(separator: " · ")
    }

    var marker: String {
        switch kind {
        case .warmup: "W"
        case .ramp: "R"
        case .mobility: "M"
        case .working: ""
        }
    }
}

enum Fmt {
    static func kg(_ v: Double) -> String { (v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v)) + " kg" }
    static func km(_ m: Double) -> String { String(format: "%.2f km", m / 1000) }
    static func duration(_ s: Double) -> String {
        let t = Int(s.rounded())
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
    }
    /// Workout length: "43 min", "1 h 05 min".
    static func minutes(_ s: Double) -> String {
        let m = Int((s / 60).rounded())
        return m >= 60 ? String(format: "%d h %02d min", m / 60, m % 60) : "\(m) min"
    }
    static func muscles(_ raw: [String]) -> String {
        raw.compactMap { Muscle(rawValue: $0)?.displayName }.joined(separator: ", ")
    }
}

extension Date.FormatStyle {
    /// Adds the year to a date from another year (James, 12 Dec), leaving this year's dates short.
    func withYear(unlessThisYear date: Date) -> Date.FormatStyle {
        Calendar.current.isDate(date, equalTo: .now, toGranularity: .year) ? self : year()
    }
}
