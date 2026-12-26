import Foundation

// The app's side of the Claude connector (worker/README.md): the JSON it uploads, the edits it pulls, and which
// workouts changed since the last upload. Field names match worker/src/model.ts.

/// Any JSON value, for the fields of an edit.
public enum JSONValue: Codable, Equatable, Sendable {
    case null, bool(Bool), number(Double), string(String), array([JSONValue]), object([String: JSONValue])

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([JSONValue].self) { self = .array(v) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        }
    }

    public var double: Double? { if case .number(let v) = self { v } else { nil } }
    public var int: Int? { double.flatMap { $0 == $0.rounded() ? Int($0) : nil } }
    public var string: String? { if case .string(let v) = self { v } else { nil } }
    public var bool: Bool? { if case .bool(let v) = self { v } else { nil } }
    public var strings: [String]? { if case .array(let a) = self { a.compactMap(\.string) } else { nil } }
    public var object: [String: JSONValue]? { if case .object(let o) = self { o } else { nil } }
}

/// Dates as ISO 8601 with the phone's offset, so the first ten characters are the local day.
public enum SyncDate {
    public static func string(_ date: Date?, timeZone: TimeZone = .current) -> String? {
        guard let date else { return nil }
        let f = ISO8601DateFormatter()
        f.timeZone = timeZone
        f.formatOptions = [.withInternetDateTime]
        return f.string(from: date)
    }

    public static func date(_ string: String?) -> Date? {
        guard let string else { return nil }
        let f = ISO8601DateFormatter()
        if let d = f.date(from: string) { return d }
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.date(from: string)
    }
}

public struct SyncSet: Codable, Equatable, Sendable {
    public var uid: String
    public var order: Int
    public var roundNo: Int
    public var kind: String
    public var status: String
    public var targetRepsMin: Int?
    public var targetRepsMax: Int?
    public var targetWeightKg: Double?
    public var targetDurationS: Double?
    public var targetRIR: Int?
    public var restS: Int?
    public var reps: Int?
    public var weightKg: Double?
    public var repsRight: Int?
    public var weightKgRight: Double?
    public var durationS: Double?
    public var distanceM: Double?
    public var note: String?
    public var loggedAt: String?
    public var avgHR: Double?
    public var maxHR: Double?
    public var resistanceLevel: Double? = nil
    public var cadenceRpm: Double? = nil
    public var targetLevel: Double? = nil
    public var targetCadenceRpm: Double? = nil
    public var targetCadenceMaxRpm: Double? = nil
    /// A bike section's level and cadence changes, "seconds:level:rpm,…".
    public var ride: String? = nil

    public init(_ s: SetRecord, order: Int, timeZone: TimeZone = .current) {
        uid = s.id.uuidString; self.order = order; roundNo = s.roundNo; kind = s.kind.rawValue; status = s.status.rawValue
        targetRepsMin = s.targetReps?.min; targetRepsMax = s.targetReps?.max; targetWeightKg = s.targetWeightKg
        targetDurationS = s.targetDurationS; targetRIR = s.targetRIR; restS = s.restS; reps = s.reps; weightKg = s.weightKg
        repsRight = s.repsRight; weightKgRight = s.weightKgRight; durationS = s.durationS; distanceM = s.distanceM
        note = s.note; loggedAt = SyncDate.string(s.loggedAt, timeZone: timeZone); avgHR = s.avgHR; maxHR = s.maxHR
        resistanceLevel = s.resistanceLevel; cadenceRpm = s.cadenceRpm
        targetLevel = s.targetLevel; targetCadenceRpm = s.targetCadenceRpm
        targetCadenceMaxRpm = s.targetCadenceMaxRpm; ride = s.ride
    }

    public var record: SetRecord {
        var r = SetRecord(id: UUID(uuidString: uid) ?? StableID.make(uid), roundNo: roundNo, kind: SetType(rawValue: kind) ?? .working,
                          targetReps: targetRepsMin.map { RepRange(min: $0, max: targetRepsMax ?? $0) },
                          targetWeightKg: targetWeightKg, targetDurationS: targetDurationS, targetRIR: targetRIR, restS: restS,
                          status: SetStatus(rawValue: status) ?? .completed, reps: reps, weightKg: weightKg,
                          durationS: durationS, distanceM: distanceM, note: note)
        r.loggedAt = SyncDate.date(loggedAt); r.avgHR = avgHR; r.maxHR = maxHR
        r.repsRight = repsRight; r.weightKgRight = weightKgRight
        r.resistanceLevel = resistanceLevel; r.cadenceRpm = cadenceRpm
        r.targetLevel = targetLevel; r.targetCadenceRpm = targetCadenceRpm
        r.targetCadenceMaxRpm = targetCadenceMaxRpm; r.ride = ride
        return r
    }
}

