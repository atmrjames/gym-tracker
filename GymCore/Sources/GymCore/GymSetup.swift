import Foundation

public enum EquipmentKind: String, Codable, Sendable, CaseIterable { case weightStack, freeWeights, station, cardio, accessory }

/// How a piece's weight is set (James, 19 Dec: dumbbells come in pairs, plates as an option).
/// stack: pin in a weight stack; pairs: a matching pair, the weight per hand; single: one item (a kettlebell, a
/// medicine ball); plates: plates on a bar or sleeve, totals worked out from the plates; none: no weights.
public enum EquipmentLoading: String, Codable, Sendable, CaseIterable {
    case stack, pairs, single, plates, none

    public var label: String {
        switch self {
        case .stack: "Weight stack"
        case .pairs: "Pairs (weight per hand)"
        case .single: "Single weights"
        case .plates: "Plates"
        case .none: "No weights"
        }
    }

    /// The weight mode an exercise logged on this has, unless the exercise says otherwise.
    public var weightMode: WeightMode? {
        switch self {
        case .stack: .stack
        case .pairs: .perSide
        case .single, .plates: .total
        case .none: nil
        }
    }
}

/// One way of using a piece (James, 19 Dec): the pulley station's high, mid and low pulleys, chest fly, leg
/// extension and curl and leg press; a stability ball's sizes; the bike's resistance settings. Accessories are the
/// handles, bars and straps it's used with.
public struct EquipmentSetup: Equatable, Codable, Sendable, Hashable {
    public var name: String
    public var accessories: [String]
    /// Free text: seat height, resistance level, incline ("Resistance 1-16, seat 5").
    public var settings: String?
    /// Its own loads, when it doesn't use the piece's (nil: the piece's).
    public var availableKg: [Double]?
    public var notes: String?

    public init(name: String, accessories: [String] = [], settings: String? = nil, availableKg: [Double]? = nil, notes: String? = nil) {
        self.name = name; self.accessories = accessories; self.settings = settings; self.availableKg = availableKg; self.notes = notes
    }
}

/// A piece of equipment and the loads it really offers (never snapped silently).
public struct Equipment: Equatable, Codable, Sendable {
    public var name: String
    public var kind: EquipmentKind
    public var availableKg: [Double]
    public var perSide: Bool
    // Added 19 Dec; optional so older backups still read.
    public var aliases: [String]? = nil
    public var loading: EquipmentLoading? = nil
    public var brand: String? = nil
    public var model: String? = nil
    /// How it connects, as free text ("Bluetooth FTMS", "Apple GymKit", "none").
    public var connectivity: String? = nil
    /// Plates, one entry per pair (two 10 kg plates = one 10), and the bar's own weight.
    public var plateKg: [Double]? = nil
    public var barKg: Double? = nil
    public var setups: [EquipmentSetup]? = nil
    public var notes: String? = nil
    /// The gym it's at, by name (nil: the only gym).
    public var gym: String? = nil
    /// kg felt at the handle or footplate for each kg on the stack (James, 20 Dec): a chest fly's arms turn about
    /// 2.5 times as far as the stack rises (0.4); a leg press's stack moves twice as far as the plate (2). Nil: 1.
    public var forceRatio: Double? = nil

    /// "≈ 26 kg at the handles" for a stack weight, where the ratio isn't 1.
    public func felt(_ kg: Double) -> Double? {
        guard let r = forceRatio, r > 0, abs(r - 1) > 0.01 else { return nil }
        return (kg * r * 2).rounded() / 2
    }

    public init(name: String, kind: EquipmentKind = .accessory, availableKg: [Double] = [], perSide: Bool = false,
                loading: EquipmentLoading? = nil, aliases: [String]? = nil, setups: [EquipmentSetup]? = nil, notes: String? = nil) {
        self.name = name
        self.kind = kind
        self.availableKg = availableKg.sorted()
        self.perSide = perSide
        self.loading = loading
        self.aliases = aliases
        self.setups = setups
        self.notes = notes
    }

    /// How it's loaded: as set, else from its kind.
    public var effectiveLoading: EquipmentLoading {
        if let loading { return loading }
        if perSide { return .pairs }
        if kind == .weightStack { return .stack }
        return availableKg.isEmpty ? .none : .single
    }

