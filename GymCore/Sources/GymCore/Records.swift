import Foundation

// Value types mirroring the app's data model (spec section 5). The SwiftData models are built from these,
// so the conversion rules live here, where they can be tested on any platform.

public enum WorkoutSource: String, Codable, Sendable { case app, plan, fitbod, manual }
public enum WorkoutStatus: String, Codable, Sendable { case planned, active, completed }
public enum SetStatus: String, Codable, Sendable { case planned, completed, skipped }
public enum Measurement: String, Codable, Sendable { case repsWeight, repsOnly, duration, durationDistance }

public struct SetRecord: Equatable, Codable, Sendable {
    public var id: UUID
    public var roundNo: Int
    public var kind: SetType
    public var targetReps: RepRange?
    public var targetWeightKg: Double?
    public var targetDurationS: Double?
    public var targetRIR: Int?
    public var restS: Int?
    public var status: SetStatus
    public var reps: Int?
    public var weightKg: Double?
    public var durationS: Double?
    public var distanceM: Double?
    public var note: String?
    /// FitBod's multiplier, kept only so imported history writes back unchanged in the legacy export.
    public var legacyMultiplier: Double?
    public var legacyIncline: Double?
    public var legacyResistance: Double?
    /// A cardio machine's level and cadence (Claude, 20 Dec).
    public var resistanceLevel: Double? = nil
    public var cadenceRpm: Double? = nil
    /// The plan's level and cadence to aim for.
    public var targetLevel: Double? = nil
    public var targetCadenceRpm: Double? = nil
    public var targetCadenceMaxRpm: Double? = nil
    /// A bike section's level and cadence through it (RideLog.text).
    public var ride: String? = nil
    // Filled from the store for exports; imports leave them unset.
    public var loggedAt: Date? = nil
    public var avgHR: Double? = nil
    public var maxHR: Double? = nil
    /// Each-side exercises logged side by side: reps and weightKg are the left side, these the right.
    public var repsRight: Int? = nil
    public var weightKgRight: Double? = nil
    /// When the set really started and stopped, from the Watch's motion (RestDetector).
    public var motionStart: Date? = nil
    public var motionEnd: Date? = nil

    public init(id: UUID, roundNo: Int, kind: SetType, targetReps: RepRange? = nil, targetWeightKg: Double? = nil,
                targetDurationS: Double? = nil, targetRIR: Int? = nil, restS: Int? = nil, status: SetStatus, reps: Int? = nil,
                weightKg: Double? = nil, durationS: Double? = nil, distanceM: Double? = nil, note: String? = nil,
                legacyMultiplier: Double? = nil, legacyIncline: Double? = nil, legacyResistance: Double? = nil) {
        self.id = id; self.roundNo = roundNo; self.kind = kind; self.targetReps = targetReps
        self.targetWeightKg = targetWeightKg; self.targetDurationS = targetDurationS; self.targetRIR = targetRIR
        self.restS = restS; self.status = status; self.reps = reps; self.weightKg = weightKg; self.durationS = durationS
        self.distanceM = distanceM; self.note = note; self.legacyMultiplier = legacyMultiplier
        self.legacyIncline = legacyIncline; self.legacyResistance = legacyResistance
    }
}

public struct ExerciseEntry: Equatable, Codable, Sendable {
    public var exercise: String
    public var weightMode: WeightMode?
    public var sideMode: SideMode?
    public var cue: String?
    public var progression: String?
    public var sets: [SetRecord]
    // Filled from the store for exports.
    public var exerciseID: UUID? = nil
    public var effortRPE: Double? = nil
    /// The right side's effort when logged per side (effortRPE is then the left).
    public var effortRPERight: Double? = nil
    public var feedbackTags: [String] = []
    /// Pain 0-10 during, and at the next morning's check-in (Claude, 20 Dec: the physio's limit is 2-3/10).
    public var painScore: Int? = nil
    public var painNextDay: Int? = nil
    public var notes: String? = nil
    /// Rest between sides (eachSide exercises), seconds.
    public var sideRestS: Int? = nil
    /// The equipment it was done with, for an exercise that can be done several ways (EquipmentOption.label).
    public var equipment: String? = nil

    public init(exercise: String, weightMode: WeightMode? = nil, sideMode: SideMode? = nil, cue: String? = nil,
                progression: String? = nil, sets: [SetRecord]) {
        self.exercise = exercise; self.weightMode = weightMode; self.sideMode = sideMode; self.cue = cue
        self.progression = progression; self.sets = sets
    }
}

public struct BlockRecord: Equatable, Codable, Sendable {
    public var kind: BlockType
    public var rounds: Int
    /// Index of the block this ramp-only block belongs to (shown together; one exercise in history).
    public var linkedTo: Int?
    public var exercises: [ExerciseEntry]

