import Foundation

/// The 19 Dec library rework (James): exercises no longer carry their equipment in the name. Exercises that differ
/// only by equipment become one ("Machine Bench Press", "Dumbbell Bench Press", "Barbell Bench Press" → "Bench
/// Press"), done with any of their equipment, picked when logging. Old names stay as other names ("also known as"),
/// so plans and history still match. Also adds the exercises on the cable machine's charts and the speed bag.
public enum LibraryRework {
    /// What the store keeps beside an exercise done several ways, as one JSON field (CloudKit-safe): its options,
    /// which old name means which, and the exercises it was merged from, so a merge can be split back.
    public struct Variants: Codable, Equatable, Sendable {
        public var options: [EquipmentOption]?
        public var byName: [String: String]?
        public var mergedFrom: [ExerciseRef]?

        public init(options: [EquipmentOption]? = nil, byName: [String: String]? = nil, mergedFrom: [ExerciseRef]? = nil) {
            self.options = options; self.byName = byName; self.mergedFrom = mergedFrom
        }

        public var isEmpty: Bool { (options ?? []).isEmpty && (byName ?? [:]).isEmpty && (mergedFrom ?? []).isEmpty }

        public func json() -> String? {
            guard !isEmpty, let d = try? JSONEncoder().encode(self) else { return nil }
            return String(decoding: d, as: UTF8.self)
        }

        public static func read(_ json: String?) -> Variants {
            guard let json, let v = try? JSONDecoder().decode(Variants.self, from: Data(json.utf8)) else { return Variants() }
            return v
        }
    }

    /// Bump when the list below changes, so the store runs it again (it's safe to run twice).
    public static let version = 3   // 2: the duplicates Claude found, per-option preferences, tidier precautions; 3: categories, no "Mobility" equipment

    public struct Group: Sendable {
        public var name: String
        /// Exercises merged in, in order of preference for the merged one's details (most used first).
        public var from: [String]
        /// More other names, and equipment it can also be done with (from the machine charts).
        public var aliases: [String] = []
        public var extra: [EquipmentOption] = []

        init(_ name: String, _ from: [String], aliases: [String] = [], extra: [EquipmentOption] = []) {
            self.name = name; self.from = from; self.aliases = aliases; self.extra = extra
        }
    }

    static let low = "Low pulley", mid = "Mid pulley", press = "Press station"