    /// The loads to check plans against: its list, or for plates every total the plates make on the bar.
    public var loads: [Double] {
        if effectiveLoading == .plates, availableKg.isEmpty, let plates = plateKg { return Self.plateTotals(bar: barKg ?? 0, pairs: plates) }
        return availableKg
    }

    public func isAvailable(_ kg: Double) -> Bool { loads.contains { abs($0 - kg) < 0.001 } }

    /// Nearest available loads below and above, for the import preview to offer.
    public func nearest(to kg: Double) -> (lower: Double?, higher: Double?) {
        (loads.last { $0 < kg }, loads.first { $0 > kg })
    }

    /// Every total the plates make: the bar plus both sides, each pair used at most once.
    public static func plateTotals(bar: Double, pairs: [Double]) -> [Double] {
        var sums: Set<Double> = [0]
        for p in pairs where p > 0 { for s in sums { sums.insert(((s + p) * 1000).rounded() / 1000) } }
        return sums.map { bar + 2 * $0 }.sorted()
    }

    /// The piece as one of its setups: the setup's name, its loads (or the piece's).
    public func asSetup(_ setup: EquipmentSetup) -> Equipment {
        var e = self
        e.name = setup.name
        e.availableKg = (setup.availableKg ?? availableKg).sorted()
        e.setups = nil
        e.aliases = nil
        return e
    }

    /// Every pin-loaded station in James's gym has the same stack (James, 19 Dec: 10 to 200 kg).
    public static let stackLoads: [Double] = Array(stride(from: 10.0, through: 35, by: 5))
        + Array(stride(from: 45.0, through: 125, by: 10)) + Array(stride(from: 140.0, through: 200, by: 15))
    /// The old stack list (it started at 5 kg), to recognise pieces still set to it.
    public static let oldStackLoads: [Double] = [5] + stackLoads
    /// Generic stack, for load checks when an exercise names no station.
    public static let stack = Equipment(name: "Selectorised stack", kind: .weightStack, availableKg: stackLoads, loading: .stack)
    /// His dumbbells come in pairs from 3 kg (James, 19 Dec).
    public static let dumbbells = Equipment(name: "Dumbbell pairs", kind: .freeWeights,
                                            availableKg: Array(stride(from: 3.0, through: 10, by: 1)) + [12.5, 15], perSide: true,
                                            loading: .pairs, aliases: ["Dumbbells", "Dumbbell"])
    public static let kettlebells = Equipment(name: "Kettlebells", kind: .freeWeights, availableKg: [8], loading: .single)

    /// The pulley station's setups: one stack serves them all, the leg press too (James, 19 Dec).
    public static let pulleySetups: [EquipmentSetup] = [
        EquipmentSetup(name: "High pulley", accessories: ["Lat bar", "Rope", "Straight bar"]),
        EquipmentSetup(name: "Mid pulley", accessories: ["Rope", "Single handle"]),
        EquipmentSetup(name: "Low pulley", accessories: ["Straight bar", "Single handle", "Ankle strap"]),
        EquipmentSetup(name: "Chest fly", notes: "Pec contractor arms."),
        EquipmentSetup(name: "Leg extension and curl"),
        EquipmentSetup(name: "Leg press"),
    ]
    /// James's gym, one item per station, from his Equipment Reference Guide and his 19 Dec notes.
    public static let gym: [Equipment] = [
        Equipment(name: "Pulley station", kind: .weightStack, availableKg: stackLoads, loading: .stack,
                  aliases: ["Cable station", "Multi gym"], setups: pulleySetups,
                  notes: "One weight stack serves every setup, the leg press too."),
        Equipment(name: "Press station", kind: .weightStack, availableKg: stackLoads, loading: .stack),
        .dumbbells, .kettlebells,
        Equipment(name: "Medicine ball", kind: .freeWeights, availableKg: [6], loading: .single),
        Equipment(name: "Adjustable bench", kind: .station),
        Equipment(name: "Power tower", kind: .station),
        Equipment(name: "Elliptical", kind: .cardio),
        Equipment(name: "Upright bike", kind: .cardio),
        Equipment(name: "Rowing machine", kind: .cardio),
        Equipment(name: "Boxing bags", kind: .station),
        Equipment(name: "Speed bag", kind: .station, aliases: ["Speed ball", "Boxing ball"], notes: "Wall-mounted speed ball on a platform."),
        Equipment(name: "Mat"), Equipment(name: "Resistance bands"),
        Equipment(name: "Stability ball", aliases: ["Swiss ball", "Exercise ball"],
                  setups: [EquipmentSetup(name: "55 cm ball"), EquipmentSetup(name: "65 cm ball")]),
        Equipment(name: "BOSU", aliases: ["BOSU ball", "Balance trainer"], notes: "Both Sides Utilised: a half ball on a flat base, used either side up."),
        Equipment(name: "Step platform"),
        Equipment(name: "Foam roller"),
    ]

