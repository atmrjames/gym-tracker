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

    public init(name: String, aliases: [String] = [], equipment: Equipment? = nil) {
        self.name = name
        self.aliases = aliases
        self.equipment = equipment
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