    /// Hand-made: where a plain prefix cut would be wrong or ambiguous ("Dumbbell Row" is a one-arm row; "Cable Row"
    /// a seated row), or two names are one movement ("Hanging Knee Raise" and "Hanging Leg Raise", James, 19 Dec).
    public static let groups: [Group] = [
        Group("Bench Press", ["Machine Bench Press", "Dumbbell Bench Press", "Barbell Bench Press"], aliases: ["Chest Press"]),
        Group("Incline Bench Press", ["Dumbbell Incline Bench Press"], aliases: ["Incline Press", "Incline Chest Press"],
              extra: [EquipmentOption([press], weightMode: .stack)]),
        Group("Alternating Bench Press", ["Alternating Dumbbell Bench Press"]),
        Group("Shoulder Press", ["Machine Shoulder Press", "Dumbbell Shoulder Press"], aliases: ["Overhead Press"]),
        Group("Standing Shoulder Press", ["Standing Dumbbell Shoulder Press"]),
        Group("Bicep Curl", ["Dumbbell Bicep Curl"], aliases: ["Arm Curl", "Biceps Curl", "Cable Curl"],
              extra: [EquipmentOption([low], weightMode: .stack)]),
        Group("Chest Fly", ["Dumbbell Fly", "Machine Fly"], aliases: ["Pec Contractor", "Pec Deck", "Fly"]),
        Group("Lateral Raise", ["Dumbbell Lateral Raise"], aliases: ["Deltoid Raise", "Side Raise", "Cable Lateral Raise"],
              extra: [EquipmentOption([low], weightMode: .stack)]),
        Group("Side Bend", ["Dumbbell Side Bend"], aliases: ["Cable Side Bend"], extra: [EquipmentOption([low], weightMode: .stack)]),
        Group("Hip Thrust", ["Dumbbell Hip Thrust", "Hip Thrust", "Barbell Hip Thrust"]),
        Group("Lunge", ["Dumbbell Lunge", "Lunge"]),
        Group("Bulgarian Split Squat", ["Dumbbell Bulgarian Split Squat", "Bodyweight Bulgarian Split Squat"]),
        // Not "Bodyweight Squat": it clashes with Warm-up Squat's old name (Claude, 20 Dec).
        Group("Squat", ["Dumbbell Squat", "Air Squats"], aliases: ["Machine Squat"],
              extra: [EquipmentOption([press], weightMode: .stack)]),
        Group("Superman", ["Superman", "Dumbbell Superman"]),
        Group("Overhead Tricep Extension", ["Dumbbell Tricep Extension", "Cable Rope Tricep Extension"],
              aliases: ["Tricep Extension", "Seated Cable Tricep Extension"], extra: [EquipmentOption([mid], weightMode: .stack)]),
        Group("Standing Overhead Tricep Extension", ["Standing Dumbbell Tricep Extension"]),
        Group("Single Arm Overhead Tricep Extension", ["Single Arm Dumbbell Tricep Extension"]),
        Group("Single Arm Row", ["Dumbbell Row"], aliases: ["One Arm Row"]),
        Group("Seated Row", ["Cable Row"], aliases: ["Seated Cable Row"]),
        Group("Tricep Pushdown", ["Cable Tricep Pushdown"], aliases: ["Triceps Pushdown"]),
        Group("Tricep Kickback", ["Dumbbell Kickbacks"]),
        Group("Hip Abduction", ["Cable Hip Abduction"], aliases: ["Outer Thigh"]),
        Group("Hip Adduction", ["Cable Hip Adduction", "Standing Hip Adduction"], aliases: ["Inner Thigh"]),
        Group("Hip Extension", ["Cable Hip Extension"], aliases: ["Back Kick", "Cable Kickback"]),
        Group("Shoulder Shrug", ["Machine Shoulder Shrug"], aliases: ["Shrug"]),
        Group("Overhead Curl", ["Overhead Cable Bicep Curl"]),
        Group("Single Arm Chest Press", ["Single Arm Cable Press"]),
        Group("Standing Core Twist", ["Standing Cable Core Twist"]),
        Group("Hanging Leg Raise", ["Hanging Leg Raise", "Hanging Knee Raise"]),
        Group("Cycling", ["Cycling - Stationary", "Cycling"], aliases: ["Upright Bike", "Indoor Cycling"]),
        Group("Dip", ["Dip"], aliases: ["Seated Dip", "Machine Dip"], extra: [EquipmentOption([press], weightMode: .stack)]),
        Group("Lat Pulldown", ["Lat Pulldown"], aliases: ["Lat Pull Down"]),
        Group("Standing Leg Curl", ["Standing Leg Curl"], aliases: ["Leg Curl"]),
        Group("Reverse Curl", ["Reverse Dumbbell Curl"]),
        Group("Palms-Down Wrist Curl", ["Palms-Down Dumbbell Wrist Curl"], aliases: ["Wrist Curl"]),
        Group("Plank With Pull Through", ["Plank With Dumbbell Pull Through"]),
        Group("Leg Raise With Pull Over", ["Leg Raise With Dumbbell Pull Over"]),
        Group("Incline Curl", ["Incline Dumbbell Curl"]),
        Group("Incline Row", ["Incline Dumbbell Row"]),
        Group("Incline Squeeze Press", ["Incline Dumbbell Squeeze Press"]),
        Group("Seated Calf Raise", ["Seated Dumbbell Calf Raise"]),
        Group("Seated Curl", ["Seated Dumbbell Curl"]),
        Group("Seated Rear Delt Raise", ["Seated Dumbbell Rear Delt Raise"]),
        Group("Standing Calf Raise", ["Standing Dumbbell Calf Raise"]),
        Group("Wide Curl", ["Dumbbell Wide Curls"]),
        // Warm-up stretches that were already in the library under another spelling (Claude's review, 19 Dec).
        Group("Dead Bug", ["Dead Bug", "Dead bugs"]),
        Group("Cat Cow", ["Cat Cow", "Cat-cow"]),
        Group("Glute Bridge", ["Glute Bridge", "Glute bridges"]),
        Group("Thoracic Rotation", ["Thoracic Rotation", "Thoracic rotations"]),
        Group("Wall Slide", ["Wall Slide Stretch", "Wall slides"], aliases: ["Wall Slide Stretch", "Wall slides"]),
    ]

