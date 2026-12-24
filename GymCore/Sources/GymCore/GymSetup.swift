import Foundation

public enum EquipmentKind: String, Codable, Sendable, CaseIterable { case weightStack, freeWeights, station, cardio, accessory }

/// A piece of equipment and the loads it really offers (never snapped silently).
public struct Equipment: Equatable, Codable, Sendable {
    public var name: String
    public var kind: EquipmentKind
    public var availableKg: [Double]
    public var perSide: Bool

    public init(name: String, kind: EquipmentKind = .accessory, availableKg: [Double] = [], perSide: Bool = false) {
        self.name = name
        self.kind = kind
        self.availableKg = availableKg.sorted()
        self.perSide = perSide
    }

    public func isAvailable(_ kg: Double) -> Bool { availableKg.contains { abs($0 - kg) < 0.001 } }

    /// Nearest available loads below and above, for the import preview to offer.
    public func nearest(to kg: Double) -> (lower: Double?, higher: Double?) {
        (availableKg.last { $0 < kg }, availableKg.first { $0 > kg })
    }

    /// Every pin-loaded station in James's gym has the same stack (Equipment Reference Guide).
    public static let stackLoads: [Double] = Array(stride(from: 5.0, through: 35, by: 5))
        + Array(stride(from: 45.0, through: 125, by: 10)) + Array(stride(from: 140.0, through: 200, by: 15))
    /// Generic stack, for load checks when an exercise names no station.
    public static let stack = Equipment(name: "Selectorised stack", kind: .weightStack, availableKg: stackLoads)
    public static let dumbbells = Equipment(name: "Dumbbells", kind: .freeWeights,
                                            availableKg: Array(stride(from: 1.0, through: 10, by: 1)) + [12.5, 15], perSide: true)
    public static let kettlebells = Equipment(name: "Kettlebells", kind: .freeWeights, availableKg: [8])

    /// James's gym, one item per station, from his Equipment Reference Guide.
    public static let gym: [Equipment] = [
        Equipment(name: "Press station", kind: .weightStack, availableKg: stackLoads),
        Equipment(name: "Leg extension and curl", kind: .weightStack, availableKg: stackLoads),
        Equipment(name: "High pulley", kind: .weightStack, availableKg: stackLoads),
        Equipment(name: "Mid pulley", kind: .weightStack, availableKg: stackLoads),
        Equipment(name: "Low pulley", kind: .weightStack, availableKg: stackLoads),
        Equipment(name: "Leg press machine", kind: .weightStack, availableKg: stackLoads),
        .dumbbells, .kettlebells,
        Equipment(name: "Adjustable bench", kind: .station),
        Equipment(name: "Power tower", kind: .station),
        Equipment(name: "Elliptical", kind: .cardio),
        Equipment(name: "Upright bike", kind: .cardio),
        Equipment(name: "Rowing machine", kind: .cardio),
        Equipment(name: "Boxing bags", kind: .station),
        Equipment(name: "Mat"), Equipment(name: "Resistance bands"), Equipment(name: "Stability ball"),
        Equipment(name: "BOSU"), Equipment(name: "Medicine ball"), Equipment(name: "Step platform"),
        Equipment(name: "Foam roller"),
    ]

    /// A gym item by name, ignoring case and spacing.
    public static func named(_ name: String) -> Equipment? {
        gym.first { ExerciseLibrary.key($0.name) == ExerciseLibrary.key(name) }
    }
}

public struct ExerciseRef: Equatable, Codable, Sendable {
    public var name: String
    public var aliases: [String]
    public var equipment: Equipment?
    public var measurement: Measurement
    public var weightMode: WeightMode?
    /// How unilateral work is done by default (e.g. Standing Leg Curl: one stack weight, each leg in turn).
    public var sideMode: SideMode?
    /// Set when the weight mode was guessed from FitBod's multiplier and needs a once-only confirmation.
    public var needsConfirmation: Bool
    /// Every piece of equipment the exercise uses, as written in the library (e.g. Dumbbells; Adjustable bench).
    public var equipmentNames: [String] = []
    public var primaryMuscles: [Muscle] = []
    public var secondaryMuscles: [Muscle] = []
    public var tertiaryMuscles: [Muscle] = []
    public var preference: ExercisePreference?
    public var defaultRestS: Int?
    public var precautions: String?
    public var notes: String?
    public var link: String?

    public init(name: String, aliases: [String] = [], equipment: Equipment? = nil, measurement: Measurement = .repsWeight,
                weightMode: WeightMode? = nil, needsConfirmation: Bool = false) {
        self.name = name
        self.aliases = aliases
        self.equipment = equipment
        self.equipmentNames = equipment.map { [$0.name] } ?? []
        self.measurement = measurement
        self.weightMode = weightMode
        self.needsConfirmation = needsConfirmation
    }
}

/// How the AI should treat an exercise when planning (spec section 11).
/// preferred: plan regularly; occasional: for variety; low: only with a reason (e.g. while an injury settles);
/// avoid: never plan.
public enum ExercisePreference: String, Codable, Sendable, CaseIterable { case preferred, occasional, low, avoid }

/// Fixed muscle vocabulary, so filters and the recovery map later don't depend on free text.
public enum Muscle: String, Codable, Sendable, CaseIterable {
    case chest, frontDelts, sideDelts, rearDelts, rotatorCuff, lats, upperBack, traps, lowerBack, biceps, triceps, forearms,
         abs, obliques, hipFlexors, glutes, quads, hamstrings, adductors, abductors, calves

    public var displayName: String {
        switch self {
        case .chest: "Chest"
        case .frontDelts: "Front delts"
        case .sideDelts: "Side delts"
        case .rearDelts: "Rear delts"
        case .rotatorCuff: "Rotator cuff"
        case .lats: "Lats"
        case .upperBack: "Upper back"
        case .traps: "Traps"
        case .lowerBack: "Lower back"
        case .biceps: "Biceps"
        case .triceps: "Triceps"
        case .forearms: "Forearms"
        case .abs: "Abs"
        case .obliques: "Obliques"
        case .hipFlexors: "Hip flexors"
        case .glutes: "Glutes"
        case .quads: "Quads"
        case .hamstrings: "Hamstrings"
        case .adductors: "Adductors"
        case .abductors: "Abductors"
        case .calves: "Calves"
        }
    }

    /// Accepts the display name or the raw value, ignoring case, spaces and hyphens ("Front delts", "front-delts").
    public init?(text: String) {
        let key = Self.key(text)
        guard let m = Self.allCases.first(where: { Self.key($0.rawValue) == key || Self.key($0.displayName) == key }) else { return nil }
        self = m
    }

    static func key(_ s: String) -> String { s.lowercased().filter { $0.isLetter } }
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

    /// Replaces an exercise in place (its name and aliases stay matched to the same index), or adds it.
    public mutating func upsert(_ exercise: ExerciseRef, matching name: String? = nil) {
        guard let i = lookup[Self.key(name ?? exercise.name)] else { add(exercise); return }
        exercises[i] = exercise
        for n in [exercise.name] + exercise.aliases where lookup[Self.key(n)] == nil { lookup[Self.key(n)] = i }
    }

    /// Removes an exercise (e.g. when merged into another).
    public mutating func remove(named name: String) {
        guard let i = lookup[Self.key(name)] else { return }
        var rest = exercises
        rest.remove(at: i)
        self = ExerciseLibrary(rest)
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

    public static func key(_ name: String) -> String {
        name.lowercased().split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// Known FitBod-name aliases from the seed library.
    public static let seedAliases: [String: [String]] = ["Cycling - Stationary": ["Upright Bike"]]
}
