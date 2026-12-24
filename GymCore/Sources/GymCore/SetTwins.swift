import Foundation

/// What a set is done at, to tell which later sets match it: change one, change all.
public struct SetShape: Equatable, Sendable {
    public var kind: SetType
    public var reps: Int?
    public var weightKg: Double?
    public var durationS: Double?
    public var repsRight: Int?
    public var weightKgRight: Double?

    public init(kind: SetType, reps: Int? = nil, weightKg: Double? = nil, durationS: Double? = nil,
                repsRight: Int? = nil, weightKgRight: Double? = nil) {
        self.kind = kind; self.reps = reps; self.weightKg = weightKg; self.durationS = durationS
        self.repsRight = repsRight; self.weightKgRight = weightKgRight
    }

    /// The sets after `index` that were identical to it before it was changed (James, 24 Dec). A nil entry is a set
    /// that never follows, such as a skipped one.
    public static func laterTwins(of old: SetShape, after index: Int, in sets: [SetShape?]) -> [Int] {
        sets.indices.filter { $0 > index && sets[$0] == old }
    }
}
