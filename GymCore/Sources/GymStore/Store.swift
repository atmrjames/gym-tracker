#if canImport(SwiftData)
import Foundation
import SwiftData
import GymCore

/// Loads and reads the store through GymCore's value types, so the rules stay in tested, platform-free code.
/// Every write is an upsert keyed by stable IDs: running an import twice changes nothing the second time.
/// Use it on the actor that owns the context: the main context on the main actor, or inside a ModelActor.
public struct GymStore {
    public let context: ModelContext
    /// A ModelContext doesn't keep its container alive; holding it here stops the store crashing
    /// when the caller only keeps the GymStore (e.g. `let (_, store) = ...`).
    private let container: ModelContainer

    public init(_ context: ModelContext) {
        self.context = context
        self.container = context.container
    }

    public struct LoadResult: Equatable, Sendable {
        public var workoutsAdded = 0
        public var workoutsUpdated = 0
        public var setsAdded = 0
        public var setsUpdated = 0
        public var setsUnchanged = 0

        public static func + (a: LoadResult, b: LoadResult) -> LoadResult {
            LoadResult(workoutsAdded: a.workoutsAdded + b.workoutsAdded, workoutsUpdated: a.workoutsUpdated + b.workoutsUpdated,
                       setsAdded: a.setsAdded + b.setsAdded, setsUpdated: a.setsUpdated + b.setsUpdated,
                       setsUnchanged: a.setsUnchanged + b.setsUnchanged)
        }
    }

    // MARK: Gym

    /// The first gym, with its real equipment when it has none yet (spec round 2). Equipment he has edited or
    /// deleted is left alone: only an empty gym is filled (James, 19 Dec: equipment is his to edit).
    @discardableResult
    public func seedGym(name: String = "My gym") throws -> Gym {
        let gym = try context.fetch(FetchDescriptor<Gym>(sortBy: [SortDescriptor(\.order)])).first
            ?? { let g = Gym(name: name); context.insert(g); return g }()
        if (gym.equipment ?? []).isEmpty {
            for e in Equipment.gym { insert(e, into: gym) }
        }
        try context.save()
        return gym
    }

    /// A new piece from its description, in a gym.
    @discardableResult
    public func insert(_ e: Equipment, into gym: Gym?) -> GymEquipment {
        let item = GymEquipment(name: e.name, kind: e.kind.rawValue, availableKg: e.availableKg, perSide: e.perSide)
        context.insert(item)
        item.gym = gym
        Self.assign(e, to: item)
        for (i, s) in (e.setups ?? []).enumerated() {
            let m = GymEquipmentSetup(name: s.name, order: i)
            context.insert(m)
            m.accessories = s.accessories; m.settings = s.settings; m.availableKg = s.availableKg ?? []; m.notes = s.notes
            m.equipment = item
        }
        return item
    }

    /// Details from a description onto a piece (not its setups, photos or gym).
    static func assign(_ e: Equipment, to item: GymEquipment) {
        item.name = e.name
        item.kind = e.kind.rawValue
        item.availableKg = e.availableKg.sorted()
        item.perSide = e.perSide
        item.aliases = e.aliases ?? []
        item.loadingRaw = e.loading?.rawValue
        item.brand = e.brand
        item.model = e.model
        item.connectivity = e.connectivity
        item.plateKg = e.plateKg ?? []
        item.barKg = e.barKg
        if let r = e.forceRatio { item.forceRatio = r }   // never cleared by a seed (James's rule, 20 Dec)
        item.notes = e.notes
    }

    /// A piece as GymCore sees it, with its setups and its gym's name.
    public static func equipment(_ q: GymEquipment) -> Equipment {
        var e = Equipment(name: q.name, kind: EquipmentKind(rawValue: q.kind) ?? .accessory, availableKg: q.availableKg, perSide: q.perSide,
                          loading: q.loadingRaw.flatMap(EquipmentLoading.init), aliases: q.aliases.isEmpty ? nil : q.aliases)
        e.brand = q.brand; e.model = q.model; e.connectivity = q.connectivity
        e.plateKg = q.plateKg.isEmpty ? nil : q.plateKg
        e.barKg = q.barKg
        e.forceRatio = q.forceRatio
        e.notes = q.notes
        e.gym = q.gym?.name
        let setups = (q.setups ?? []).sorted { $0.order < $1.order }
        e.setups = setups.isEmpty ? nil : setups.map {
            EquipmentSetup(name: $0.name, accessories: $0.accessories, settings: $0.settings,
                           availableKg: $0.availableKg.isEmpty ? nil : $0.availableKg, notes: $0.notes)
        }
        return e
    }

    /// Every piece in every gym, gyms in order then by name: what the context pack lists and plans are checked
    /// against (until 19 Dec the app's built-in list was used, so his edits never reached Claude).
    public func equipmentList() throws -> [Equipment] {
        let gyms = try context.fetch(FetchDescriptor<Gym>(sortBy: [SortDescriptor(\.order), SortDescriptor(\.name)]))
        var out: [Equipment] = []
        for g in gyms { out += (g.equipment ?? []).sorted { $0.name < $1.name }.map(Self.equipment) }
        let loose = try context.fetch(FetchDescriptor<GymEquipment>()).filter { $0.gym == nil }
        out += loose.sorted { $0.name < $1.name }.map(Self.equipment)
        return out.isEmpty ? Equipment.gym : out
    }

