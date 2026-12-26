import Foundation

/// The files the app keeps up to date in the user's chosen export location (spec sections 6, 11 and 14).
public enum ExportFile: String, CaseIterable, Sendable, Identifiable {
    case legacy, history, context, backup
    public var id: Self { self }

    public var fileName: String {
        switch self {
        case .legacy: "WorkoutExport.csv"
        case .history: "GymApp_History_v1.csv"
        case .context: "GymApp_Context.md"
        case .backup: "GymApp_Backup.json"
        }
    }

    /// The first characters of a file this app wrote, so a picked file is only ever overwritten if it's blank,
    /// this app's own, or (legacy only) a FitBod export that the app's history fully covers.
    public func isOwnContent(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}")))
        switch self {
        case .legacy: return t.isEmpty || t.hasPrefix(FitBod.columns.joined(separator: ","))
        case .history: return t.isEmpty || t.hasPrefix("FormatVersion,")
        case .context: return t.isEmpty || t.hasPrefix(ContextPack.title)
        case .backup: return t.isEmpty || Backup.isBackup(t)
        }
    }
}

// MARK: Legacy WorkoutExport.csv

public extension FitBod {
    /// FitBod's layout and order: newest session first, sets in the order done.
    static func legacyExport(_ workouts: [WorkoutRecord], library: ExerciseLibrary = ExerciseLibrary()) -> String {
        let done = workouts.filter { $0.status == .completed }
            .sorted { ($0.startedAt ?? .distantPast) > ($1.startedAt ?? .distantPast) }
        return write(rows(from: done.map(\.inExecutionOrder), library: library))
    }

    /// Sessions in `existing` (a FitBod export) that the app's history doesn't fully contain, so overwriting the
    /// file would lose them. Compared by session timestamp, exercise and set count. Sessions in `written` came from
    /// the app's own last write of the file: an edited or deleted app workout is not a FitBod session to keep.
    static func missingSessions(in existing: [FitBodRow], from export: [FitBodRow], written: Set<String> = []) -> [String] {
        func counts(_ rows: [FitBodRow]) -> [String: [String: Int]] {
            rows.reduce(into: [:]) { $0[$1.date, default: [:]][$1.exercise, default: 0] += 1 }
        }
        let have = counts(export)
        return counts(existing).filter { date, exercises in
            !written.contains(date) && exercises.contains { name, n in (have[date]?[name] ?? 0) < n }
        }.keys.sorted(by: >)
    }

    /// "2026-12-11 16:40: Lat Pulldown x3, Cable Row x2", for a warning about a session that would be lost.
    static func describeSession(_ date: String, in rows: [FitBodRow]) -> String {
        var order: [String] = []
        var counts: [String: Int] = [:]
        for row in rows where row.date == date {
            if counts[row.exercise] == nil { order.append(row.exercise) }
            counts[row.exercise, default: 0] += 1
        }
        return "\(date.prefix(16)): " + order.map { "\($0) x\(counts[$0]!)" }.joined(separator: ", ")
    }
}

public extension WorkoutRecord {
    /// Blocks in order; supersets and circuits round by round (the order the sets were done).
    var inExecutionOrder: WorkoutRecord {
        var copy = self
        copy.blocks = blocks.map { b in
            guard b.kind != .single else { return b }
            var flat = b
            let rounds = Set(b.exercises.flatMap { $0.sets.map(\.roundNo) }).sorted()
            // Keep one entry per exercise per round so the legacy rows follow the real order.
            flat.exercises = rounds.flatMap { r in
                b.exercises.compactMap { e -> ExerciseEntry? in
                    let sets = e.sets.filter { $0.roundNo == r }
                    guard !sets.isEmpty else { return nil }
                    var part = e
                    part.sets = sets
                    return part
                }
            }
            return flat
        }
        return copy
    }
}

// MARK: GymApp_History_v1.csv

public enum HistoryCSV {
    public static let columns = [
        "FormatVersion", "ExportedAt", "WorkoutID", "SetID", "Source", "PlanID", "WorkoutName", "WorkoutDate", "EstMinutes",
        "StartedAt", "EndedAt", "SessionRPE", "HealthKitWorkoutID", "WorkoutNote", "Block", "BlockType", "RoundNo", "Order",
        "Exercise", "ExerciseID", "WeightMode", "SideMode", "SetType", "SetNo", "TargetReps", "TargetWeightKg",
        "TargetDurationS", "TargetRIR", "RestS", "Cue", "Progression", "SetStatus", "Reps", "WeightKg", "DurationS",
        "DistanceM", "Level", "LoggedAt", "AvgHR", "MaxHR", "EffortValue", "EffortScale", "FeedbackTags", "ExerciseNote", "Note",
        "RepsRight", "WeightKgRight", "EffortValueRight", "TemperatureC", "HumidityPct", "WeatherCondition",
        // Added 20 Dec (Claude): cadence and the plan's machine targets per set; pain per exercise (on its last row).
        "CadenceRpm", "TargetLevel", "TargetCadenceRpm", "PainScore", "PainNextDay",
    ]