    public init(kind: BlockType, rounds: Int, linkedTo: Int? = nil, exercises: [ExerciseEntry]) {
        self.kind = kind; self.rounds = rounds; self.linkedTo = linkedTo; self.exercises = exercises
    }
}

public struct WorkoutRecord: Equatable, Codable, Sendable {
    public var id: UUID
    public var planID: String?
    public var name: String
    public var status: WorkoutStatus
    public var source: WorkoutSource
    public var plannedFor: String?
    public var startedAt: Date?
    public var estimatedMinutes: Int?
    /// FitBod's session timestamp exactly as written, for identity and the legacy export.
    public var legacyDate: String?
    public var blocks: [BlockRecord]
    // Filled from the store for exports.
    public var endedAt: Date? = nil
    public var sessionRPE: Double? = nil
    public var notes: String? = nil
    public var healthKitWorkoutID: UUID? = nil
    /// Outside weather where the workout was, when it started: °C and relative humidity (0-1).
    public var temperatureC: Double? = nil
    public var humidity: Double? = nil
    /// WeatherKit's description ("Mostly Cloudy") and its SF Symbol.
    public var weatherCondition: String? = nil
    public var weatherSymbol: String? = nil
    /// The gym it was (or is to be) done at, by name.
    public var gym: String? = nil

    public init(id: UUID, planID: String? = nil, name: String, status: WorkoutStatus, source: WorkoutSource,
                plannedFor: String? = nil, startedAt: Date? = nil, estimatedMinutes: Int? = nil, legacyDate: String? = nil,
                blocks: [BlockRecord]) {
        self.id = id; self.planID = planID; self.name = name; self.status = status; self.source = source
        self.plannedFor = plannedFor; self.startedAt = startedAt; self.estimatedMinutes = estimatedMinutes
        self.legacyDate = legacyDate; self.blocks = blocks
    }

    public var allSets: [SetRecord] { blocks.flatMap { $0.exercises.flatMap(\.sets) } }
}

/// Deterministic UUIDs from a key, so re-importing the same plan or FitBod set maps to the same record.
public enum StableID {
    public static func make(_ key: String) -> UUID {
        func fnv(_ seed: UInt64) -> UInt64 {
            var h = seed
            for b in key.utf8 { h ^= UInt64(b); h = h &* 0x100000001b3 }
            return h
        }
        let a = fnv(0xcbf29ce484222325), b = fnv(0x84222325cbf29ce4)
        var bytes = [UInt8](repeating: 0, count: 16)
        for i in 0..<8 { bytes[i] = UInt8(truncatingIfNeeded: a >> (8 * UInt64(i))); bytes[8 + i] = UInt8(truncatingIfNeeded: b >> (8 * UInt64(i))) }
        bytes[6] = (bytes[6] & 0x0F) | 0x80   // version 8: custom
        bytes[8] = (bytes[8] & 0x3F) | 0x80   // RFC 4122 variant
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }
}

// MARK: Plan to workout

public extension WorkoutRecord {
    /// A saved plan: one block per CSV block, exercises in Order, sets across rounds in execution order.
    init(plan: Plan) {
        var blocks: [BlockRecord] = []
        var blockIndex: [Int: Int] = [:]
        for row in plan.rows {
            if blockIndex[row.block] == nil {
                blockIndex[row.block] = blocks.count
                blocks.append(BlockRecord(kind: row.blockType, rounds: 0, linkedTo: nil, exercises: []))
            }
            let b = blockIndex[row.block]!
            blocks[b].rounds = max(blocks[b].rounds, row.roundNo)
            let e: Int
            if let existing = blocks[b].exercises.firstIndex(where: { $0.exercise.lowercased() == row.exercise.lowercased() }) {
                e = existing
            } else {
                blocks[b].exercises.append(ExerciseEntry(exercise: row.exercise, weightMode: row.weightMode, sideMode: row.sideMode,
                                                         cue: row.cue, progression: row.progression, sets: []))
                e = blocks[b].exercises.count - 1
            }
            var entry = blocks[b].exercises[e]
            entry.weightMode = entry.weightMode ?? row.weightMode
            entry.sideMode = entry.sideMode ?? row.sideMode
            entry.cue = entry.cue ?? row.cue
            entry.progression = entry.progression ?? row.progression
            entry.sideRestS = entry.sideRestS ?? row.sideRestS
            var set = SetRecord(id: StableID.make("plan|\(plan.planID)|\(row.line)"), roundNo: row.roundNo, kind: row.setType,
                                targetReps: row.targetReps, targetWeightKg: row.targetWeightKg,
                                targetDurationS: row.targetDurationS, targetRIR: row.targetRIR, restS: row.restS,
                                status: .planned, note: row.planNote)
            set.targetLevel = row.targetLevel
            set.targetCadenceRpm = row.targetCadenceRpm
            set.targetCadenceMaxRpm = row.targetCadenceMaxRpm
            entry.sets.append(set)
            blocks[b].exercises[e] = entry
        }
        for (from, to) in plan.linkedBlocks { if let f = blockIndex[from], let t = blockIndex[to] { blocks[f].linkedTo = t } }
        self.init(id: StableID.make("plan|\(plan.planID)"), planID: plan.planID, name: plan.workoutName, status: .planned,
                  source: .plan, plannedFor: plan.workoutDate, startedAt: nil, estimatedMinutes: plan.estMinutes,
                  legacyDate: nil, blocks: blocks)
        gym = plan.gym
    }
}