    /// Links each exercise to the pieces its equipment names mean: a piece by name or other name, or the piece a
    /// setup belongs to ("High pulley" is the pulley station's). The same piece in two gyms links both.
    public func relinkEquipment() throws {
        let pieces = try context.fetch(FetchDescriptor<GymEquipment>())
        func matches(_ name: String) -> [GymEquipment] {
            let k = Self.key(name)
            return pieces.filter { q in Self.key(q.name) == k || q.aliases.contains { Self.key($0) == k } || (q.setups ?? []).contains { Self.key($0.name) == k } }
        }
        for x in try context.fetch(FetchDescriptor<Exercise>()) {
            var linked: [GymEquipment] = []
            for n in x.equipmentNames { for q in matches(n) where !linked.contains(where: { $0 === q }) { linked.append(q) } }
            if Set((x.equipment ?? []).map(\.persistentModelID)) != Set(linked.map(\.persistentModelID)) { x.equipment = linked }
        }
    }

    /// The 19 Dec equipment rework, safe to run again (James): stacks 10 to 200 kg, dumbbell pairs from 3 kg, one
    /// pulley station whose setups are the old high, mid and low pulley, leg extension and curl and leg press pieces
    /// (their photos and notes move with them), a 6 kg medicine ball, 55 and 65 cm stability balls, the speed bag,
    /// and each single photo into the photo list.
    public func reworkEquipment() throws {
        let gym = try seedGym()
        var pieces = gym.equipment ?? []
        func piece(_ name: String) -> GymEquipment? { pieces.first { Self.key($0.name) == Self.key(name) } }
        let oldDumbbells: [Double] = Array(stride(from: 1.0, through: 10, by: 1)) + [12.5, 15]

        for q in pieces {
            if Self.key(q.name) == "dumbbells" {
                q.name = Equipment.dumbbells.name
                if q.availableKg == oldDumbbells { q.availableKg = Equipment.dumbbells.availableKg }
                q.loadingRaw = EquipmentLoading.pairs.rawValue
                if !q.aliases.contains("Dumbbells") { q.aliases.append("Dumbbells") }
            }
            if q.availableKg == Equipment.oldStackLoads { q.availableKg = Equipment.stackLoads }
            if Self.key(q.name) == "medicine ball", q.availableKg.isEmpty {
                q.availableKg = [6]; q.loadingRaw = EquipmentLoading.single.rawValue
            }
            if Self.key(q.name) == "stability ball", (q.setups ?? []).isEmpty {
                for (i, n) in ["55 cm ball", "65 cm ball"].enumerated() {
                    let s = GymEquipmentSetup(name: n, order: i); context.insert(s); s.equipment = q
                }
                if q.aliases.isEmpty { q.aliases = ["Swiss ball", "Exercise ball"] }
            }
            if Self.key(q.name) == "bosu", q.notes == nil { q.notes = Equipment.named("BOSU")?.notes }
            if let photo = q.photo, (q.photos ?? []).isEmpty {
                let p = GymEquipmentPhoto(data: photo, order: 0); context.insert(p); p.equipment = q
                q.photo = nil
            }
        }

        // One pulley station; the old separate pieces become its setups.
        let template = Equipment.gym.first { $0.name == "Pulley station" }!
        let station = piece("Pulley station") ?? { let n = insert(template, into: gym); pieces.append(n); return n }()
        let old: [(piece: String, setup: String)] = [("High pulley", "High pulley"), ("Mid pulley", "Mid pulley"), ("Low pulley", "Low pulley"),
                                                    ("Leg extension and curl", "Leg extension and curl"), ("Leg press machine", "Leg press")]
        var photoOrder = (station.photos ?? []).count
        for (name, setupName) in old {
            guard let q = piece(name), q !== station else { continue }
            let setup = (station.setups ?? []).first { Self.key($0.name) == Self.key(setupName) } ?? {
                let s = GymEquipmentSetup(name: setupName, order: (station.setups ?? []).count); context.insert(s); s.equipment = station; return s
            }()
            if let n = q.notes, !n.isEmpty { setup.notes = [setup.notes, n].compactMap { $0 }.joined(separator: "\n") }
            if q.availableKg != station.availableKg && !q.availableKg.isEmpty && q.availableKg != Equipment.stackLoads { setup.availableKg = q.availableKg }
            for p in (q.photos ?? []).sorted(by: { $0.order < $1.order }) {
                p.equipment = station; p.setupName = setupName; p.order = photoOrder; photoOrder += 1
            }
            if let data = q.photo {
                let p = GymEquipmentPhoto(data: data, order: photoOrder); photoOrder += 1
                context.insert(p); p.equipment = station; p.setupName = setupName
            }
            context.delete(q)
            pieces.removeAll { $0 === q }
        }
        // Pieces new on 19 Dec.
        for name in ["Medicine ball", "Speed bag"] where piece(name) == nil {
            if let e = Equipment.gym.first(where: { $0.name == name }) { pieces.append(insert(e, into: gym)) }
        }
        try context.save()
        try relinkEquipment()
        try context.save()
    }

    // MARK: Library