    /// App tags as written in exports (spec section 6).
    public static let tagCodes = ["Pain": "pain", "Reduced range": "reducedROM", "Compensation": "compensation",
                                  "Stopped early": "stoppedEarly", "Good technique": "goodTechnique"]

    static let timeZone = TimeZone(identifier: "Australia/Sydney")!

    public static func timestamp(_ date: Date?) -> String {
        guard let date else { return "" }
        let f = ISO8601DateFormatter()
        f.timeZone = timeZone
        f.formatOptions = [.withInternetDateTime]
        return f.string(from: date)
    }

    static func day(_ date: Date?) -> String {
        guard let date else { return "" }
        var c = Calendar(identifier: .gregorian)
        c.timeZone = timeZone
        let d = c.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", d.year!, d.month!, d.day!)
    }

    /// Completed workouts, oldest first, one row per set in execution order. Effort goes on each exercise's last
    /// completed working set, as RIR (the app's scale).
    public static func write(_ workouts: [WorkoutRecord], exportedAt: Date) -> String {
        let exported = timestamp(exportedAt)
        func num(_ d: Double?) -> String { d.map(PlanParser.format) ?? "" }
        var rows: [[String]] = [columns]
        let done = workouts.filter { $0.status == .completed }
            .sorted { ($0.startedAt ?? .distantPast) < ($1.startedAt ?? .distantPast) }
        for w in done {
            for (bi, block) in w.blocks.enumerated() {
                // (exercise index, set) in execution order.
                var ordered: [(Int, SetRecord)] = []
                if block.kind == .single {
                    for (ei, e) in block.exercises.enumerated() { ordered += e.sets.map { (ei, $0) } }
                } else {
                    let rounds = Set(block.exercises.flatMap { $0.sets.map(\.roundNo) }).sorted()
                    for r in rounds {
                        for (ei, e) in block.exercises.enumerated() { ordered += e.sets.filter { $0.roundNo == r }.map { (ei, $0) } }
                    }
                }
                var setNo: [String: Int] = [:]
                for (ei, s) in ordered {
                    let e = block.exercises[ei]
                    let key = "\(ei)|\(s.kind.rawValue)"
                    setNo[key, default: 0] += 1
                    let firstOfExercise = e.sets.first?.id == s.id
                    let effortSet = e.sets.last { $0.status == .completed && $0.kind == .working }
                    let effort = effortSet?.id == s.id ? e.effortRPE.map { PlanParser.format(10 - $0) } : nil
                    let effortRight = effortSet?.id == s.id ? e.effortRPERight.map { PlanParser.format(10 - $0) } : nil
                    let lastOfExercise = e.sets.last?.id == s.id
                    rows.append([
                        "1", exported, w.id.uuidString, s.id.uuidString, w.source.rawValue, w.planID ?? "", w.name,
                        w.plannedFor ?? day(w.startedAt), w.estimatedMinutes.map(String.init) ?? "",
                        timestamp(w.startedAt), timestamp(w.endedAt), num(w.sessionRPE),
                        w.healthKitWorkoutID?.uuidString ?? "", firstRow(w, bi, ei, s) ? (w.notes ?? "") : "",
                        "\(bi + 1)", block.kind.rawValue, "\(s.roundNo)", "\(ei + 1)",
                        e.exercise, e.exerciseID?.uuidString ?? "", e.weightMode?.rawValue ?? "", e.sideMode?.rawValue ?? "",
                        s.kind.rawValue, "\(setNo[key]!)", s.targetReps?.description ?? "", num(s.targetWeightKg),
                        num(s.targetDurationS), s.targetRIR.map(String.init) ?? "", s.restS.map(String.init) ?? "",
                        firstOfExercise ? (e.cue ?? "") : "", firstOfExercise ? (e.progression ?? "") : "",
                        s.status.rawValue, s.reps.map(String.init) ?? "", num(s.weightKg), num(s.durationS), num(s.distanceM),
                        num(s.resistanceLevel), timestamp(s.loggedAt), num(s.avgHR), num(s.maxHR), effort ?? "", effort == nil ? "" : "RIR",
                        lastOfExercise ? e.feedbackTags.map { tagCodes[$0] ?? $0 }.joined(separator: ";") : "",
                        lastOfExercise ? (e.notes ?? "") : "", s.note ?? "",
                        s.repsRight.map(String.init) ?? "", num(s.weightKgRight), effortRight ?? "",
                        firstRow(w, bi, ei, s) ? num(w.temperatureC.map { ($0 * 10).rounded() / 10 }) : "",
                        firstRow(w, bi, ei, s) ? num(w.humidity.map { ($0 * 100).rounded() }) : "",
                        firstRow(w, bi, ei, s) ? (w.weatherCondition ?? "") : "",
                        num(s.cadenceRpm), num(s.targetLevel),
                        s.targetCadenceMaxRpm.map { num(s.targetCadenceRpm) + "-" + num($0) } ?? num(s.targetCadenceRpm),
                        lastOfExercise ? (e.painScore.map(String.init) ?? "") : "",
                        lastOfExercise ? (e.painNextDay.map(String.init) ?? "") : "",
                    ])
                }
            }
        }
        return CSV.write(rows)
    }