    /// A gym item by name, alias or setup name, ignoring case and spacing. A setup comes back as the piece under
    /// the setup's name and loads, so "High pulley" checks against the pulley station's stack.
    public static func named(_ name: String, in list: [Equipment] = gym) -> Equipment? {
        resolve(name, in: list).map { e, setup in setup.map(e.asSetup) ?? e }
    }

    /// Old piece names that are now setups.
    static let legacyNames = ["leg press machine": "Leg press", "machine": "Press station"]

    /// The piece and setup a name means.
    public static func resolve(_ name: String, in list: [Equipment] = gym) -> (Equipment, EquipmentSetup?)? {
        let k = ExerciseLibrary.key(legacyNames[ExerciseLibrary.key(name)] ?? name)
        if let e = list.first(where: { ExerciseLibrary.key($0.name) == k || ($0.aliases ?? []).contains { ExerciseLibrary.key($0) == k } }) {
            return (e, nil)
        }
        for e in list { if let s = e.setups?.first(where: { ExerciseLibrary.key($0.name) == k }) { return (e, s) } }
        return nil
    }
}

/// One set of equipment an exercise can be done with (James, 19 Dec: one Bench Press, done on the press station,
/// with dumbbell pairs and the bench, or a barbell). Several pieces used together are one option.
public struct EquipmentOption: Equatable, Codable, Sendable, Hashable {
    public var equipment: [String]
    /// How the weight is counted with this equipment (per hand with dumbbells, stack on a station).
    public var weightMode: WeightMode?
    /// This way's own preference and precautions, where they differ from the exercise's (Claude, 19 Dec: the
    /// dumbbell fly's "low, use the machine fly instead" shouldn't cover the machine fly).
    public var preference: ExercisePreference? = nil
    public var precautions: String? = nil

    public init(_ equipment: [String], weightMode: WeightMode? = nil, preference: ExercisePreference? = nil, precautions: String? = nil) {
        self.equipment = equipment; self.weightMode = weightMode; self.preference = preference; self.precautions = precautions
    }

    /// The same way of doing it (equipment and weight mode), whatever its notes say.
    public func sameWay(_ o: EquipmentOption) -> Bool { label == o.label && weightMode == o.weightMode }

    /// "Dumbbell pairs + Adjustable bench": also what a logged exercise stores as its equipment.
    public var label: String { equipment.isEmpty ? "No equipment" : equipment.joined(separator: " + ") }
}