    /// Exercises from the cable machine's charts and the speed bag, added when missing (James, 19 Dec photos).
    public static var additions: [ExerciseRef] {
        func ref(_ name: String, _ aliases: [String], _ equipment: [String], _ mode: WeightMode?, _ primary: [Muscle],
                 _ secondary: [Muscle] = [], measurement: Measurement = .repsWeight) -> ExerciseRef {
            var r = ExerciseRef(name: name, aliases: aliases, measurement: measurement, weightMode: mode)
            r.equipmentNames = equipment
            r.primaryMuscles = primary
            r.secondaryMuscles = secondary
            return r
        }
        return [
            ref("Decline Bench Press", ["Decline Press", "Decline Chest Press"], [press], .stack, [.chest], [.triceps, .frontDelts]),
            ref("Cable Crossover", ["Pectoral Crossover", "Standing Cable Fly"], [mid], .stack, [.chest], [.frontDelts]),
            ref("Seated Ab Crunch", ["Ab Crunch", "Cable Crunch"], [mid], .stack, [.abs], [.obliques]),
            ref("Upright Row", ["Cable Upright Row"], [low], .stack, [.sideDelts, .traps], [.biceps, .frontDelts]),
            ref("Speed Bag", ["Speed Ball", "Speed Bag Punching"], ["Speed bag"], nil, [.frontDelts, .sideDelts], [.forearms, .upperBack],
                measurement: .duration),
        ]
    }

    /// Prefixes that name equipment, cut off names the list above doesn't cover.
    static let prefixes = ["Dumbbell ", "Machine ", "Cable ", "Barbell ", "Bodyweight "]

    /// The plain name for one not in the list ("Dumbbell Pullover" → "Pullover"), or nil to leave it.
    public static func plainName(_ name: String) -> String? {
        for p in prefixes where name.lowercased().hasPrefix(p.lowercased()) {
            let rest = String(name.dropFirst(p.count)).trimmingCharacters(in: .whitespaces)
            return rest.isEmpty ? nil : rest.prefix(1).uppercased() + rest.dropFirst()
        }
        return nil
    }

    /// One merge as the store does it: which exercises go into which name, with what else.
    public struct Merge: Equatable, Sendable {
        public var name: String
        public var from: [String]
        public var aliases: [String]
        public var extra: [EquipmentOption]
        public init(name: String, from: [String], aliases: [String], extra: [EquipmentOption]) {
            self.name = name; self.from = from; self.aliases = aliases; self.extra = extra
        }
    }

    /// The merges this library needs: the list's groups that have something to do, then plain-name renames for the
    /// rest. Names are matched by name or other name; a target that already exists is kept and merged into.
    /// `firstRun` false (a later version on a phone already reworked): only true duplicates are merged, with no
    /// names or ways added back and no renames, so his and Claude's edits since stay (James, 20 Dec: "never reset").
    public static func plan(_ library: ExerciseLibrary, firstRun: Bool = true) -> [Merge] {
        var out: [Merge] = []
        var taken = Set<String>()
        for g in groups {
            let present = g.from.compactMap { library.match($0)?.name }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            guard !present.isEmpty else { continue }
            let target = library.match(g.name)?.name ?? g.name
            let names = present + (present.contains(target) || library.match(target) == nil ? [] : [target])
            let ref = library.match(target)
            let needsAliases = g.aliases.contains { a in !(ref?.aliases ?? []).contains { ExerciseLibrary.key($0) == ExerciseLibrary.key(a) } }
            let needsExtra = g.extra.contains { o in !(ref?.options ?? []).contains { $0.sameWay(o) } }
            // Two entries spelt alike ("Cat Cow" and "Cat-cow") look like one to match(): count them by name.
            let keys = Set(g.from.map(ExerciseLibrary.key) + [ExerciseLibrary.key(g.name)])
            let spelt = library.exercises.filter { keys.contains(ExerciseLibrary.key($0.name)) }.count
            if names == [target], ref?.name == g.name, !needsAliases, !needsExtra, spelt < 2 { continue }
            if !firstRun {
                guard names.count > 1 || spelt > 1 else { continue }
                out.append(Merge(name: target, from: names, aliases: [], extra: []))
                names.forEach { taken.insert(ExerciseLibrary.key($0)) }
                continue
            }
            out.append(Merge(name: g.name, from: names, aliases: g.aliases, extra: g.extra))
            names.forEach { taken.insert(ExerciseLibrary.key($0)) }
        }
        guard firstRun else { return out }
        // The additions are named as chosen ("Cable Crossover" is only ever a cable exercise): not renamed.
        let added = Set(additions.map { ExerciseLibrary.key($0.name) })
        for e in library.exercises where !taken.contains(ExerciseLibrary.key(e.name)) && !added.contains(ExerciseLibrary.key(e.name)) {
            guard let plain = plainName(e.name) else { continue }
            if let other = library.match(plain), ExerciseLibrary.key(other.name) != ExerciseLibrary.key(e.name) {
                // Two that differ only by equipment ("Dumbbell Pullover" and "Pullover"): one.
                guard !taken.contains(ExerciseLibrary.key(other.name)) else { continue }
                out.append(Merge(name: other.name, from: [other.name, e.name], aliases: [], extra: []))
                taken.insert(ExerciseLibrary.key(other.name))
            } else {
                out.append(Merge(name: plain, from: [e.name], aliases: [], extra: []))
            }
            taken.insert(ExerciseLibrary.key(e.name))
        }
        return out
    }