    private static func firstRow(_ w: WorkoutRecord, _ bi: Int, _ ei: Int, _ s: SetRecord) -> Bool {
        bi == 0 && ei == 0 && w.blocks.first?.exercises.first?.sets.first?.id == s.id
    }
}

// MARK: GymApp_Context.md

public enum ContextPack {
    public static let title = "# Gym context pack"

    public struct Input: Sendable {
        public var exportedAt: Date
        public var equipment: [Equipment]
        public var library: ExerciseLibrary
        public var workouts: [WorkoutRecord]
        public var contextLog: (name: String, modified: Date?)?
        /// Workouts from Apple Health other than the app's own; nil when Health isn't connected.
        public var cardio: [Activity]?
        /// Days James has planned on the calendar, by day key ("2026-12-14").
        public var planned: [String: DayPlan]
        /// A short note on a day ("physio 8 am"), by day key (Claude, 19 Dec).
        public var dayNotes: [String: String] = [:]
        /// Weekly working-set targets per muscle (Claude, 20 Dec).
        public var setTargets: [Muscle: WeeklySets.Target] = [:]
        /// Swims planned and logged in sections (James, 23 Dec).
        public var swims = SwimBook()
        /// Past days James set by hand, by day key (23 Dec).
        public var dayEdits: [String: DayPlan] = [:]

        public init(exportedAt: Date, equipment: [Equipment], library: ExerciseLibrary, workouts: [WorkoutRecord],
                    contextLog: (name: String, modified: Date?)? = nil, cardio: [Activity]? = nil, planned: [String: DayPlan] = [:],
                    dayNotes: [String: String] = [:], setTargets: [Muscle: WeeklySets.Target] = [:],
                    dayEdits: [String: DayPlan] = [:], swims: SwimBook = SwimBook()) {
            self.exportedAt = exportedAt; self.equipment = equipment; self.library = library; self.workouts = workouts
            self.contextLog = contextLog; self.cardio = cardio; self.planned = planned; self.dayNotes = dayNotes
            self.setTargets = setTargets; self.dayEdits = dayEdits; self.swims = swims
        }
    }

    /// One line per piece, grouped by gym when there's more than one, with setups, plates and details.
    public static func equipmentLines(_ equipment: [Equipment]) -> [String] {
        let gyms = equipment.map { $0.gym ?? "" }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        var out: [String] = []
        for g in gyms {
            if gyms.count > 1 { out.append("### \(g.isEmpty ? "Gym" : g)") }
            for e in equipment where (e.gym ?? "") == g {
                var line = "- \(e.name)"
                let kg = e.loads
                if !kg.isEmpty { line += ": \(loads(kg)) kg" + (e.effectiveLoading == .pairs ? " per hand (pairs)" : "") }
                if e.effectiveLoading == .plates, let p = e.plateKg { line += " (plates \(loads(p)) kg a pair, bar \(PlanParser.format(e.barKg ?? 0)) kg)" }
                let about = [e.brand, e.model].compactMap { $0 }.joined(separator: " ")
                if !about.isEmpty { line += ". \(about)" }
                if let c = e.connectivity, !c.isEmpty { line += ". Connects: \(c)" }
                if let r = e.forceRatio, abs(r - 1) > 0.01 {
                    line += ". About \(PlanParser.format((r * 100).rounded() / 100)) kg at the handle or plate per stack kg (loads above are stack numbers)"
                }
                if let setups = e.setups, !setups.isEmpty {
                    line += ". Setups: " + setups.map { s in
                        var t = s.name
                        var bits: [String] = []
                        if !s.accessories.isEmpty { bits.append(s.accessories.joined(separator: ", ")) }
                        if let x = s.settings, !x.isEmpty { bits.append(x) }
                        if let k = s.availableKg, !k.isEmpty { bits.append("\(loads(k)) kg") }
                        if !bits.isEmpty { t += " (\(bits.joined(separator: "; ")))" }
                        return t
                    }.joined(separator: ", ")
                }
                if let n = e.notes, !n.isEmpty { line += ". \(n)" }
                out.append(line)
            }
        }
        return out
    }

