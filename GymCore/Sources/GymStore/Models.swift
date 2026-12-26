#if canImport(SwiftData)
import Foundation
import SwiftData
import GymCore

// The app's store (spec section 5). CloudKit rules: every property has a default or is optional, no unique
// constraints, every relationship optional with an inverse. Identity is `uid`, matched on upsert, never unique.
// Enums are stored as raw strings so old rows survive new cases. Child order lives in `order`, not array order.

@Model public final class Gym {
    public var uid: UUID = UUID()
    public var name: String = ""
    public var latitude: Double?
    public var longitude: Double?
    public var radiusM: Double?
    /// Address or notes, free text (James, 19 Dec: more than one gym).
    public var notes: String?
    /// Order in lists; the first is the default for new equipment.
    public var order: Int = 0
    @Relationship(deleteRule: .cascade, inverse: \GymEquipment.gym) public var equipment: [GymEquipment]? = []
    @Relationship(inverse: \Workout.gym) public var workouts: [Workout]? = []

    public init(name: String) { self.name = name }
}

@Model public final class GymEquipment {
    public var uid: UUID = UUID()
    public var name: String = ""
    public var kind: String = ""
    public var availableKg: [Double] = []
    public var perSide: Bool = false
    public var notes: String?
    /// A photo of the piece at his gym (James, 16 Dec), JPEG, kept outside the database row.
    @Attribute(.externalStorage) public var photo: Data?
    public var gym: Gym?
    // Added 19 Dec (James): details, loading, plates, setups and several photos.
    public var aliases: [String] = []
    /// EquipmentLoading raw value; nil: worked out from kind and perSide.
    public var loadingRaw: String?
    public var brand: String?
    public var model: String?
    public var connectivity: String?
    /// Plates, one entry per pair, and the bar's weight, for plate-loaded pieces.
    public var plateKg: [Double] = []
    public var barKg: Double?
    /// kg felt at the handle or plate per kg on the stack (Equipment.forceRatio); nil: 1 to 1.
    public var forceRatio: Double?
    @Relationship(deleteRule: .cascade, inverse: \GymEquipmentSetup.equipment) public var setups: [GymEquipmentSetup]? = []
    @Relationship(deleteRule: .cascade, inverse: \GymEquipmentPhoto.equipment) public var photos: [GymEquipmentPhoto]? = []
    /// Exercises done on this piece (many to many: a cable station serves many exercises, and an exercise
    /// such as Dumbbell Bench Press uses dumbbells and the bench).
    @Relationship(inverse: \Exercise.equipment) public var exercises: [Exercise]? = []

    public init(name: String, kind: String, availableKg: [Double], perSide: Bool) {
        self.name = name; self.kind = kind; self.availableKg = availableKg; self.perSide = perSide
    }
}

/// One way of using a piece: a pulley position, a ball size, a bike's resistance settings (James, 19 Dec).
@Model public final class GymEquipmentSetup {
    public var uid: UUID = UUID()
    public var order: Int = 0
    public var name: String = ""
    public var accessories: [String] = []
    public var settings: String?
    /// Its own loads; empty: the piece's.
    public var availableKg: [Double] = []
    public var notes: String?
    public var equipment: GymEquipment?

    public init(name: String, order: Int) { self.name = name; self.order = order }
}

/// A photo of a piece (several each, James, 19 Dec), optionally of one setup.
@Model public final class GymEquipmentPhoto {
    public var uid: UUID = UUID()
    public var order: Int = 0
    @Attribute(.externalStorage) public var data: Data?
    public var caption: String?
    /// The setup it shows, by name; nil: the piece.
    public var setupName: String?
    public var takenAt: Date?
    public var equipment: GymEquipment?

    public init(data: Data, order: Int) { self.data = data; self.order = order; self.takenAt = .now }
}

/// A photo of how he sets an exercise up, such as a seated row on the mid pulley (James, 24 Dec).
@Model public final class ExerciseSetupPhoto {
    public var uid: UUID = UUID()
    public var order: Int = 0
    @Attribute(.externalStorage) public var data: Data?
    public var takenAt: Date?
    public var exercise: Exercise?

    public init(data: Data, order: Int) { self.data = data; self.order = order; self.takenAt = .now }
}