    /// Equipment names that changed: dumbbells are pairs; the leg press is a setup of the pulley station.
    public static let equipmentRenames = ["dumbbells": "Dumbbell pairs", "leg press machine": "Leg press"]
    /// Exercises whose equipment was set wrong: the machine fly is the pulley station's chest fly arms.
    public static let equipmentFixes = ["machine fly": ["Chest fly"]]

    /// An exercise with its equipment names brought up to date.
    public static func fixEquipment(_ ref: ExerciseRef) -> ExerciseRef {
        var r = ref
        func fix(_ names: [String]) -> [String] { names.map { equipmentRenames[ExerciseLibrary.key($0)] ?? $0 } }
        r.equipmentNames = equipmentFixes[ExerciseLibrary.key(r.name)] ?? fix(r.equipmentNames)
        // A barbell exercise with no equipment set: say barbell, so it doesn't read as bodyweight once merged.
        if r.equipmentNames.isEmpty, r.name.lowercased().hasPrefix("barbell ") { r.equipmentNames = ["Barbell"] }
        // Only the equipment names change: each way keeps its own preference and precautions (James, 20 Dec:
        // rebuilding the options here wiped them library-wide).
        r.equipmentOptions = r.equipmentOptions?.map { var o = $0; o.equipment = fix(o.equipment); return o }
        return r
    }

    /// An avoided movement stays avoided whatever it's called; otherwise the main one's (most used) preference.
    public static func preference(_ prefs: [ExercisePreference?]) -> ExercisePreference? {
        prefs.contains(.avoid) ? .avoid : prefs.first ?? nil
    }

    /// A precaution line reduced to what it says, so near-copies compare equal: "Keep elbows soft if performed
    /// elsewhere." and "keep elbows soft" (Claude's review, 19 Dec: Bench Press had three of one line).
    static func gist(_ line: String) -> String {
        var t = line.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        for tail in [" if performed elsewhere", " if done elsewhere", " when performed elsewhere", " elsewhere"] {
            t = t.replacingOccurrences(of: tail, with: "")
        }
        return t.filter { $0.isLetter || $0.isNumber || $0 == " " }.split(separator: " ").joined(separator: " ")
    }

    /// A note line without its "Name: " prefix from a merge.
    static func noteText(_ line: String) -> String {
        guard let i = line.range(of: ": ") else { return line }
        return String(line[i.upperBound...])
    }

    /// Takes "Mobility" off as equipment (it's a category now, Claude 20 Dec): from the names and every option,
    /// options that become the same folded into one.
    public static func withoutMobility(_ ref: ExerciseRef) -> ExerciseRef {
        var r = ref
        r.equipmentNames.removeAll { $0 == "Mobility" }
        if let o = r.equipmentOptions {
            var out: [EquipmentOption] = []
            for var x in o {
                x.equipment.removeAll { $0 == "Mobility" }
                if let i = out.firstIndex(where: { $0.sameWay(x) }) {
                    out[i].preference = out[i].preference ?? x.preference
                    out[i].precautions = out[i].precautions ?? x.precautions
                } else { out.append(x) }
            }
            r.equipmentOptions = out.count > 1 ? out : nil
            if out.count == 1, let only = out.first, r.precautions == nil { r.precautions = only.precautions }
        }
        return r
    }

    /// Precaution lines with near-copies taken out, the shortest wording of each kept, in first-seen order.
    public static func dedupe(_ lines: [String]) -> [String] {
        var out: [String] = []
        for l in lines.flatMap({ $0.split(separator: "\n").map { String($0).trimmingCharacters(in: .whitespaces) } }) where !l.isEmpty {
            if let i = out.firstIndex(where: { gist($0) == gist(l) }) { if l.count < out[i].count { out[i] = l } } else { out.append(l) }
        }
        return out
    }