    public static func markdown(_ input: Input) -> String {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = HistoryCSV.timeZone
        let done = input.workouts.filter { $0.status == .completed && $0.startedAt != nil }
            .sorted { $0.startedAt! > $1.startedAt! }
        let now = input.exportedAt
        var out: [String] = [title, ""]
        out.append("- Generated: \(HistoryCSV.timestamp(now)) by the gym app.")
        out.append("- Latest workout in the data: \(HistoryCSV.timestamp(done.first?.startedAt)) (\(done.first?.source == .fitbod ? "FitBod" : "gym app")).")
        if let cardio = input.cardio {
            out.append("- Latest Apple Health workout: " + (cardio.map(\.date).max().map(HistoryCSV.timestamp) ?? "none in the last year") + ".")
        }
        out.append("Daily weight, HRV, resting heart rate and sleep from Apple Health: the get_recovery tool.")
        out.append("Generated data only. Training phase, goals and injury history live in your context log, which stays the authority.")
        // The log moved to a Google Doc (James, 18 Dec): name it, with no file date that goes stale.
        out.append("Context log: the Google Doc \"Health and Workout Context Log\" in Google Drive, Personal AI › Health and Workout.")

        out += ["", "## Gym equipment", "", "Only these loads exist. Pairs (dumbbells) are per hand. A setup uses its piece's loads unless it lists its own.", ""]
        out += equipmentLines(input.equipment)

        // Performances per exercise, newest first.
        var performances: [String: [(date: Date, entry: ExerciseEntry)]] = [:]
        for w in done {
            for e in w.blocks.flatMap(\.exercises) where e.sets.contains(where: { $0.status == .completed }) {
                let key = input.library.match(e.exercise)?.name ?? e.exercise
                if let i = performances[key]?.firstIndex(where: { $0.date == w.startedAt! }) {
                    performances[key]![i].entry.sets += e.sets   // ramp block and superset of one exercise
                    performances[key]![i].entry.effortRPE = e.effortRPE ?? performances[key]![i].entry.effortRPE
                } else {
                    performances[key, default: []].append((w.startedAt!, e))
                }
            }
        }
        let recentCutoff = c.date(byAdding: .month, value: -6, to: now)!
        let recent = input.library.exercises.filter { ($0.preference != .avoid) && (performances[$0.name]?.first?.date ?? .distantPast) >= recentCutoff }
            .sorted { performances[$0.name]!.first!.date > performances[$1.name]!.first!.date }
        out += ["", "## Exercises done in the last 6 months", "",
                "Newest first. Recent = up to the last 4 sessions (working sets as kg x reps; RIR when recorded).", ""]
        for x in recent {
            var line = "- **\(x.name)**"
            var facts: [String] = []
            if let o = x.equipmentOptions, o.count > 1 {
                // A way's own preference and precautions, beside it (Claude, 19 Dec).
                facts.append("with " + o.map { o in
                    let own = [o.preference.map(\.rawValue), o.precautions.map { $0.replacingOccurrences(of: "\n", with: " ") }].compactMap { $0 }
                    return o.label + (own.isEmpty ? "" : " [\(own.joined(separator: ": "))]")
                }.joined(separator: " or "))
            }
            else if !x.equipmentNames.isEmpty { facts.append(x.equipmentNames.joined(separator: ", ")) }
            if !x.aliases.isEmpty { facts.append("also called " + x.aliases.prefix(4).joined(separator: ", ")) }
            if let m = x.weightMode { facts.append(m.rawValue) }
            if x.sideMode == .eachSide { facts.append("reps per side") }
            if !x.primaryMuscles.isEmpty { facts.append(x.primaryMuscles.map(\.displayName).joined(separator: ", ")) }
            if let p = x.preference, p != .preferred { facts.append("\(p.rawValue) priority") }
            if !facts.isEmpty { line += " (\(facts.joined(separator: "; ")))" }
            out.append(line)
            let perf = performances[x.name]!.prefix(4).map { p -> String in
                let working = p.entry.sets.filter { $0.status == .completed && $0.kind == .working }
                let sets = working.isEmpty ? p.entry.sets.filter { $0.status == .completed } : working
                let rir = p.entry.effortRPE.map { " RIR \(PlanParser.format(10 - $0))" } ?? ""
                let with = p.entry.equipment.map { " (\($0))" } ?? ""
                return "\(HistoryCSV.day(p.date))\(with) \(WorkoutSummary.group(sets))\(rir)"
            }
            out.append("  - Recent: " + perf.joined(separator: " · "))
            if let pre = x.precautions, !pre.isEmpty { out.append("  - Precaution: \(pre)") }
            // Claude, 20 Dec: one progression state and a "next time" every plan follows.
            if let p = x.progression, !p.line.isEmpty { out.append("  - Progression: \(p.line)") }
            if let n = x.nextTime, !n.isEmpty { out.append("  - Next time (the next plan must do this): \(n)") }
            if let s = x.setup, !s.isEmpty { out.append("  - Setup: \(s.replacingOccurrences(of: "\n", with: " "))") }
        }

        let stalls = recent.compactMap { x in Stalls.check(x, sessions: performances[x.name]!, equipment: input.equipment, now: now) }
        if !stalls.isEmpty {
            out += ["", "## Stalled exercises", "",
                    "The same top set for 3+ sessions, or at the heaviest load the gym has for that way. Only these options exist here.", ""]
            let (shown, rest) = Stalls.ranked(stalls)
            out += Stalls.lines(shown)
            // Named, not just counted (Claude, 20 Dec: "6 more holding steady" read as not stalled).
            if !rest.isEmpty {
                out.append("- Also stalled, for fewer sessions: " + rest.map(\.exercise).joined(separator: ", ")
                           + ". Deal with the stalled exercises above first.")
            }
        }
        // How long things take him (Claude, 20 Dec: estimates from his real time per set and changeover).
        let pace = DurationModel.learn(input.workouts.filter { ($0.startedAt ?? .distantPast) >= now.addingTimeInterval(-183 * 86400) })
        out += ["", "## How long his workouts take", "",
                "From his own logged sets, last 6 months: each set takes about \(Int(pace.sameDefault.rounded())) s on top of the planned "
                + "rest when it's the same exercise again, and \(Int(pace.changeDefault.rounded())) s when it's a new exercise (setting "
                + "up weights, the app, gloves). Use these for EstMinutes; the app replaces it with its own estimate when he starts.", ""]
        let timed = done.filter { $0.source == .app && $0.estimatedMinutes != nil && $0.endedAt != nil }.prefix(6)
        for w in timed {
            let actual = Int((w.endedAt!.timeIntervalSince(w.startedAt!) / 60).rounded())
            out.append("- \(HistoryCSV.day(w.startedAt)) \(w.name): planned \(w.estimatedMinutes!) min, took \(actual) min")
        }
        // Indoor cardio sets with the machine's level and cadence, so Zone 2 can be compared over time (Claude, 20 Dec).
        var machine: [String] = []
        for w in done.prefix(40) where w.source != .fitbod {
            for e in w.blocks.flatMap(\.exercises) {
                guard let ref = input.library.match(e.exercise), ExerciseClass(ref).region == .cardio else { continue }
                for s in e.sets where s.status == .completed && (s.durationS ?? 0) > 0 {
                    let parts = [Optional("\(Int((s.durationS! / 60).rounded())) min"), RideLog(s.ride)?.levelText(duration: s.durationS!) ?? s.resistanceLevel.map { "level \(PlanParser.format($0))" },
                                 s.cadenceRpm.map { "\(Int($0.rounded())) rpm" }, s.distanceM.map { String(format: "%.2f km", $0 / 1000) },
                                 s.avgHR.map { "avg HR \(Int($0.rounded()))" }].compactMap { $0 }
                    machine.append("- \(HistoryCSV.day(w.startedAt)) \(ref.name)" + (e.equipment.map { " (\($0))" } ?? "") + ": " + parts.joined(separator: ", "))
                }
            }
        }
        if !machine.isEmpty {
            out += ["", "## Cardio machine sets", "", "Timed sets on bikes and rowers logged in the app, newest first, with the level and "
                    + "cadence he logged (plan them with TargetLevel and TargetCadenceRpm).", ""]
            out += machine.prefix(15)
        }
        let pairs = SupersetHistory.lines(input.workouts, now: now)
        if !pairs.isEmpty {
            out += ["", "## Supersets, last 8 weeks", "",
                    "Each pairing he's done, how often every set got done, and how long it took. Keep what works; the app warns "
                    + "about shared dumbbells or one stack with two setups when a plan is saved (save_plan warnings).", ""]
            out += pairs
        }
        // Pain watch (Claude, 20 Dec): the last 14 days per exercise, during (0-10) and the next morning.
        let pain = PainLog.watch(input.workouts, library: input.library.exercises, now: now, calendar: c)
        if !pain.isEmpty {
            out += ["", "## Pain watch", "",
                    "Exercises tagged Pain, scored, or pain-tracked (library painTracked) in the last 14 days, oldest to newest: "
                    + "score during, then the next morning. The physio's limit is 2-3/10: back off anything flagged OVER or RISING "
                    + "(scores going up session to session).", ""]
            out += pain
        }
        out += ["", "## Working sets per muscle, last 7 days", "",
                "Completed working sets: primary muscles count 1, secondary 0.5. Targets are his, set in the app or with edit_library "
                + "(setting weeklySetTargets).", ""]
        out += WeeklySets.lines(WeeklySets.compute(input.workouts, library: input.library, targets: input.setTargets, now: now))

        // Set to Avoid in the app, with his reason when he gave one in the exercise's notes (James, 18 Dec). The
        // Worker reads this list to turn back a plan that includes one.
        let avoided = input.library.exercises.filter { $0.preference == .avoid }.sorted { $0.name < $1.name }
        if !avoided.isEmpty {
            out += ["", "## Avoided exercises", "", "He has set these to Avoid. Never put them in a plan; pick an alternative for the same muscles.", ""]
            for x in avoided {
                let why = x.notes.map { $0.replacingOccurrences(of: "\n", with: " ") }.flatMap { $0.isEmpty ? nil : $0 }
                let today = DayPlan.key(now, calendar: c)
                let review = x.reviewOn.map { $0 <= today ? " (review was due \($0): ask him whether it still applies)" : " (review \($0))" } ?? ""
                out.append("- \(x.name)\(review)" + (why.map { ": \($0)" } ?? ""))
            }
        }

        // What Claude's 19 Dec review found by hand, found each time: names that clash, ways no gym can do.
        let clashes = ExerciseLibrary.clashes(input.library.exercises)
        let have = Set(input.equipment.flatMap { e in [e.name] + (e.aliases ?? []) + (e.setups ?? []).map(\.name) }.map(ExerciseLibrary.clashKey))
        // Only those he does or can pick between: the long tail of FitBod's library would bury it.
        let notGear: Set<String> = ["mobility", "bodyweight", "none", "noequipment"]
        let checked = input.library.exercises.filter { x in recent.contains { $0.name == x.name } || (x.equipmentOptions?.count ?? 0) > 1 }
        let missing = checked.compactMap { x -> String? in
            let gone = Set(x.options.flatMap(\.equipment).filter { !have.contains(ExerciseLibrary.clashKey($0)) && !notGear.contains(ExerciseLibrary.clashKey($0)) })
            return gone.isEmpty || have.isEmpty ? nil : "- \(x.name): no gym has \(gone.sorted().joined(separator: ", "))"
        }
        // Review dates that have come (Claude, 20 Dec): ask him, then clear or move the date.
        let dueOn = DayPlan.key(now, calendar: c)
        let due = input.library.exercises.filter { ($0.reviewOn ?? "9999") <= dueOn }.sorted { $0.name < $1.name }
            .map { "- \($0.name): review was due \($0.reviewOn!)\($0.preference.map { " (\($0.rawValue))" } ?? ""): ask him whether it still applies, then set reviewOn to null or a new date." }
        if !clashes.isEmpty || !missing.isEmpty || !due.isEmpty {
            out += ["", "## Library checks", ""]
            out += clashes.map { "- \($0.0) and \($0.1) share the name \"\($0.2)\": set preferences on both, or rename one." }
            out += missing
            out += due
        }

        let others = input.library.exercises.filter { x in !recent.contains { $0.name == x.name } }.sorted { $0.name < $1.name }
        out += ["", "## Other exercises in the library", "",
                "Name, then preference and the last time done. Avoid = never suggest; low = only with a reason.", ""]
        for x in others {
            var facts: [String] = []
            if let p = x.preference { facts.append(p.rawValue) }
            if let last = performances[x.name]?.first?.date { facts.append("last \(HistoryCSV.day(last))") } else { facts.append("never logged") }
            if let pre = x.precautions, !pre.isEmpty { facts.append("precaution: \(pre)") }
            out.append("- \(x.name) (\(facts.joined(separator: "; ")))")
        }

        let fourWeeks = c.date(byAdding: .day, value: -28, to: now)!
        out += ["", "## Workouts in the last 4 weeks", ""]
        let lastFour = done.filter { $0.startedAt! >= fourWeeks }
        if lastFour.isEmpty { out.append("None logged.") }
        for w in lastFour {
            let s = WorkoutSummary(record: w, library: input.library)
            out += s.text(calendar: c).split(separator: "\n").enumerated().map { i, l in i == 0 ? "- \(l)" : "  - \(l)" }
        }

        let activities = DayEdits.apply(input.dayEdits, to: done.compactMap(Activity.init(workout:)) + (input.cardio ?? []), calendar: c)
        let cycle = CycleStatus.compute(activities, today: now, calendar: c)
        out += ["", "## 3-on/1-off cycle", "",
                "Rolling check: any four days in a row should hold at least three active days; after three active days "
                + "in a row the next day is a rest day. "
                + "Active = a gym workout, any run, swim or football, a walk over 10 km, or other exercise from 20 minutes.", "",
                "- Now: \(cycle.summary).",
                "- Streak: \(cycle.streak) \(cycle.streak == 1 ? "day" : "days") in a row meeting it (longest \(cycle.longest))."]
        let edited = DayEdits.lines(input.dayEdits, since: fourWeeks, calendar: c)
        if !edited.isEmpty {
            out += ["", "Days James set by hand in the last 4 weeks. They stand in for that day's workouts in the cycle:", ""] + edited
        }
        let upcoming = (0..<14).compactMap { i -> String? in
            let d = c.date(byAdding: .day, value: i, to: c.startOfDay(for: now))!
            let k = DayPlan.key(d, calendar: c)
            let note = input.dayNotes[k].map { " (\($0))" } ?? ""
            if let p = input.planned[k] { return "- \(HistoryCSV.day(d)): \(p.label)\(note)" }
            return input.dayNotes[k].map { "- \(HistoryCSV.day(d)): \($0)" }
        }
        if !upcoming.isEmpty {
            out += ["", "## Planned days", "", "What James has planned on the app's calendar for the next two weeks. Plan workouts to fit.", ""]
            out += upcoming
            var done: [Date: Bool] = [:]
            for a in activities where a.counts { done[c.startOfDay(for: a.date)] = true }
            out += DayPlan.warnings(plans: input.planned, done: done, from: now, calendar: c).map { "- Note: " + $0 }
        }

        out += ["", "## Muscle recovery", "",
                "Estimated from the last 7 days of working sets (primary muscles count 1, secondary 0.5; easy sets and cardio "
                + "machines less), fading over about 2 days for large muscles and 1.5 for small ones. Least recovered first.", ""]
        out += Recovery.lines(Recovery.compute(input.workouts, library: input.library, now: now, cardio: input.cardio ?? []), now: now, calendar: c)
        let neglected = Neglect.lines(Neglect.compute(input.workouts, library: input.library, now: now))
        if !neglected.isEmpty {
            out += ["", "## Neglected lately", "",
                    "Muscles trained well under their usual amount: the last 14 days against the 8 weeks before. Consider working them in.", ""]
            out += neglected
        }
        let feedback = PlanFeedback.lines(input.workouts, now: now)
        if !feedback.isEmpty {
            out += ["", "## How James adjusts planned workouts, last 8 weeks", "",
                    "Where what he did differed from the plan, per exercise. Use it to set weights, reps, rests and RIR he'll "
                    + "actually follow; his own exercise notes are in the history.", ""]
            out += feedback
        }
        if let cardio = input.cardio {
            let twoWeeks = c.date(byAdding: .day, value: -14, to: now)!
            let recentCardio = cardio.filter { $0.date >= twoWeeks && $0.kind != .gym }.sorted { $0.date > $1.date }
            out += ["", "## Cardio from Apple Health, last 14 days", ""]
            out += recentCardio.isEmpty ? ["None."] : recentCardio.map { "- " + $0.line(calendar: c) }
        }

        out += input.swims.contextLines(today: DayPlan.key(now, calendar: c), calendar: c)

        out += ["", "## Known gaps", ""]
        if input.cardio == nil { out.append("- Apple Health isn't connected, so the cycle counts gym days (and FitBod runs and walks) only.") }
        out += [
                "- FitBod history has no gym, effort or feedback, and its supersets show as separate exercises.",
                "", "## Plan format (CSV FormatVersion 1)", ""]
        out += PlanFormat.rules.map { "- " + $0 }
        out += ["", "Example:", "", "```csv", PlanFormat.example, "```", "",
                "## Reading the history", "",
                "- GymApp_History_v1.csv has every completed workout, one row per set, oldest first: the plan columns plus "
                    + "SetStatus, Reps, WeightKg, DurationS, DistanceM, LoggedAt, AvgHR and MaxHR for what was actually done.",
                "- SessionRPE (1-10) is on every row of its workout. EffortValue is the RIR recorded once per exercise after its "
                    + "last working set, written on that set's row (EffortScale RIR); it describes how close to failure that "
                    + "last set was. Blank means not recorded: don't infer it.",
                "- FeedbackTags (pain, reducedROM, compensation, stoppedEarly, goodTechnique) and ExerciseNote are on the "
                    + "exercise's last row; Note is per set; WorkoutNote is on the workout's first row.",
                "- Volume = weight × reps, doubled for perSide weights or eachSide reps (see WeightMode and SideMode).",
                "- eachSide exercises are usually logged once for both sides. When logged side by side, Reps, WeightKg and "
                    + "EffortValue are the left side and RepsRight, WeightKgRight and EffortValueRight the right; volume then "
                    + "adds the two sides instead of doubling.",
                "- TemperatureC, HumidityPct and WeatherCondition are the outside weather where the workout was, when it started, on the "
                    + "workout's first row (from the app's workouts only).",
                "- Source fitbod rows come from FitBod: no gym, effort or feedback, and supersets appear as separate exercises."]
        return out.joined(separator: "\n") + "\n"
    }