    /// Upserts every exercise by name (or alias), keeping user-only fields the library doesn't carry.
    public func upsert(library: ExerciseLibrary) throws {
        try seedGym()   // so exercises can link to the gym's equipment
        let existing = try context.fetch(FetchDescriptor<Exercise>())
        var byKey: [String: Exercise] = [:]
        for e in existing { for n in [e.name] + e.aliases { byKey[Self.key(n)] = byKey[Self.key(n)] ?? e } }
        for ref in library.exercises {
            let model = ([ref.name] + ref.aliases).lazy.compactMap { byKey[Self.key($0)] }.first ?? {
                let m = Exercise(name: ref.name); context.insert(m); return m
            }()
            // Other stored exercises now named as this one's aliases were merged into it: move their history over.
            for n in ref.aliases {
                if let other = byKey[Self.key(n)], other !== model {
                    for use in other.uses ?? [] { use.exercise = model }
                    model.takeSetupPhotos(from: other)
                    for k in byKey.keys where byKey[k] === other { byKey[k] = model }
                    context.delete(other)
                }
            }
            Self.assign(ref, to: model)
            for n in [ref.name] + ref.aliases { byKey[Self.key(n)] = model }
        }
        try relinkEquipment()
        try context.save()
    }

    /// A library entry's fields onto an exercise. Its equipment options are kept when the entry has none (a library
    /// CSV doesn't carry them), and so is what it was merged from.
    static func assign(_ ref: ExerciseRef, to model: Exercise) {
        model.name = ref.name
        model.aliases = ref.aliases
        model.equipmentNames = ref.equipmentNames
        model.measurementRaw = ref.measurement.rawValue
        model.weightModeRaw = ref.weightMode?.rawValue
        model.sideModeRaw = ref.sideMode?.rawValue
        model.needsConfirmation = ref.needsConfirmation
        model.primaryMuscles = ref.primaryMuscles.map(\.rawValue)
        model.secondaryMuscles = ref.secondaryMuscles.map(\.rawValue)
        model.tertiaryMuscles = ref.tertiaryMuscles.map(\.rawValue)
        model.preferenceRaw = ref.preference?.rawValue
        model.reviewOn = ref.reviewOn
        model.categoryRaw = ref.category?.rawValue
        // Only ever set here, never cleared: a CSV import or a seed has none of these (James, 20 Dec: never reset).
        if let n = ref.nextTime { model.nextTime = n }
        if let p = ref.progression { model.progressionJSON = Self.progressionJSON(p) }
        if let s = ref.setup { model.setup = s }
        if let p = ref.painTracked { model.painTracked = p }
        if let s = ref.setupName { model.setupName = s }
        model.defaultRestS = ref.defaultRestS
        model.precautions = ref.precautions
        model.notes = ref.notes
        model.link = ref.link
        var v = LibraryRework.Variants.read(model.variantsJSON)
        if let o = ref.equipmentOptions { v.options = o.count > 1 ? o : nil }
        if let b = ref.optionByName { v.byName = b }
        model.variantsJSON = v.json()
    }

    /// An exercise as a library entry, options included.
    public static func progressionJSON(_ p: Progression?) -> String? {
        p.flatMap { try? JSONEncoder().encode($0) }.flatMap { String(data: $0, encoding: .utf8) }
    }

    public static func ref(_ m: Exercise) -> ExerciseRef {
        // The default way's equipment first (its first option), so a merged exercise's weights are checked
        // against what it's usually done with (James, 20 Dec: Chest Fly checked against the dumbbells).
        let firstWay = LibraryRework.Variants.read(m.variantsJSON).options?.first?.equipment ?? []
        var r = ExerciseRef(name: m.name, aliases: m.aliases,
                            equipment: (firstWay + m.equipmentNames).compactMap { Equipment.named($0) }.first { !$0.availableKg.isEmpty },
                            measurement: GymCore.Measurement(rawValue: m.measurementRaw) ?? .repsWeight,
                            weightMode: m.weightModeRaw.flatMap(WeightMode.init), needsConfirmation: m.needsConfirmation)
        r.equipmentNames = m.equipmentNames
        r.sideMode = m.sideModeRaw.flatMap(SideMode.init)
        r.primaryMuscles = m.primaryMuscles.compactMap(Muscle.init(rawValue:))
        r.secondaryMuscles = m.secondaryMuscles.compactMap(Muscle.init(rawValue:))
        r.tertiaryMuscles = m.tertiaryMuscles.compactMap(Muscle.init(rawValue:))
        r.preference = m.preferenceRaw.flatMap(ExercisePreference.init)
        r.reviewOn = m.reviewOn
        r.category = m.categoryRaw.flatMap(ExerciseCategory.init)
        r.nextTime = m.nextTime
        r.progression = m.progressionJSON.flatMap { try? JSONDecoder().decode(Progression.self, from: Data($0.utf8)) }
        r.setup = m.setup
        r.painTracked = m.painTracked
        r.setupName = m.setupName
        r.defaultRestS = m.defaultRestS
        r.precautions = m.precautions
        r.notes = m.notes
        r.link = m.link
        let v = LibraryRework.Variants.read(m.variantsJSON)
        r.equipmentOptions = v.options
        r.optionByName = v.byName
        return r
    }

    // MARK: Library rework (James, 19 Dec: equipment out of exercise names)

