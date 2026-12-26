import Foundation

public enum BlockType: String, Codable, Sendable, CaseIterable { case single, superset, circuit }
public enum SetType: String, Codable, Sendable, CaseIterable { case warmup, mobility, ramp, working }
public enum WeightMode: String, Codable, Sendable, CaseIterable { case stack, total, perSide, bodyweight, bodyweightPlus, assisted }
public enum SideMode: String, Codable, Sendable, CaseIterable { case bilateral, alternating, eachSide }

/// Volume convention (the same for FitBod history and the app's own workouts): logged weight × reps, doubled when
/// the weight is per hand (two dumbbells) or the reps are per side (a stack lifted by each leg in turn). Never
/// doubled twice: a single dumbbell rowed by each arm is per hand and per side but moves one weight at a time.
public func volumeFactor(_ weightMode: WeightMode?, _ sideMode: SideMode?) -> Double {
    switch weightMode {
    case .bodyweight, .assisted: return 0
    default: return weightMode == .perSide || sideMode == .eachSide ? 2 : 1
    }
}

/// Inclusive rep range: "10-12" or a single "8".
public struct RepRange: Equatable, Codable, Sendable, CustomStringConvertible {
    public var min: Int
    public var max: Int

    public init(min: Int, max: Int) { self.min = min; self.max = max }

    public init?(_ text: String) {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard (1...2).contains(parts.count),
              let lo = Int(parts[0]), let hi = Int(parts[parts.count - 1]),
              lo >= 0, hi >= lo else { return nil }
        self.init(min: lo, max: hi)
    }

    public var description: String { min == max ? "\(min)" : "\(min)-\(max)" }
}

/// One row of a FormatVersion 1 plan: one set (or one exercise in one round), in execution order.
public struct PlanRow: Equatable, Sendable {
    public var line: Int                // 1-based data row number in the file, for messages
    public var block: Int
    public var blockType: BlockType
    public var roundNo: Int
    public var order: Int
    public var exercise: String
    public var exerciseID: String?
    public var weightMode: WeightMode?
    public var sideMode: SideMode?
    public var setType: SetType
    public var setNo: Int
    public var targetReps: RepRange?
    public var targetWeightKg: Double?
    public var targetDurationS: Double?
    public var targetRIR: Int?
    public var restS: Int?              // nil = default, 0 = no timer
    public var cue: String?
    public var progression: String?
    public var planNote: String?
    /// Rest between the two sides of an eachSide exercise, in seconds (James, 18 Dec: 1 min between sides on RDLs).
    public var sideRestS: Int? = nil
    /// A cardio machine's resistance level and cadence to aim for (Claude, 20 Dec).
    public var targetLevel: Double? = nil
    public var targetCadenceRpm: Double? = nil
    /// The top of a cadence range such as 85-95 (James, 26 Dec); targetCadenceRpm is then its bottom.
    public var targetCadenceMaxRpm: Double? = nil
}

public struct Plan: Equatable, Sendable {
    public var formatVersion: Int
    public var planID: String
    public var workoutName: String
    public var workoutDate: String?
    public var estMinutes: Int?
    /// Which gym it's for, by name (Claude, 19 Dec: needed once there's a second gym). Optional column Gym.
    public var gym: String? = nil
    public var rows: [PlanRow]
    /// Ramp-only or warm-up-only single blocks linked to the block holding the same exercise next (spec section 14).
    public var linkedBlocks: [Int: Int]
}

/// What happens after a row is logged.
public enum RestBehaviour: Equatable, Sendable {
    case countdown(seconds: Int)
    case none
}

public extension PlanRow {
    /// RestS above 0 counts down; 0 means no timer; blank uses the default (90 s working, 60 s otherwise).
    var restBehaviour: RestBehaviour {
        switch restS {
        case .some(0): return .none
        case .some(let s): return .countdown(seconds: s)
        case nil: return .countdown(seconds: setType == .working ? 90 : 60)
        }
    }
}