@Model public final class Exercise {
    public var uid: UUID = UUID()
    public var name: String = ""
    public var aliases: [String] = []
    /// Equipment names as written in the library, kept even for pieces this gym doesn't have.
    public var equipmentNames: [String] = []
    public var equipment: [GymEquipment]? = []
    public var measurementRaw: String = GymCore.Measurement.repsWeight.rawValue
    public var weightModeRaw: String?
    public var sideModeRaw: String?
    public var needsConfirmation: Bool = false
    public var primaryMuscles: [String] = []
    public var secondaryMuscles: [String] = []
    public var tertiaryMuscles: [String] = []
    public var preferenceRaw: String?
    /// When a temporary preference is due for review, as "2026-12-23" (Claude, 19 Dec: Avoid until the physio).
    public var reviewOn: String?
    /// strength, mobility or cardio when set by hand or by Claude; nil: worked out from muscles and name.
    public var categoryRaw: String?
    /// What the next plan must do with it (Claude, 20 Dec).
    public var nextTime: String?
    /// GymCore.Progression as JSON (Claude, 20 Dec).
    public var progressionJSON: String?
    /// Seat height, pin, handle, which setup (Claude, 20 Dec).
    public var setup: String?
    /// Pain-tracked (Claude, 20 Dec): 0-10 asked during it and the morning after.
    public var painTracked: Bool?
    /// The equipment setup it's done on, by name, for its photos.
    public var setupName: String?
    public var defaultRestS: Int?
    public var precautions: String?
    public var notes: String?
    public var link: String?
    /// An SF Symbol he picked for it, in place of the automatic one (James, 14 Dec: custom symbols).
    public var symbol: String?
    /// LibraryRework.Variants as JSON: the equipment it can be done with, which old name means which, and what it was
    /// merged from (James, 19 Dec: equipment out of exercise names).
    public var variantsJSON: String?
    @Relationship(inverse: \WorkoutExercise.exercise) public var uses: [WorkoutExercise]? = []
    @Relationship(deleteRule: .cascade, inverse: \ExerciseSetupPhoto.exercise) public var setupPhotos: [ExerciseSetupPhoto]? = []

    public var orderedSetupPhotos: [ExerciseSetupPhoto] { (setupPhotos ?? []).sorted { $0.order < $1.order } }

    /// Takes another exercise's setup photos, before that one is merged into this and deleted.
    func takeSetupPhotos(from other: Exercise) {
        var next = (orderedSetupPhotos.last?.order ?? -1) + 1
        for p in other.orderedSetupPhotos { p.exercise = self; p.order = next; next += 1 }
    }

    public init(name: String) { self.name = name }
}

@Model public final class Workout {
    public var uid: UUID = UUID()
    public var planID: String?
    public var name: String = ""
    public var statusRaw: String = WorkoutStatus.planned.rawValue
    public var sourceRaw: String = WorkoutSource.app.rawValue
    public var plannedFor: String?
    public var startedAt: Date?
    public var endedAt: Date?
    public var estimatedMinutes: Int?
    public var sessionRPE: Double?
    public var notes: String?
    /// What played from the Music app during it (James, 20 Dec), one "18:41 Title · Artist" a track, in order.
    public var nowPlaying: [String] = []
    /// The one of those he starred, shown while the list is folded (James, 24 Dec).
    public var starredTrack: String?
    /// Heart rate in the 3 minutes after it, live from the Watch (HeartRateRecovery.encode), for when Health has none yet.
    public var recoveryRaw: String?
    /// FitBod's session timestamp exactly as written (identity and legacy export).
    public var legacyDate: String?
    public var healthKitWorkoutID: UUID?
    /// Outside weather where the workout was, when it started: °C and relative humidity (0-1).
    public var temperatureC: Double?
    public var humidity: Double?
    /// WeatherKit's description ("Mostly Cloudy") and its SF Symbol ("cloud.sun.fill").
    public var weatherCondition: String?
    public var weatherSymbol: String?
    /// Where the workout was, from one GPS fix at the start (James, 16 Dec), and its place name.
    public var latitude: Double?
    public var longitude: Double?
    public var placeName: String?
    /// Average and peak heart rate across the workout (bpm), from Apple Health or the Watch's readings.
    public var avgHeartRate: Double?
    public var maxHeartRate: Double?
    /// Active calories from Apple Health, kcal.
    public var activeCalories: Double?
    /// When the current rest ends; persisted so the timer survives the app being killed.
    public var restEndsAt: Date?
    /// Paused since (tap the clock), and the paused time already over, in seconds: neither counts as workout time.
    public var pausedAt: Date?
    public var pausedS: Double?
    /// Each pause once it's over, "start-end" in seconds since 1970, comma separated: shaded on the heart rate chart.
    public var pausesRaw: String?
    public var gym: Gym?
    @Relationship(deleteRule: .cascade, inverse: \WorkoutBlock.workout) public var blocks: [WorkoutBlock]? = []