/// An exercise's progression state (Claude, 20 Dec).
public struct Progression: Equatable, Codable, Sendable, Hashable {
    public var weightKg: Double?
    public var reps: String?
    public var next: String?
    public var changedOn: String?
    public var why: String?
    public init(weightKg: Double? = nil, reps: String? = nil, next: String? = nil, changedOn: String? = nil, why: String? = nil) {
        self.weightKg = weightKg; self.reps = reps; self.next = next; self.changedOn = changedOn; self.why = why
    }
    /// "15 kg x 10-12; next: 12 reps then 17.5 kg; changed 18 Dec 2026 (all sets at RIR 2)".
    public var line: String {
        var parts: [String] = []
        let now = [weightKg.map { "\(PlanParser.format($0)) kg" }, reps.map { "\($0) reps" }].compactMap { $0 }
        if !now.isEmpty { parts.append(now.joined(separator: " x ")) }
        if let next, !next.isEmpty { parts.append("next: \(next)") }
        if let changedOn { parts.append("changed \(changedOn)" + (why.map { " (\($0))" } ?? "")) }
        else if let why, !why.isEmpty { parts.append(why) }
        return parts.joined(separator: "; ")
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
    /// When a temporary preference (an Avoid until the physio says otherwise) is due for a look: "2026-12-23".
    public var reviewOn: String? = nil
    public var category: ExerciseCategory? = nil
    /// What the next plan has to do with it ("go up to 9 kg", "drop the superset"), apart from free notes (Claude, 20 Dec).
    public var nextTime: String? = nil
    /// Where it stands: working weight and reps, the next target, the last change and why (Claude, 20 Dec), so
    /// scheduled runs and chats plan from the same numbers.
    public var progression: Progression? = nil
    /// How it's set up: seat height, pin, handle, which setup (Claude, 20 Dec). Shown when it starts.
    public var setup: String? = nil
    /// Asked for pain 0-10 during it and the next morning (Claude, 20 Dec), without needing the Pain tag.
    public var painTracked: Bool? = nil
    /// The equipment setup it's done on, by name ("High pulley"), so that setup's photos show with it.
    public var setupName: String? = nil
    public var defaultRestS: Int?
    public var precautions: String?
    public var notes: String?
    public var link: String?
    /// The equipment it can be done with, when more than one way (merged exercises); nil: just equipmentNames.
    public var equipmentOptions: [EquipmentOption]? = nil
    /// Which option an old name means ("dumbbell bench press" → "Dumbbell pairs + Adjustable bench"), by key.
    public var optionByName: [String: String]? = nil

    /// The ways it can be done: its options, else its equipment as one option.
    public var options: [EquipmentOption] {
        if let o = equipmentOptions, !o.isEmpty { return o }
        return [EquipmentOption(equipmentNames, weightMode: weightMode)]
    }

    /// The option a plan or log means: the one its name implies (an old name), else the one its weight mode
    /// fits (perSide → dumbbells, stack → a station), else nil (the caller uses the last one done).
    public func option(named name: String?, weightMode: WeightMode?) -> EquipmentOption? {
        let opts = options
        guard opts.count > 1 else { return nil }
        if let name, let label = optionByName?[ExerciseLibrary.key(name)], let o = opts.first(where: { $0.label == label }) { return o }
        if let weightMode, let o = opts.first(where: { $0.weightMode == weightMode }) { return o }
        return nil
    }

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

/// What kind of exercise it is, set where the muscles and name would mislead (Claude, 20 Dec: Dead Bug, loaded,
/// read as a stretch after merging with one). Replaces "Mobility" as a piece of equipment.
public enum ExerciseCategory: String, Codable, Sendable, CaseIterable { case strength, mobility, cardio }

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
    /// Letters only, with a plural s off: "Bodyweight squats" and "Bodyweight Squat" clash (Claude, 19 Dec).
    public static func clashKey(_ s: String) -> String {
        var k = s.lowercased().filter(\.isLetter)
        if k.count > 4, k.hasSuffix("sses") { k.removeLast(2) }
        else if k.count > 3, k.hasSuffix("s"), !k.hasSuffix("ss") { k.removeLast() }
        return k
    }

    /// Pairs of exercises that share a name or other name, near enough to be taken for each other: an Avoid on
    /// one can miss the other. (exercise, other exercise, the name they share), each pair once.
    public static func clashes(_ exercises: [ExerciseRef]) -> [(String, String, String)] {
        var seen: [String: (exercise: String, name: String)] = [:]
        var out: [(String, String, String)] = []
        for x in exercises {
            var mine = Set<String>()
            for n in [x.name] + x.aliases {
                let k = clashKey(n)
                guard !k.isEmpty, mine.insert(k).inserted else { continue }
                if let o = seen[k], o.exercise != x.name {
                    if !out.contains(where: { Set([$0.0, $0.1]) == Set([o.exercise, x.name]) }) { out.append((o.exercise, x.name, n)) }
                } else if seen[k] == nil { seen[k] = (x.name, n) }
            }
        }
        return out
    }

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