public struct SyncExercise: Codable, Equatable, Sendable {
    public var order: Int
    public var name: String
    public var weightMode: String?
    public var sideMode: String?
    public var cue: String?
    public var progression: String?
    public var effortRPE: Double?
    public var effortRPERight: Double?
    public var notes: String?
    public var feedbackTags: [String]
    public var sets: [SyncSet]
    /// Rest between sides, seconds (James, 18 Dec).
    public var sideRestS: Int? = nil
    public var painScore: Int? = nil
    public var painNextDay: Int? = nil
}

public struct SyncBlock: Codable, Equatable, Sendable {
    public var order: Int
    public var kind: String
    public var rounds: Int
    /// Order (1-based, like `order`) of the block a ramp-only block belongs to.
    public var linkedTo: Int?
    public var exercises: [SyncExercise]
}

/// A workout as uploaded. Orders are 1-based positions in the workout as the app sorts it, so the exercise key
/// "b2e1" is the second block's first exercise.
public struct SyncWorkout: Codable, Equatable, Sendable {
    public var uid: String
    public var updatedAt: String
    public var deleted: Bool?
    public var name: String
    public var status: String
    public var source: String
    public var planID: String?
    public var plannedFor: String?
    public var startedAt: String?
    public var endedAt: String?
    public var estimatedMinutes: Int?
    public var sessionRPE: Double?
    public var notes: String?
    public var temperatureC: Double?
    public var humidity: Double?
    public var weatherCondition: String?
    public var gym: String?
    public var blocks: [SyncBlock]

    public init(_ w: WorkoutRecord, updatedAt: Date = Date(), timeZone: TimeZone = .current) {
        uid = w.id.uuidString; self.updatedAt = SyncDate.string(updatedAt, timeZone: timeZone)!
        name = w.name; status = w.status.rawValue; source = w.source.rawValue; planID = w.planID; plannedFor = w.plannedFor
        startedAt = SyncDate.string(w.startedAt, timeZone: timeZone); endedAt = SyncDate.string(w.endedAt, timeZone: timeZone)
        estimatedMinutes = w.estimatedMinutes; sessionRPE = w.sessionRPE; notes = w.notes
        temperatureC = w.temperatureC; humidity = w.humidity; weatherCondition = w.weatherCondition; gym = w.gym
        blocks = w.blocks.enumerated().map { bi, b in
            SyncBlock(order: bi + 1, kind: b.kind.rawValue, rounds: b.rounds, linkedTo: b.linkedTo.map { $0 + 1 },
                      exercises: b.exercises.enumerated().map { ei, e in
                SyncExercise(order: ei + 1, name: e.exercise, weightMode: e.weightMode?.rawValue, sideMode: e.sideMode?.rawValue,
                             cue: e.cue, progression: e.progression, effortRPE: e.effortRPE, effortRPERight: e.effortRPERight,
                             notes: e.notes, feedbackTags: e.feedbackTags,
                             sets: e.sets.enumerated().map { SyncSet($1, order: $0 + 1, timeZone: timeZone) }, sideRestS: e.sideRestS,
                             painScore: e.painScore, painNextDay: e.painNextDay)
            })
        }
    }

    /// A tombstone: the workout was deleted in the app.
    public init(deleted uid: String, updatedAt: Date = Date()) {
        self.uid = uid; self.updatedAt = SyncDate.string(updatedAt)!; deleted = true
        name = ""; status = WorkoutStatus.completed.rawValue; source = WorkoutSource.app.rawValue; blocks = []
    }

