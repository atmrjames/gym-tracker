import Foundation

/// A piece of equipment and the loads it really offers (never snapped silently).
public struct Equipment: Equatable, Sendable {
    public var name: String
    public var availableKg: [Double]
    public var perSide: Bool

    public init(name: String, availableKg: [Double], perSide: Bool) {
        self.name = name
        self.availableKg = availableKg.sorted()
        self.perSide = perSide
    }

    public func isAvailable(_ kg: Double) -> Bool { availableKg.contains { abs($0 - kg) < 0.001 } }

    /// Nearest available loads below and above, for the import preview to offer.
    public func nearest(to kg: Double) -> (lower: Double?, higher: Double?) {
        (availableKg.last { $0 < kg }, availableKg.first { $0 > kg })
    }

    /// James's gym (spec round 2): selectorised stack, dumbbells per side, kettlebells.
    public static let stack = Equipment(
        name: "Selectorised stack",
        availableKg: Array(stride(from: 5.0, through: 35, by: 5)) + Array(stride(from: 45.0, through: 125, by: 10))
            + Array(stride(from: 140.0, through: 200, by: 15)),
        perSide: false)
    public static let dumbbells = Equipment(
        name: "Dumbbells", availableKg: Array(stride(from: 1.0, through: 10, by: 1)) + [12.5, 15], perSide: true)
    public static let kettlebells = Equipment(name: "Kettlebells", availableKg: [8], perSide: false)
}

public struct ExerciseRef: Equatable, Sendable {
    public var name: String
    public var aliases: [String]
    public var equipment: Equipment?
    public var measurement: Measurement
    public var weightMode: WeightMode?
    /// Set when the weight mode was guessed from FitBod's multiplier and needs a once-only confirmation.
    public var needsConfirmation: Bool

    public init(name: String, aliases: [String] = [], equipment: Equipment? = nil, measurement: Measurement = .repsWeight,
                weightMode: WeightMode? = nil, needsConfirmation: Bool = false) {
        self.name = name
        self.aliases = aliases
        self.equipment = equipment
        self.measurement = measurement
        self.weightMode = weightMode
        self.needsConfirmation = needsConfirmation
    }
}

/// The app's exercise library as the importer sees it.
public struct ExerciseLibrary: Sendable {
    public private(set) var exercises: [ExerciseRef]
    private var lookup: [String: Int] = [:]

    public init(_ exercises: [ExerciseRef] = []) {
        self.exercises = []
        for e in exercises { add(e) }
    }

    public mutating func add(_ exercise: ExerciseRef) {
        exercises.append(exercise)
        for name in [exercise.name] + exercise.aliases {
            let key = Self.key(name)
            if lookup[key] == nil { lookup[key] = exercises.count - 1 }
        }
    }

    /// Matched by name, then alias; case and spacing don't matter.
    public func match(_ name: String) -> ExerciseRef? { lookup[Self.key(name)].map { exercises[$0] } }
    public func entry(_ name: String) -> ExerciseRef? { match(name) }

    /// Seed library from FitBod history: one exercise per FitBod name, measurement from what was recorded,
    /// weight mode suggested once from the multiplier (spec section 14) and flagged for confirmation.
    public static func seed(fromFitBod rows: [FitBodRow]) -> ExerciseLibrary {
        let byName = Dictionary(grouping: rows, by: \.exercise)
        let entries = byName.keys.sorted().map { name -> ExerciseRef in
            let rs = byName[name]!
            let measurement: Measurement
            if rs.contains(where: { $0.distanceM > 0 }) { measurement = .durationDistance }
            else if rs.contains(where: { $0.durationS > 0 }) && rs.allSatisfy({ $0.reps == 0 }) { measurement = .duration }
            else if rs.allSatisfy({ $0.weightKg == 0 }) { measurement = .repsOnly }
            else { measurement = .repsWeight }
            let multipliers = Set(rs.map(\.multiplier))
            let mode: WeightMode?
            if multipliers.isSubset(of: [2, 4]) { mode = .perSide }
            else if measurement == .repsOnly { mode = .bodyweight }
            else if multipliers == [1] && measurement == .repsWeight { mode = .stack }
            else { mode = nil }
            return ExerciseRef(name: name, aliases: seedAliases[name] ?? [], measurement: measurement, weightMode: mode,
                               needsConfirmation: measurement == .repsWeight)
        }
        return ExerciseLibrary(entries)
    }

    /// Equipment to check loads against: the exercise's own, else implied by the weight mode.
    public func equipment(for name: String, weightMode: WeightMode?) -> Equipment? {
        if let own = match(name)?.equipment { return own }
        switch weightMode {
        case .stack: return .stack
        case .perSide: return .dumbbells
        default: return nil
        }
    }

    static func key(_ name: String) -> String {
        name.lowercased().split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// Known FitBod-name aliases from the seed library.
    public static let seedAliases: [String: [String]] = ["Cycling - Stationary": ["Upright Bike"]]
}