    /// Runs LibraryRework: equipment names brought up to date, then every merge and rename it plans, then the
    /// exercises from the machine charts. Returns the merges done. Safe to run again: a second run finds nothing.
    @discardableResult
    /// `from`: the rework version this phone last ran (0: never). Each step runs only on the upgrade that brought
    /// it, so a later version never resets names, ways or details edited since (James, 20 Dec).
    public func reworkLibrary(from previous: Int = 0) throws -> [LibraryRework.Merge] {
        for m in try context.fetch(FetchDescriptor<Exercise>()) {
            let before = Self.ref(m), after = LibraryRework.fixEquipment(before)
            if after != before { Self.assign(after, to: m) }
        }
        let merges = LibraryRework.plan(try library(), firstRun: previous == 0)
        for m in merges { try merge(m) }
        if previous == 0 {
            let lib = try library()
            for var add in LibraryRework.additions where lib.match(add.name) == nil {
                add.aliases.removeAll { lib.match($0) != nil }
                let n = Exercise(name: add.name); context.insert(n); Self.assign(add, to: n)
            }
        }
        if previous < 2 { try tidyMerged() }
        try stretchSides()
        if previous < 3 { try categorise() }
        try context.save()
        try relinkEquipment()
        try context.save()
        return merges
    }

    /// Exercises merged on the first run, brought up to the second's rules (Claude's review, 19 Dec): precautions
    /// without near-copies, a way's own precautions and preference on that way, and the way done most as the
    /// default. Only what nobody has changed since the merge is touched.
    func tidyMerged() throws {
        for x in try context.fetch(FetchDescriptor<Exercise>()) {
            let v = LibraryRework.Variants.read(x.variantsJSON)
            guard let parts = v.mergedFrom, parts.count > 1, var options = v.options, options.count > 1 else { continue }
            let uses = x.uses ?? []
            let counts = parts.map { p in
                uses.filter { u in
                    p.options.first.map { u.equipment == $0.label } ?? false
                        || ([p.name] + p.aliases).contains { Self.key($0) == Self.key(u.exerciseName) }
                }.count
            }
            let fresh = LibraryRework.merged(LibraryRework.Merge(name: x.name, from: [], aliases: [], extra: []), parts: parts, uses: counts)
            let oldPrecautions = parts.compactMap(\.precautions).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            guard (x.precautions ?? "") == oldPrecautions.joined(separator: "\n") else { continue }
            x.precautions = fresh.precautions
            let oldPreference = LibraryRework.preference([parts[0].preference] + parts.map(\.preference))
            if x.preferenceRaw == oldPreference?.rawValue { x.preferenceRaw = fresh.preference?.rawValue }
            if x.weightModeRaw == parts[0].options.first?.weightMode?.rawValue ?? parts[0].weightMode?.rawValue {
                x.weightModeRaw = fresh.weightMode?.rawValue ?? x.weightModeRaw
            }
            for (i, o) in options.enumerated() {
                guard let f = fresh.options.first(where: { $0.sameWay(o) }) else { continue }
                if o.preference == nil { options[i].preference = f.preference }
                if o.precautions == nil { options[i].precautions = f.precautions }
            }
            if let first = fresh.options.first, let i = options.firstIndex(where: { $0.sameWay(first) }) { options.insert(options.remove(at: i), at: 0) }
            var nv = v
            nv.options = options
            x.variantsJSON = nv.json()
        }
    }

    /// Any completed set with a weight on it.
    static func loaded(_ x: Exercise) -> Bool {
        (x.uses ?? []).contains { u in u.orderedSets.contains { $0.statusRaw == SetStatus.completed.rawValue && ($0.weightKg ?? 0) > 0 } }
    }

    /// "Mobility" as equipment becomes the mobility category (Claude, 20 Dec): a strength exercise when it has
    /// weights in its history or is the physio's wall sit, a stretch otherwise. Its options lose "Mobility" too.
    func categorise() throws {
        for x in try context.fetch(FetchDescriptor<Exercise>()) {
            let ref = Self.ref(x)
            let hadMobility = ref.equipmentNames.contains("Mobility") || ref.options.contains { $0.equipment.contains("Mobility") }
            guard hadMobility else { continue }
            var r = LibraryRework.withoutMobility(ref)
            if r.category == nil {
                let strength = Self.loaded(x) || (Stretches.named(x.name)?.strength ?? false)
                r.category = strength ? .strength : .mobility
            }
            Self.assign(r, to: x)
            var v = LibraryRework.Variants.read(x.variantsJSON)
            v.options = r.equipmentOptions
            x.variantsJSON = v.json()
        }
    }

    /// Warm-up stretches done one side at a time say so (Claude, 19 Dec: Single Leg Wall Sit had no side mode).
    func stretchSides() throws {
        for x in try context.fetch(FetchDescriptor<Exercise>()) where x.sideModeRaw == nil {
            if let s = Stretches.named(x.name), s.eachSide { x.sideModeRaw = SideMode.eachSide.rawValue }
        }
    }