    /// Back to a record, to restore a workout Claude deleted and then undid.
    public var record: WorkoutRecord {
        var r = WorkoutRecord(id: UUID(uuidString: uid) ?? StableID.make(uid), planID: planID, name: name,
                              status: WorkoutStatus(rawValue: status) ?? .completed, source: WorkoutSource(rawValue: source) ?? .app,
                              plannedFor: plannedFor, startedAt: SyncDate.date(startedAt), estimatedMinutes: estimatedMinutes,
                              blocks: blocks.sorted { $0.order < $1.order }.map { b in
            BlockRecord(kind: BlockType(rawValue: b.kind) ?? .single, rounds: b.rounds, linkedTo: b.linkedTo.map { $0 - 1 },
                        exercises: b.exercises.sorted { $0.order < $1.order }.map { e in
                var entry = ExerciseEntry(exercise: e.name, weightMode: e.weightMode.flatMap(WeightMode.init),
                                          sideMode: e.sideMode.flatMap(SideMode.init), cue: e.cue, progression: e.progression,
                                          sets: e.sets.sorted { $0.order < $1.order }.map(\.record))
                entry.effortRPE = e.effortRPE; entry.effortRPERight = e.effortRPERight
                entry.feedbackTags = e.feedbackTags; entry.notes = e.notes; entry.sideRestS = e.sideRestS
                entry.painScore = e.painScore; entry.painNextDay = e.painNextDay
                return entry
            })
        })
        r.endedAt = SyncDate.date(endedAt); r.sessionRPE = sessionRPE; r.notes = notes
        r.temperatureC = temperatureC; r.humidity = humidity; r.weatherCondition = weatherCondition
        r.gym = gym
        return r
    }

    /// A fingerprint of everything but updatedAt, to upload only workouts that changed.
    public var fingerprint: String {
        var copy = self
        copy.updatedAt = ""
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return SyncFingerprint.of((try? encoder.encode(copy)) ?? Data())
    }
}

/// An Apple Health activity as uploaded.
public struct SyncActivity: Codable, Equatable, Sendable {
    public var uid: String
    public var updatedAt: String
    public var deleted: Bool?
    public var date: String
    public var kind: String
    public var name: String
    public var minutes: Double
    public var km: Double
    public var effort: Double?
    public var effortEstimated: Bool?
    public var avgHR: Double?
    public var maxHR: Double?
    public var calories: Double?
    public var temperatureC: Double?
    public var humidity: Double?
    public var weatherCondition: String?
    public var metrics: ActivityMetrics?

    public init(_ a: Activity, updatedAt: Date = Date(), timeZone: TimeZone = .current) {
        uid = (a.healthID ?? StableID.make("\(a.kind.rawValue)|\(a.date.timeIntervalSince1970)")).uuidString
        self.updatedAt = SyncDate.string(updatedAt, timeZone: timeZone)!
        date = SyncDate.string(a.date, timeZone: timeZone)!; // Rides as "cycling" for Claude (Claude, 20 Dec: the 19 Dec ride showed as "other"); the app keeps them as other.
        kind = a.kind == .other && ["cycling", "indoor cycling", "hand cycling"].contains(a.name.lowercased()) ? "cycling" : a.kind.rawValue
        name = a.name
        minutes = (a.minutes * 10).rounded() / 10; km = (a.km * 100).rounded() / 100
        effort = a.effort; effortEstimated = a.effort == nil ? nil : a.effortEstimated
        avgHR = a.avgHR.map { $0.rounded() }; maxHR = a.maxHR.map { $0.rounded() }; calories = a.calories.map { $0.rounded() }
        temperatureC = a.temperatureC; humidity = a.humidity; weatherCondition = a.weatherCondition
        metrics = a.measured
    }

    public init(deleted uid: String, updatedAt: Date = Date()) {
        self.uid = uid; self.updatedAt = SyncDate.string(updatedAt)!; deleted = true
        date = self.updatedAt; kind = "other"; name = ""; minutes = 0; km = 0
    }

    public var fingerprint: String {
        var copy = self
        copy.updatedAt = ""
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return SyncFingerprint.of((try? encoder.encode(copy)) ?? Data())
    }
}

public enum SyncFingerprint {
    /// FNV-1a 64-bit, as hex: enough to notice a change, and the same on every platform.
    public static func of(_ data: Data) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for b in data { h ^= UInt64(b); h = h &* 0x100000001b3 }
        return String(h, radix: 16)
    }
    public static func of(_ text: String) -> String { of(Data(text.utf8)) }
}