    /// The merged exercise from its parts (target first, then most used), as a library entry. Equipment becomes
    /// options; `uses` (one count per part, when known) picks the default way: the one done most.
    public static func merged(_ m: Merge, parts: [ExerciseRef], uses: [Int] = []) -> ExerciseRef {
        var r = parts.first { ExerciseLibrary.key($0.name) == ExerciseLibrary.key(m.name) } ?? parts[0]
        r.name = m.name
        var aliases: [String] = []
        for n in parts.flatMap({ [$0.name] + $0.aliases }) + m.aliases
            where ExerciseLibrary.key(n) != ExerciseLibrary.key(m.name) && !aliases.contains(where: { ExerciseLibrary.key($0) == ExerciseLibrary.key(n) }) {
            aliases.append(n)
        }
        r.aliases = aliases
        var options: [EquipmentOption] = []
        for o in parts.flatMap(\.options) + m.extra where !options.contains(where: { $0.sameWay(o) }) { options.append(o) }
        r.equipmentOptions = options.count > 1 ? options : nil
        var byName = r.optionByName ?? [:]
        for p in parts {
            guard let o = p.options.first, options.count > 1 else { continue }
            for n in [p.name] + p.aliases where byName[ExerciseLibrary.key(n)] == nil { byName[ExerciseLibrary.key(n)] = o.label }
        }
        r.optionByName = byName.isEmpty ? nil : byName
        r.equipmentNames = options.flatMap(\.equipment).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        // The way done most is the default, first in the list (Claude, 19 Dec: the fly defaulted to dumbbells).
        let most = uses.count == parts.count ? (uses.indices.max { uses[$0] < uses[$1] } ?? 0) : 0
        if most != 0, let o = parts[most].options.first, let i = options.firstIndex(where: { $0.sameWay(o) }) {
            options.insert(options.remove(at: i), at: 0)
        }
        r.weightMode = options.first?.weightMode ?? r.weightMode
        for p in parts {
            for x in p.primaryMuscles where !r.primaryMuscles.contains(x) && !r.secondaryMuscles.contains(x) { r.secondaryMuscles.append(x) }
        }
        r.secondaryMuscles.removeAll { r.primaryMuscles.contains($0) }
        let prefs = parts.map(\.preference)
        r.preference = prefs.contains(.avoid) ? .avoid : prefs[most]
        // Precautions: what holds for several of them stays on the exercise; what only one of them had goes on
        // its own way of doing it, with its preference where that differs (Claude, 19 Dec).
        let lines = parts.map { dedupe([$0.precautions ?? ""]) }
        let shared = dedupe(lines.flatMap { $0 }).filter { l in options.count < 2 || lines.filter { $0.contains { gist($0) == gist(l) } }.count > 1 }
        r.precautions = shared.isEmpty ? nil : shared.joined(separator: "\n")
        if options.count > 1 {
            for (i, p) in parts.enumerated() {
                guard let own = p.options.first, let j = options.firstIndex(where: { $0.sameWay(own) }) else { continue }
                let mine = lines[i].filter { l in !shared.contains { gist($0) == gist(l) } }
                if !mine.isEmpty { options[j].precautions = dedupe([options[j].precautions ?? ""] + mine).joined(separator: "\n") }
                if p.preference != r.preference, options[j].preference == nil { options[j].preference = p.preference }
            }
            r.equipmentOptions = options
        }
        // Note lines already there aren't added again (Claude, 20 Dec: Squats had one line twice).
        var notes: [String] = []
        for p in parts {
            for line in (p.notes ?? "").split(separator: "\n").map(String.init) where !line.trimmingCharacters(in: .whitespaces).isEmpty {
                guard !notes.contains(where: { gist(noteText($0)) == gist(line) }) else { continue }
                notes.append(parts.count > 1 && p.name != m.name ? "\(p.name): \(line)" : line)
            }
        }
        r.notes = notes.isEmpty ? nil : notes.joined(separator: "\n")
        // The kept entry's category, unless a part is something else and the kept one has none.
        r.category = r.category ?? parts.compactMap(\.category).first
        r.link = parts.compactMap(\.link).first
        r.defaultRestS = parts.compactMap(\.defaultRestS).first
        return r
    }
}