    /// Merges exercises into one (or renames one): the most used gives its details unless one already has the
    /// name; the others' history moves over, each logged exercise keeping the equipment and weight mode it was
    /// done with. Undone by split(_:).
    public func merge(_ m: LibraryRework.Merge) throws {
        let all = try context.fetch(FetchDescriptor<Exercise>())
        func find(_ name: String) -> Exercise? {
            all.first { Self.key($0.name) == Self.key(name) } ?? all.first { $0.aliases.contains { Self.key($0) == Self.key(name) } }
        }
        var models: [Exercise] = []
        for n in m.from {
            // Every entry spelt this way ("Cat Cow" and "Cat-cow" both), else the one with it as another name.
            let spelt = all.filter { Self.key($0.name) == Self.key(n) }
            for x in spelt.isEmpty ? [find(n)].compactMap { $0 } : spelt where !models.contains(where: { $0 === x }) { models.append(x) }
        }
        guard !models.isEmpty else { return }
        models.sort { ($0.uses?.count ?? 0) > ($1.uses?.count ?? 0) }
        let target = models.first { Self.key($0.name) == Self.key(m.name) } ?? models[0]
        models.removeAll { $0 === target }
        models.insert(target, at: 0)
        let parts = models.map(Self.ref)
        var merged = LibraryRework.merged(m, parts: parts, uses: models.map { $0.uses?.count ?? 0 })
        // An other name that is some other exercise's own name would make it ambiguous: left off.
        let others = all.filter { x in !models.contains { $0 === x } }
        merged.aliases.removeAll { a in others.contains { Self.key($0.name) == Self.key(a) } }
        let options = merged.options
        for (i, x) in models.enumerated() {
            let own = parts[i].options.first
            for use in x.uses ?? [] {
                if use.weightModeRaw == nil { use.weightModeRaw = parts[i].weightMode?.rawValue }
                if options.count > 1, use.equipment == nil, let own { use.equipment = own.label }
                if x !== target { use.exercise = target }
            }
        }
        // Weights in its history make it a strength exercise, whatever a stretch merged into it said (Claude, 20 Dec).
        if models.contains(where: Self.loaded) { merged.category = .strength }
        Self.assign(merged, to: target)
        var v = LibraryRework.Variants.read(target.variantsJSON)
        // Added to what it was merged from before, never replacing it (Squat's record was lost on 20 Dec).
        v.mergedFrom = v.mergedFrom.map { $0 + parts.dropFirst() } ?? parts
        target.variantsJSON = v.json()
        if target.symbol == nil { target.symbol = models.compactMap(\.symbol).first }
        for x in models where x !== target { target.takeSetupPhotos(from: x); context.delete(x) }
        try context.save()
    }

    /// Undoes an exercise's last merge or rename: it gets its old name and details back, and the exercises merged
    /// into it come back with the history logged under their names (or with their equipment).
    public func split(_ target: Exercise) throws {
        let v = LibraryRework.Variants.read(target.variantsJSON)
        guard let parts = v.mergedFrom, let mine = parts.first else { return }
        let uses = target.uses ?? []
        var restored: [(ref: ExerciseRef, model: Exercise)] = [(mine, target)]
        for p in parts.dropFirst() {
            let n = Exercise(name: p.name); context.insert(n); Self.assign(p, to: n)
            restored.append((p, n))
        }
        for use in uses {
            let k = Self.key(use.exerciseName)
            let byName = restored.first { r in ([r.ref.name] + r.ref.aliases).contains { Self.key($0) == k } }
            let byGear = restored.first { r in use.equipment != nil && r.ref.options.first?.label == use.equipment }
            let home = byName ?? byGear ?? restored[0]
            use.exercise = home.model
            if home.ref.options.count <= 1 { use.equipment = nil }
        }
        Self.assign(mine, to: target)
        var back = LibraryRework.Variants.read(target.variantsJSON)
        back.mergedFrom = nil
        back.options = mine.equipmentOptions
        back.byName = mine.optionByName
        target.variantsJSON = back.json()
        try context.save()
        try relinkEquipment()
        try context.save()
    }

    /// The option a logged or planned exercise was done with: its own, the one its name or weight mode implies,
    /// else the one done last. nil for an exercise done one way.
    public static func pickEquipment(for use: WorkoutExercise, lastDone: Bool = true) -> String? {
        guard let x = use.exercise else { return use.equipment }
        let ref = Self.ref(x)
        guard ref.options.count > 1 else { return use.equipment }
        if let e = use.equipment { return e }
        if let o = ref.option(named: use.exerciseName, weightMode: use.weightModeRaw.flatMap(WeightMode.init)) { return o.label }
        // Planned weights only one way can hold pick that way (James, 20 Dec: Chest Fly at 65 kg came up as dumbbells).
        let targets = use.orderedSets.compactMap(\.targetWeightKg).filter { $0 > 0 }
        func holds(_ o: EquipmentOption) -> Bool {
            guard let e = o.equipment.compactMap({ Equipment.named($0) }).first(where: { !$0.availableKg.isEmpty }) else { return true }
            return targets.allSatisfy(e.isAvailable)
        }
        let fitting = targets.isEmpty ? ref.options : ref.options.filter(holds)
        guard lastDone else { return fitting.count == 1 ? fitting[0].label : nil }
        let last = (x.uses ?? []).filter { $0.equipment != nil && $0 !== use }
            .max { ($0.block?.workout?.startedAt ?? .distantPast) < ($1.block?.workout?.startedAt ?? .distantPast) }
        if let l = last?.equipment, fitting.contains(where: { $0.label == l }) { return l }
        return (fitting.first ?? ref.options.first)?.label
    }

    /// A gym by name, letters only.
    func gym(named name: String) throws -> Gym? {
        try context.fetch(FetchDescriptor<Gym>()).first { Self.key($0.name) == Self.key(name) }
    }

    public func library() throws -> ExerciseLibrary {
        ExerciseLibrary(try context.fetch(FetchDescriptor<Exercise>(sortBy: [SortDescriptor(\.name)])).map(Self.ref))
    }

    // MARK: Workouts