/// What to upload: items whose fingerprint changed since the last upload, and tombstones for ones now gone.
public struct SyncPlan<Item>: Sendable where Item: Sendable {
    public var upload: [Item]
    public var deleted: [String]
    /// The fingerprints to remember once the upload succeeds.
    public var fingerprints: [String: String]

    public init(items: [Item], uid: (Item) -> String, fingerprint: (Item) -> String, previous: [String: String]) {
        var now: [String: String] = [:]
        upload = []
        for item in items {
            let id = uid(item), f = fingerprint(item)
            now[id] = f
            if previous[id] != f { upload.append(item) }
        }
        deleted = previous.keys.filter { now[$0] == nil }.sorted()
        fingerprints = now
    }
}

/// One item of the app's library as uploaded for Claude (worker/src/library.ts): an exercise or a piece of equipment
/// by uid, a planned day by its date, a setting by its name.
public struct SyncLibraryItem: Codable, Equatable, Sendable {
    public var kind: String
    public var key: String
    public var doc: [String: JSONValue]
    public var deleted: Bool?

    public init(kind: String, key: String, doc: [String: JSONValue], deleted: Bool? = nil) {
        self.kind = kind; self.key = key; self.doc = doc; self.deleted = deleted
    }

    /// Identity across kinds: a day and an exercise can't share a key, but say so anyway.
    public var uid: String { "\(kind)/\(key)" }

    public var fingerprint: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return SyncFingerprint.of((try? encoder.encode(self)) ?? Data())
    }

    /// A tombstone: gone from the app.
    public init(deleted uid: String) {
        let parts = uid.split(separator: "/", maxSplits: 1).map(String.init)
        kind = parts.first ?? ""; key = parts.count > 1 ? parts[1] : ""; doc = [:]; deleted = true
    }
}

/// One edit Claude made to a logged workout (worker/src/edits.ts). Orders in exercise keys are 1-based positions.
public struct SyncChange: Codable, Equatable, Sendable, Identifiable {
    /// workout, exercise (in a workout) and set edit a workout; exerciseDef (the library's exercise), equipment, day
    /// (planned on the calendar) and setting edit the library (James, 18 Dec). Anything newer is skipped, not fatal.
    public enum Target: String, Codable, Sendable {
        case workout, exercise, set, exerciseDef, equipment, gym, day, setting, swimPlan, swimLog, unknown
        public init(from decoder: Decoder) throws { self = Target(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown }
    }
    public enum Op: String, Codable, Sendable {
        case update, insert, delete, unknown
        public init(from decoder: Decoder) throws { self = Op(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown }
    }

    /// Library changes carry this in place of a workout uid.
    public static let library = "library"
    public var isLibrary: Bool { workoutUid == Self.library }

    public var seq: Int
    public var workoutUid: String
    public var target: Target
    public var targetKey: String
    public var op: Op
    public var before: [String: JSONValue]?
    public var after: [String: JSONValue]?
    public var reason: String?
    public var undoes: Int?
    public var createdAt: String?

    public var id: Int { seq }

    public init(seq: Int, workoutUid: String, target: Target, targetKey: String, op: Op, before: [String: JSONValue]?,
                after: [String: JSONValue]?, reason: String? = nil, undoes: Int? = nil, createdAt: String? = nil) {
        self.seq = seq; self.workoutUid = workoutUid; self.target = target; self.targetKey = targetKey; self.op = op
        self.before = before; self.after = after; self.reason = reason; self.undoes = undoes; self.createdAt = createdAt
    }

    /// Block and exercise positions (1-based) from a key like "b2e1".
    public static func exercisePosition(_ key: String) -> (block: Int, exercise: Int)? {
        let parts = key.dropFirst().split(separator: "e")
        guard key.hasPrefix("b"), parts.count == 2, let b = Int(parts[0]), let e = Int(parts[1]) else { return nil }
        return (b, e)
    }

    /// For insert and delete: where the set goes, and the set itself.
    public var placedSet: (block: Int, exercise: Int, set: SyncSet)? {
        guard let v = op == .insert ? after : before, let b = v["blockOrder"]?.int, let e = v["exerciseOrder"]?.int,
              let s = v["set"], let data = try? JSONEncoder().encode(s), let set = try? JSONDecoder().decode(SyncSet.self, from: data)
        else { return nil }
        return (b, e, set)
    }