    public init(uid: UUID, name: String) { self.uid = uid; self.name = name }

    public var orderedBlocks: [WorkoutBlock] { (blocks ?? []).sorted { $0.order < $1.order } }

    /// The pauses over, and the one going on now.
    public var pauses: [DateInterval] {
        let done = (pausesRaw ?? "").split(separator: ",").compactMap { part -> DateInterval? in
            let t = part.split(separator: "-").compactMap { Double($0) }
            guard t.count == 2, t[1] >= t[0] else { return nil }
            return DateInterval(start: Date(timeIntervalSince1970: t[0]), end: Date(timeIntervalSince1970: t[1]))
        }
        guard let pausedAt else { return done }
        return done + [DateInterval(start: pausedAt, end: max(pausedAt, Date()))]
    }

    public func recordPause(from start: Date, to end: Date) {
        let entry = "\(Int(start.timeIntervalSince1970))-\(Int(end.timeIntervalSince1970))"
        pausesRaw = [pausesRaw, entry].compactMap { $0 }.joined(separator: ",")
    }
}

@Model public final class WorkoutBlock {
    public var order: Int = 0
    public var kindRaw: String = BlockType.single.rawValue
    public var rounds: Int = 1
    /// Order of the block a ramp-only block belongs to.
    public var linkedToOrder: Int?
    public var label: String?
    public var restBetweenExercisesS: Int?
    public var restAfterRoundS: Int?
    public var workout: Workout?
    @Relationship(deleteRule: .cascade, inverse: \WorkoutExercise.block) public var exercises: [WorkoutExercise]? = []

    public init(order: Int) { self.order = order }

    public var orderedExercises: [WorkoutExercise] { (exercises ?? []).sorted { $0.order < $1.order } }
}

@Model public final class WorkoutExercise {
    public var order: Int = 0
    /// Name as planned or imported, kept even if the library entry is renamed or removed.
    public var exerciseName: String = ""
    public var exercise: Exercise?
    public var weightModeRaw: String?
    public var sideModeRaw: String?
    public var cue: String?
    public var progression: String?
    public var notes: String?
    public var effortRPE: Double?
    /// Each-side exercise logged side by side: effortRPE is then the left side, this the right.
    public var effortRPERight: Double?
    /// The person chose to log this exercise's sides separately (only offered for eachSide exercises).
    public var logsEachSide: Bool = false
    /// Rest between the two sides of an each-side exercise, seconds; nil or 0 for none (James, 18 Dec).
    public var sideRestS: Int?
    /// Quick feedback (spec section 11): pain, reduced range, compensation, stopped early, good technique.
    public var feedbackTags: [String] = []
    /// Pain 0-10 during, and at the next morning's check-in (Claude, 20 Dec).
    public var painScore: Int?
    public var painNextDay: Int?
    /// The equipment it was done with, for an exercise done several ways (EquipmentOption.label).
    public var equipment: String?
    public var block: WorkoutBlock?
    @Relationship(deleteRule: .cascade, inverse: \WorkoutSet.workoutExercise) public var sets: [WorkoutSet]? = []

    public init(order: Int, exerciseName: String) { self.order = order; self.exerciseName = exerciseName }

    public var orderedSets: [WorkoutSet] { (sets ?? []).sorted { $0.order < $1.order } }
}

@Model public final class WorkoutSet {
    public var uid: UUID = UUID()
    public var order: Int = 0
    public var roundNo: Int = 1
    public var kindRaw: String = SetType.working.rawValue
    public var statusRaw: String = SetStatus.planned.rawValue
    public var targetRepsMin: Int?
    public var targetRepsMax: Int?
    public var targetWeightKg: Double?
    public var targetDurationS: Double?
    public var targetRIR: Int?
    public var restS: Int?
    /// When the first side of an each-side set with a rest between sides was done; the set is logged after the second.
    public var firstSideAt: Date?
    public var reps: Int?
    public var weightKg: Double?
    public var durationS: Double?
    public var distanceM: Double?
    public var note: String?
    public var startedAt: Date?
    public var loggedAt: Date?
    public var avgHR: Double?
    public var maxHR: Double?
    /// Right side when logged side by side (reps and weightKg are then the left).
    public var repsRight: Int?
    public var weightKgRight: Double?
    public var legacyMultiplier: Double?
    public var legacyIncline: Double?
    public var legacyResistance: Double?
    /// A cardio machine's resistance level and cadence (rpm), by hand or from a connected machine (Claude, 20 Dec).
    public var resistanceLevel: Double?
    public var cadenceRpm: Double?
    /// The plan's level and cadence to aim for (Claude, 20 Dec).
    public var targetLevel: Double?
    public var targetCadenceRpm: Double?
    /// The top of a cadence range such as 85-95 (James, 26 Dec).
    public var targetCadenceMaxRpm: Double?
    /// A bike section's level and cadence as they were changed through it (RideLog.text).
    public var rideRaw: String?
    /// When the Watch's motion says the set was actually being done (RestDetector), filled after the workout.
    public var motionStart: Date?
    public var motionEnd: Date?
    public var workoutExercise: WorkoutExercise?