    /// Upserts workouts by uid and sets by uid. Sets the record doesn't mention are left alone (never deleted here).
    @discardableResult
    public func upsert(_ records: [WorkoutRecord], progress: ((Double) -> Void)? = nil) throws -> LoadResult {
        var result = LoadResult()
        var workouts: [UUID: Workout] = [:]
        var sets: [UUID: WorkoutSet] = [:]
        // A plan or one workout looks up just its own rows: loading every set ever logged to save a plan held up
        // the main thread (0.6 s on a Mac with 840 workouts). An import matches against everything.
        let setIDs = records.count <= 5 ? records.flatMap { $0.allSets.map(\.id) } : []
        if !setIDs.isEmpty, setIDs.count <= 500 {
            let ids = records.map(\.id)
            for w in try context.fetch(FetchDescriptor<Workout>(predicate: #Predicate { ids.contains($0.uid) })) { workouts[w.uid] = w }
            for s in try context.fetch(FetchDescriptor<WorkoutSet>(predicate: #Predicate { setIDs.contains($0.uid) })) { sets[s.uid] = s }
        } else {
            for w in try context.fetch(FetchDescriptor<Workout>()) { workouts[w.uid] = w }
            for s in try context.fetch(FetchDescriptor<WorkoutSet>()) { sets[s.uid] = s }
        }
        var exercises: [String: Exercise] = [:]
        for e in try context.fetch(FetchDescriptor<Exercise>()) { for n in [e.name] + e.aliases { exercises[Self.key(n)] = exercises[Self.key(n)] ?? e } }

        for (index, record) in records.enumerated() {
            if index > 0 && index % 50 == 0 {
                try context.save()
                progress?(Double(index) / Double(records.count))
            }
            let workout: Workout
            if let w = workouts[record.id] { workout = w; result.workoutsUpdated += 1 } else {
                workout = Workout(uid: record.id, name: record.name)
                context.insert(workout)
                workouts[record.id] = workout
                result.workoutsAdded += 1
            }
            workout.name = record.name
            workout.planID = record.planID
            workout.statusRaw = record.status.rawValue
            workout.sourceRaw = record.source.rawValue
            workout.plannedFor = record.plannedFor
            workout.startedAt = record.startedAt
            workout.estimatedMinutes = record.estimatedMinutes
            workout.legacyDate = record.legacyDate
            // Extras only a backup carries: filled in, never cleared (a FitBod re-import mustn't wipe notes).
            if let v = record.endedAt { workout.endedAt = v }
            if let v = record.sessionRPE { workout.sessionRPE = v }
            if let v = record.notes { workout.notes = v }
            if let v = record.healthKitWorkoutID { workout.healthKitWorkoutID = v }
            if let v = record.temperatureC { workout.temperatureC = v }
            if let v = record.humidity { workout.humidity = v }
            if let v = record.weatherCondition { workout.weatherCondition = v }
            if let v = record.weatherSymbol { workout.weatherSymbol = v }
            if let v = record.gym, workout.gym?.name != v, let g = try gym(named: v) { workout.gym = g }

            let blocks = workout.orderedBlocks
            for (bi, b) in record.blocks.enumerated() {
                let block = blocks.first { $0.order == bi } ?? {
                    let nb = WorkoutBlock(order: bi); context.insert(nb); nb.workout = workout; return nb
                }()
                block.kindRaw = b.kind.rawValue
                block.rounds = b.rounds
                block.linkedToOrder = b.linkedTo
                let entries = block.orderedExercises
                for (ei, e) in b.exercises.enumerated() {
                    let we = entries.first { $0.order == ei } ?? {
                        let n = WorkoutExercise(order: ei, exerciseName: e.exercise); context.insert(n); n.block = block; return n
                    }()
                    we.exerciseName = e.exercise
                    we.exercise = exercises[Self.key(e.exercise)]
                    we.weightModeRaw = e.weightMode?.rawValue
                    we.sideModeRaw = e.sideMode?.rawValue
                    we.cue = e.cue
                    we.progression = e.progression
                    we.sideRestS = e.sideRestS
                    if let v = e.effortRPE { we.effortRPE = v }
                    if let v = e.effortRPERight { we.effortRPERight = v; we.logsEachSide = true }
                    if !e.feedbackTags.isEmpty { we.feedbackTags = e.feedbackTags }
                    if let v = e.painScore { we.painScore = v }
                    if let v = e.painNextDay { we.painNextDay = v }
                    if let v = e.notes { we.notes = v }
                    if let v = e.equipment { we.equipment = v } else if we.equipment == nil { we.equipment = Self.pickEquipment(for: we, lastDone: false) }
                    for (si, s) in e.sets.enumerated() {
                        if let existing = sets[s.id] {
                            if Self.apply(s, order: si, to: existing) { result.setsUpdated += 1 } else { result.setsUnchanged += 1 }
                            if existing.workoutExercise !== we { existing.workoutExercise = we }
                        } else {
                            let n = WorkoutSet(uid: s.id, order: si)
                            context.insert(n)
                            _ = Self.apply(s, order: si, to: n)
                            n.workoutExercise = we
                            sets[s.id] = n
                            result.setsAdded += 1
                        }
                    }
                }
            }
        }
        try context.save()
        progress?(1)
        return result
    }

    /// Restores a backup: library first (so workouts link to it), then workouts. Adds what's missing and updates
    /// what changed, matched by ID; nothing already here is deleted.
    @discardableResult
    public func restore(_ backup: Backup, progress: ((Double) -> Void)? = nil) throws -> LoadResult {
        try restoreEquipment(backup.equipment ?? [])
        try upsert(library: ExerciseLibrary(backup.library))
        return try upsert(backup.workouts, progress: progress)
    }

    /// Pieces from a backup that aren't here (matched by gym and name), with their gyms; nothing here changes.
    func restoreEquipment(_ list: [Equipment]) throws {
        guard !list.isEmpty else { return }
        var gyms = try context.fetch(FetchDescriptor<Gym>())
        let have = try context.fetch(FetchDescriptor<GymEquipment>())
        for e in list {
            let gymName = e.gym ?? gyms.first?.name ?? "My gym"
            let gym = gyms.first { Self.key($0.name) == Self.key(gymName) } ?? {
                let g = Gym(name: gymName); g.order = gyms.count; context.insert(g); gyms.append(g); return g
            }()
            if have.contains(where: { $0.gym === gym && Self.key($0.name) == Self.key(e.name) }) { continue }
            insert(e, into: gym)
        }
        try context.save()
    }

    /// FitBod history into the store: library seeded from it first (existing entries keep their edits), then workouts.
    @discardableResult
    public func importFitBod(_ rows: [FitBodRow], progress: ((Double) -> Void)? = nil) throws -> LoadResult {
        var library = try library()
        for e in ExerciseLibrary.seed(fromFitBod: rows).exercises where library.match(e.name) == nil { library.add(e) }
        try upsert(library: library)
        return try upsert(WorkoutRecord.fromFitBod(rows, library: library), progress: progress)
    }

    public enum StoreError: Error, Equatable, LocalizedError {
        case planAlreadyStarted(String)
        public var errorDescription: String? {
            switch self {
            case .planAlreadyStarted(let name): "\(name) has already been started, so it can't be replaced."
            }
        }
    }

    public func workout(uid: UUID) throws -> Workout? {
        var d = FetchDescriptor<Workout>(predicate: #Predicate { $0.uid == uid })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }

    /// Saves a plan. Re-importing the same PlanID replaces the unstarted plan (rows removed from the CSV go too);
    /// a plan already started or done is never replaced.
    public func savePlan(_ record: WorkoutRecord) throws {
        if let existing = try workout(uid: record.id) {
            guard existing.statusRaw == WorkoutStatus.planned.rawValue else { throw StoreError.planAlreadyStarted(existing.name) }
            context.delete(existing)
            try context.save()
        }
        try upsert([record])
    }

    /// Adds a plan's blocks after a workout's own: a workout started with no plan, or one that needs more. Sets
    /// get fresh IDs, so the same plan saved on its own (or pasted twice) is never disturbed.
    public func append(_ plan: WorkoutRecord, to workout: Workout) throws {
        var exercises: [String: Exercise] = [:]
        for e in try context.fetch(FetchDescriptor<Exercise>()) { for n in [e.name] + e.aliases { exercises[Self.key(n)] = exercises[Self.key(n)] ?? e } }
        let first = (workout.orderedBlocks.map(\.order).max() ?? -1) + 1
        if workout.orderedBlocks.isEmpty || workout.planID == nil {
            workout.planID = workout.planID ?? plan.planID
            if workout.name == "Workout" || workout.name.isEmpty { workout.name = plan.name }
        }
        if workout.estimatedMinutes == nil { workout.estimatedMinutes = plan.estimatedMinutes }
        if workout.gym == nil, let v = plan.gym, let g = try gym(named: v) { workout.gym = g }
        for (bi, b) in plan.blocks.enumerated() {
            let block = WorkoutBlock(order: first + bi)
            context.insert(block)
            block.workout = workout
            block.kindRaw = b.kind.rawValue
            block.rounds = b.rounds
            block.linkedToOrder = b.linkedTo.map { $0 + first }
            for (ei, e) in b.exercises.enumerated() {
                let we = WorkoutExercise(order: ei, exerciseName: e.exercise)
                context.insert(we)
                we.block = block
                we.exercise = exercises[Self.key(e.exercise)]
                we.weightModeRaw = e.weightMode?.rawValue ?? we.exercise?.weightModeRaw
                we.sideModeRaw = e.sideMode?.rawValue ?? we.exercise?.sideModeRaw
                we.cue = e.cue
                we.progression = e.progression
                we.sideRestS = e.sideRestS
                we.equipment = e.equipment ?? Self.pickEquipment(for: we)
                for (si, var s) in e.sets.enumerated() {
                    s.id = UUID()
                    let n = WorkoutSet(uid: s.id, order: si)
                    context.insert(n)
                    _ = Self.apply(s, order: si, to: n)
                    n.workoutExercise = we
                }
            }
        }
        try context.save()
    }

    /// Workouts back as records, oldest first, for exports and the legacy WorkoutExport.csv.
    public func records(source: WorkoutSource? = nil) throws -> [WorkoutRecord] {
        try context.fetch(FetchDescriptor<Workout>())
            .filter { source == nil || $0.sourceRaw == source!.rawValue }
            .sorted { ($0.startedAt ?? .distantFuture, $0.legacyDate ?? "") < ($1.startedAt ?? .distantFuture, $1.legacyDate ?? "") }
            .map(Self.record)
    }

    /// Finished workouts started since a date, for the recovery map (a week's worth, not all 840).
    public func completedRecords(since date: Date) throws -> [WorkoutRecord] {
        let done = WorkoutStatus.completed.rawValue
        let recent = #Predicate<Workout> { $0.statusRaw == done && $0.startedAt != nil && $0.startedAt! >= date }
        return try context.fetch(FetchDescriptor(predicate: recent, sortBy: [SortDescriptor(\.startedAt)])).map(Self.record)
    }

    /// An exercise's completed sessions, newest first, one entry per workout (a ramp block and its working sets
    /// together), for stall checks (Claude, 20 Dec).
    public static func sessions(of x: Exercise) -> [(date: Date, entry: ExerciseEntry)] {
        var byWorkout: [UUID: (date: Date, entry: ExerciseEntry)] = [:]
        for u in x.uses ?? [] {
            guard let w = u.block?.workout, w.statusRaw == WorkoutStatus.completed.rawValue, let d = w.startedAt else { continue }
            let sets = u.orderedSets.map(\.record)
            if byWorkout[w.uid] != nil { byWorkout[w.uid]!.entry.sets += sets; continue }
            var e = ExerciseEntry(exercise: u.exerciseName, weightMode: u.weightModeRaw.flatMap(WeightMode.init),
                                  sideMode: u.sideModeRaw.flatMap(SideMode.init), cue: nil, progression: nil, sets: sets)
            e.equipment = u.equipment
            byWorkout[w.uid] = (d, e)
        }
        return byWorkout.values.sorted { $0.date > $1.date }
    }

    public static func record(_ w: Workout) -> WorkoutRecord {
        var r = WorkoutRecord(id: w.uid, planID: w.planID, name: w.name, status: WorkoutStatus(rawValue: w.statusRaw) ?? .completed,
                              source: WorkoutSource(rawValue: w.sourceRaw) ?? .app, plannedFor: w.plannedFor, startedAt: w.startedAt,
                              estimatedMinutes: w.estimatedMinutes, legacyDate: w.legacyDate,
                              blocks: w.orderedBlocks.map { b in
            BlockRecord(kind: BlockType(rawValue: b.kindRaw) ?? .single, rounds: b.rounds, linkedTo: b.linkedToOrder,
                        exercises: b.orderedExercises.map { e in
                var entry = ExerciseEntry(exercise: e.exerciseName, weightMode: e.weightModeRaw.flatMap(WeightMode.init),
                                          sideMode: e.sideModeRaw.flatMap(SideMode.init), cue: e.cue, progression: e.progression,
                                          sets: e.orderedSets.map(\.record))
                entry.exerciseID = e.exercise?.uid
                entry.sideRestS = e.sideRestS
                entry.effortRPE = e.effortRPE
                entry.effortRPERight = e.effortRPERight
                entry.feedbackTags = e.feedbackTags
                entry.painScore = e.painScore
                entry.painNextDay = e.painNextDay
                entry.notes = e.notes
                entry.equipment = e.equipment
                return entry
            })
        })
        r.endedAt = w.endedAt
        r.sessionRPE = w.sessionRPE
        r.notes = w.notes
        r.healthKitWorkoutID = w.healthKitWorkoutID
        r.temperatureC = w.temperatureC
        r.humidity = w.humidity
        r.weatherCondition = w.weatherCondition
        r.weatherSymbol = w.weatherSymbol
        r.gym = w.gym?.name
        return r
    }

    /// Deletes a workout with its blocks and sets (exercises and their other history stay).
    public func delete(_ workout: Workout) throws {
        context.delete(workout)
        try context.save()
    }

    /// Copies a record's values onto a stored set; true if anything changed.
    static func apply(_ s: SetRecord, order: Int, to m: WorkoutSet) -> Bool {
        var changed = false
        func update<T: Equatable>(_ path: ReferenceWritableKeyPath<WorkoutSet, T>, _ value: T) {
            if m[keyPath: path] != value { m[keyPath: path] = value; changed = true }
        }
        update(\.order, order)
        update(\.roundNo, s.roundNo)
        update(\.kindRaw, s.kind.rawValue)
        update(\.statusRaw, s.status.rawValue)
        update(\.targetRepsMin, s.targetReps?.min)
        update(\.targetRepsMax, s.targetReps?.max)
        update(\.targetWeightKg, s.targetWeightKg)
        update(\.targetDurationS, s.targetDurationS)
        update(\.targetRIR, s.targetRIR)
        update(\.restS, s.restS)
        update(\.reps, s.reps)
        update(\.weightKg, s.weightKg)
        update(\.durationS, s.durationS)
        update(\.distanceM, s.distanceM)
        update(\.note, s.note)
        update(\.legacyMultiplier, s.legacyMultiplier)
        update(\.legacyIncline, s.legacyIncline)
        update(\.legacyResistance, s.legacyResistance)
        if let v = s.loggedAt { update(\.loggedAt, v) }
        if let v = s.avgHR { update(\.avgHR, v) }
        if let v = s.maxHR { update(\.maxHR, v) }
        if let v = s.repsRight { update(\.repsRight, v) }
        if let v = s.weightKgRight { update(\.weightKgRight, v) }
        if let v = s.resistanceLevel { update(\.resistanceLevel, v) }
        if let v = s.cadenceRpm { update(\.cadenceRpm, v) }
        update(\.targetLevel, s.targetLevel)
        update(\.targetCadenceRpm, s.targetCadenceRpm)
        update(\.targetCadenceMaxRpm, s.targetCadenceMaxRpm)
        if let v = s.ride { update(\.rideRaw, v) }
        return changed
    }

    static func key(_ name: String) -> String {
        name.lowercased().split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
}
#endif