    /// The change that undoes this one (as the Worker's inverse()).
    public var inverse: SyncChange {
        SyncChange(seq: 0, workoutUid: workoutUid, target: target, targetKey: targetKey,
                   op: op == .insert ? .delete : op == .delete ? .insert : .update, before: after, after: before,
                   reason: "undo", undoes: seq)
    }

    /// One line for the app's list of Claude's edits.
    public var summary: String {
        func show(_ v: JSONValue?) -> String {
            switch v {
            case .none, .some(.null): return "blank"
            case .some(.number(let d)): return PlanParser.format(d)
            case .some(.string(let s)): return "\"\(s)\""
            case .some(.bool(let b)): return b ? "yes" : "no"
            case .some(.array(let a)): return a.compactMap(\.string).joined(separator: ", ")
            case .some(.object): return "…"
            }
        }
        let thing: String = {
            switch target {
            case .exerciseDef: return "exercise"
            case .equipment: return "equipment"
            case .gym: return "gym"
            default: return ""
            }
        }()
        switch (target, op) {
        case (.exercise, .delete): return "Took \(before?["exercise"]?.object?["name"]?.string ?? "an exercise") out"
        case (.exercise, .insert): return "Put \(after?["exercise"]?.object?["name"]?.string ?? "an exercise") back"
        case (.day, .insert), (.day, .update): return "Planned \(targetKey): \(after?["doc"]?.object?["plan"]?.string ?? after?["plan"]?.string ?? "")"
        case (.day, .delete): return "Cleared the plan for \(targetKey)"
        case (.exerciseDef, .update) where after?["mergeFrom"] != nil:
            return "Merged \(show(after?["mergeFrom"])) into this exercise"
        case (.exerciseDef, .update) where after?["splitMerge"] != nil: return "Split the merged exercise back"
        case (.exerciseDef, .insert), (.equipment, .insert), (.gym, .insert): return "Added \(thing) \(after?["doc"]?.object?["name"]?.string ?? "")"
        case (.exerciseDef, .delete), (.equipment, .delete), (.gym, .delete): return "Deleted \(thing) \(before?["doc"]?.object?["name"]?.string ?? "")"
        case (.setting, .insert): return "\(targetKey) → \(show(after?["doc"]?.object?["value"]))"
        case (.swimPlan, .insert): return "Planned a swim for \(after?["doc"]?.object?["date"]?.string ?? "")"
        case (.swimPlan, .update): return "Changed the swim plan" + (after?["date"]?.string.map { " for \($0)" } ?? "")
        case (.swimPlan, .delete): return "Deleted the swim plan for \(before?["doc"]?.object?["date"]?.string ?? "")"
        case (.swimLog, _): return "Changed a swim's sections"
        case (_, .unknown), (.unknown, _): return "An edit this version of the app can't show"
        default: break
        }
        switch op {
        case .insert: return "Added a set"
        case .delete: return "Deleted a set"
        case .unknown: return ""
        case .update:
            if target == .workout, after?["deleted"]?.bool == true { return "Deleted the workout" }
            if target == .workout, after?["deleted"]?.bool == false { return "Restored the workout" }
            return (after ?? [:]).keys.sorted().map { "\($0) \(show(before?[$0])) → \(show(after?[$0]))" }.joined(separator: ", ")
        }
    }
}

/// A plan Claude saved, waiting in the Worker until the app imports or dismisses it.
public struct SyncPlanOffer: Codable, Equatable, Sendable, Identifiable {
    public var planId: String
    public var name: String?
    public var workoutDate: String?
    public var note: String?
    public var csv: String
    public var id: String { planId }

    enum CodingKeys: String, CodingKey {
        case planId = "plan_id", name, workoutDate = "workout_date", note, csv
    }

    public init(planId: String, name: String?, workoutDate: String?, note: String?, csv: String) {
        self.planId = planId; self.name = name; self.workoutDate = workoutDate; self.note = note; self.csv = csv
    }

    /// Offered on its day, or any day if it has none.
    public func isFor(day: String) -> Bool { workoutDate == nil || workoutDate == day }
}