// MARK: FitBod history

public extension WorkoutRecord {
    /// One FitBod session: each run of consecutive rows of one exercise becomes a single block (FitBod's supersets
    /// aren't recorded, so they show as separate exercises).
    init(fitbodSession date: String, rows: [FitBodRow], library: ExerciseLibrary = ExerciseLibrary()) {
        var blocks: [BlockRecord] = []
        for (row, identity) in zip(rows, FitBod.identities(rows)) {
            if blocks.last?.exercises.first?.exercise != row.exercise {
                blocks.append(BlockRecord(kind: .single, rounds: 1, linkedTo: nil, exercises: [
                    ExerciseEntry(exercise: row.exercise, weightMode: library.entry(row.exercise)?.weightMode, sideMode: nil,
                                  cue: nil, progression: nil, sets: []),
                ]))
            }
            let kind: SetType = row.isWarmup ? .warmup : .working
            let set = SetRecord(id: StableID.make("fitbod|\(identity)"), roundNo: 1, kind: kind, status: .completed,
                                reps: row.reps == 0 ? nil : row.reps, weightKg: row.weightKg == 0 ? nil : row.weightKg,
                                durationS: row.durationS == 0 ? nil : row.durationS,
                                distanceM: row.distanceM == 0 ? nil : row.distanceM,
                                note: row.note.isEmpty ? nil : row.note, legacyMultiplier: row.multiplier,
                                legacyIncline: row.incline, legacyResistance: row.resistance)
            blocks[blocks.count - 1].exercises[0].sets.append(set)
        }
        // James's rule: warm-up sets before a main set of the same exercise are ramps (any weight);
        // an exercise done only as warm-up is a warm-up exercise.
        for b in blocks.indices {
            let hasMain = blocks[b].exercises[0].sets.contains { $0.kind == .working }
            for s in blocks[b].exercises[0].sets.indices where blocks[b].exercises[0].sets[s].kind != .working {
                blocks[b].exercises[0].sets[s].kind = hasMain ? .ramp : .warmup
            }
        }
        self.init(id: StableID.make("fitbod|\(date)"), planID: nil, name: "FitBod workout", status: .completed, source: .fitbod,
                  plannedFor: nil, startedAt: FitBod.date(date), estimatedMinutes: nil, legacyDate: date, blocks: blocks)
    }

    static func fromFitBod(_ rows: [FitBodRow], library: ExerciseLibrary = ExerciseLibrary()) -> [WorkoutRecord] {
        FitBod.sessions(rows).map { WorkoutRecord(fitbodSession: $0.date, rows: $0.rows, library: library) }
    }
}

// MARK: Legacy export

public extension FitBod {
    /// Completed sets only (planned and skipped are excluded); warm-up flag true for warm-up, mobility and ramps.
    static func rows(from workouts: [WorkoutRecord], library: ExerciseLibrary = ExerciseLibrary()) -> [FitBodRow] {
        workouts.flatMap { w -> [FitBodRow] in
            let date = w.legacyDate ?? w.startedAt.map(legacyDateString) ?? ""
            return w.blocks.flatMap { b in
                b.exercises.flatMap { e in
                    e.sets.filter { $0.status == .completed }.map { s in
                        let mode = e.weightMode ?? library.entry(e.exercise)?.weightMode
                        let multiplier = s.legacyMultiplier ?? {
                            switch mode {
                            case .perSide: return 2
                            case .bodyweight: return 0
                            default: return (s.durationS != nil || s.distanceM != nil) && s.reps == nil ? 0 : 1
                            }
                        }()
                        return FitBodRow(date: date, exercise: e.exercise, reps: s.reps ?? 0, weightKg: s.weightKg ?? 0,
                                         durationS: s.durationS ?? 0, distanceM: s.distanceM ?? 0, incline: s.legacyIncline ?? 0,
                                         resistance: s.legacyResistance ?? 0, isWarmup: s.kind != .working,
                                         note: s.note ?? "", multiplier: multiplier)
                    }
                }
            }
        }
    }

    static func legacyDateString(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        return f.string(from: date)
    }
}