    /// "5-35 by 5, 45-125 by 10" style ranges.
    public static func loads(_ kg: [Double]) -> String {
        var runs: [(start: Double, end: Double, step: Double?)] = []
        for v in kg.sorted() {
            if var last = runs.last {
                let step = v - last.end
                if last.step == nil || abs(last.step! - step) < 0.001 {
                    last.end = v; last.step = step; runs[runs.count - 1] = last; continue
                }
            }
            runs.append((v, v, nil))
        }
        return runs.map { r in
            let f = PlanParser.format
            if r.start == r.end { return f(r.start) }
            if let step = r.step, r.end - r.start > step + 0.001 { return "\(f(r.start))-\(f(r.end)) by \(f(step))" }
            return "\(f(r.start)), \(f(r.end))"
        }.joined(separator: ", ")
    }
}

public extension WorkoutSummary {
    /// A summary from an exported record (no PRs or "vs last": the pack lists recent sessions instead).
    init(record w: WorkoutRecord, library: ExerciseLibrary) {
        self.init(name: w.source == .fitbod ? "" : w.name, startedAt: w.startedAt, endedAt: w.endedAt,
                  sessionRPE: w.sessionRPE, notes: w.notes, estimatedMinutes: w.estimatedMinutes,
                  exercises: w.blocks.enumerated().flatMap { bi, block in block.exercises.map { e in
            let ref = library.match(e.exercise)
            return Exercise(name: e.exercise, primaryMuscles: ref?.primaryMuscles ?? [], sets: e.sets,
                            effortRPE: e.effortRPE, tags: e.feedbackTags, notes: e.notes,
                            volumeFactor: volumeFactor(e.weightMode ?? ref?.weightMode, e.sideMode ?? ref?.sideMode),
                            group: block.kind == .single || !e.sets.contains { $0.kind == .working }
                                ? nil : "\(block.kind.rawValue.capitalized) \(bi + 1)",
                            effortRPERight: e.effortRPERight)
        } })
        temperatureC = w.temperatureC
        humidity = w.humidity
        weatherCondition = w.weatherCondition
    }
}

// MARK: Prompt snippet (spec section 7)

public enum PromptSnippet {
    public static func text(equipment: [Equipment]) -> String {
        let loads = equipment.filter { !$0.loads.isEmpty }
            .map { "\($0.name): \(ContextPack.loads($0.loads)) kg\($0.effectiveLoading == .pairs ? " per hand" : "")" }
        return """
        When I ask for a gym routine, give me the usual table, then the same plan as CSV in a single code block for my gym \
        app. Use only exercise names from my context pack (GymApp_Context.md) and only these loads: \(loads.joined(separator: "; ")). \
        Put one short cue and one progression target on the first row of each exercise. The table and the CSV must agree.

        CSV rules:
        \(PlanFormat.rules.map { "- " + $0 }.joined(separator: "\n"))

        Example:
        ```csv
        \(PlanFormat.example)
        ```
        """
    }
}