    public init(uid: UUID, order: Int) { self.uid = uid; self.order = order }
}

public enum GymSchema {
    public static var models: [any PersistentModel.Type] {
        [Gym.self, GymEquipment.self, GymEquipmentSetup.self, GymEquipmentPhoto.self, ExerciseSetupPhoto.self, Exercise.self, Workout.self, WorkoutBlock.self, WorkoutExercise.self, WorkoutSet.self]
    }

    /// `cloudKitContainer` nil keeps the store local (tests, previews); the app passes its iCloud container.
    public static func container(inMemory: Bool = false, cloudKitContainer: String? = nil,
                                 appGroup: String? = nil) throws -> ModelContainer {
        let schema = Schema(models)
        let database: ModelConfiguration.CloudKitDatabase = cloudKitContainer.map { .private($0) } ?? .none
        let config: ModelConfiguration
        if inMemory {
            config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        } else if let appGroup {
            config = ModelConfiguration(schema: schema, groupContainer: .identifier(appGroup), cloudKitDatabase: database)
        } else {
            config = ModelConfiguration(schema: schema, cloudKitDatabase: database)
        }
        return try ModelContainer(for: schema, configurations: config)
    }
}

public extension WorkoutSet {
    /// The set as a plain value, for exports and summaries.
    var record: SetRecord {
        var r = SetRecord(id: uid, roundNo: roundNo, kind: SetType(rawValue: kindRaw) ?? .working,
                  targetReps: targetRepsMin.map { RepRange(min: $0, max: targetRepsMax ?? $0) },
                  targetWeightKg: targetWeightKg, targetDurationS: targetDurationS, targetRIR: targetRIR,
                  restS: restS, status: SetStatus(rawValue: statusRaw) ?? .planned, reps: reps,
                  weightKg: weightKg, durationS: durationS, distanceM: distanceM, note: note,
                  legacyMultiplier: legacyMultiplier, legacyIncline: legacyIncline, legacyResistance: legacyResistance)
        r.loggedAt = loggedAt
        r.avgHR = avgHR
        r.maxHR = maxHR
        r.resistanceLevel = resistanceLevel
        r.cadenceRpm = cadenceRpm
        r.targetLevel = targetLevel
        r.targetCadenceRpm = targetCadenceRpm
        r.targetCadenceMaxRpm = targetCadenceMaxRpm
        r.ride = rideRaw
        r.repsRight = repsRight
        r.weightKgRight = weightKgRight
        r.motionStart = motionStart
        r.motionEnd = motionEnd
        return r
    }
}
#endif

#if canImport(SwiftData)
public extension WorkoutExercise {
    /// The heaviest load this exercise's equipment offers, as its weights are logged: per hand for dumbbells logged
    /// per hand, both together when logged as a total (James, 18 Dec). Nil when the equipment has no loads set.
    var heaviestLoadKg: Double? {
        let mode = (weightModeRaw ?? exercise?.weightModeRaw).flatMap(WeightMode.init)
        guard mode != .bodyweight, mode != .assisted else { return nil }
        // Only the equipment it's being done with, for an exercise done several ways (James, 19 Dec).
        let names = equipment.map { $0.components(separatedBy: " + ").map { $0.lowercased() } }
        let kit = (exercise?.equipment ?? []).filter { q in
            names == nil || names!.contains { n in q.name.lowercased() == n || q.aliases.contains { $0.lowercased() == n }
                || (q.setups ?? []).contains { $0.name.lowercased() == n } }
        }.map(GymStore.equipment).filter { !$0.loads.isEmpty }
        guard !kit.isEmpty else { return nil }
        return kit.compactMap { q in q.loads.max().map { q.effectiveLoading == .pairs && mode == .total ? $0 * 2 : $0 } }.max()
    }
}
#endif
