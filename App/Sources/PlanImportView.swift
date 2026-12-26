import SwiftUI
import SwiftData
import GymCore
import GymStore

/// Text waiting to be previewed as a plan (pasted, picked or shared into the app).
struct PendingPlan: Identifiable {
    let id = UUID()
    let text: String
    /// A workout to add the plan to (pasted into a workout started with no plan) instead of saving a new one.
    var appendTo: UUID? = nil
    /// From Home's Start button: start straight away if nothing needs a decision, else show the preview.
    var autoStart = false
    /// A plan Claude sent: marked imported on the server once saved here.
    var cloudPlanID: String? = nil
    /// Claude's new version of a plan already saved here: put in place without opening it.
    var quiet = false
}

@MainActor @Observable
final class AppRouter {
    /// One router, so Shortcuts actions and the widget can open things too.
    static let shared = AppRouter()
    var pendingPlan: PendingPlan?
    /// A plan that can't be saved as it is: the preview shows why.
    var previewPlan: PendingPlan?
    var notice: String?
    /// A workout for Home to open (a plan started straight from its preview).
    var openWorkout: UUID?
    /// An exercise for Home to open, and a search to show (Siri and Spotlight).
    var openExercise: UUID?
    var search: SearchRequest?

    /// Routes a file opened from another app or the share sheet.
    func open(_ url: URL) {
        guard url.isFileURL || url.scheme != "gymtracker" else { return }   // back from a shortcut: nothing to open
        do {
            let text = try ImportModel.read(url)
            let kind = CSVKind.detect(text)
            if kind == .plan { pendingPlan = PendingPlan(text: text) }
            else { notice = "That file is \(kind.fileDescription). Import FitBod history and the exercise library in Settings." }
        } catch {
            notice = "Couldn't read that file: \(error.localizedDescription)"
        }
    }
}

/// Spec section 3: the plan as it will run, with flags to resolve before saving. Nothing is snapped silently.
struct PlanImportView: View {
    let text: String
    var appendTo: UUID? = nil
    var autoStart = false
    var cloudPlanID: String? = nil
    @Environment(\.modelContext) private var context
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss

    @State private var parsed: PlanImport?
    @State private var library = ExerciseLibrary()
    @State private var loadChoices: [Int: Double] = [:]
    @State private var mapping: [String: String] = [:]
    @State private var existing: WorkoutStatus?
    @State private var saveError: String?

    private var plan: Plan? { parsed?.plan }
    private var problems: [PlanReview.LoadProblem] { plan.map { PlanReview.loadProblems($0, library: library) } ?? [] }
    private var unknown: [String] { plan.map { PlanReview.unknownExercises($0, library: library) } ?? [] }
    private var adjusted: Plan? { plan.map { PlanReview.apply($0, loads: loadChoices, mapping: mapping) } }
    private var canSave: Bool {
        parsed?.canSave == true && problems.allSatisfy { loadChoices[$0.line] != nil }
            && (appendTo != nil || existing == nil || existing == .planned)
    }

    var body: some View {
        NavigationStack {
            List {
                if let parsed, let plan {
                    header(plan)
                    if !problems.isEmpty { loadSection }
                    if !unknown.isEmpty { unknownSection }
                    issuesSection(parsed)
                    if let adjusted { preview(WorkoutRecord(plan: adjusted)) }
                } else if let parsed {
                    issuesSection(parsed)
                } else {
                    ProgressView()
                }
            }
            .navigationTitle("Plan preview")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(appendTo == nil ? "Save" : "Add") { save() }.disabled(!canSave) }
                if appendTo == nil {
                    ToolbarItem(placement: .bottomBar) {
                        Button { save(start: true) } label: {
                            Label("Start workout", systemImage: "play.fill").font(.headline).frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(!canSave)
                    }
                }
            }
            .task { load() }
        }
    }

    private func header(_ plan: Plan) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                Text(plan.workoutName).font(.title3.bold())
                Text([plan.workoutDate, plan.estMinutes.map { "about \($0) min" }, "\(plan.rows.count) rows"]
                    .compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if appendTo != nil {
                Label("Adds these exercises after the ones already in this workout.", systemImage: "text.badge.plus")
            } else {
            switch existing {
            case .planned?: Label("Replaces the saved plan with the same PlanID.", systemImage: "arrow.triangle.2.circlepath")
            case .some: Label("This plan has already been started, so it can't be replaced.", systemImage: "xmark.octagon")
                .foregroundStyle(.red)
            case nil: EmptyView()
            }
            }
            if let saveError { Text(saveError).foregroundStyle(.red) }
        }
    }

    private var loadSection: some View {
        Section {
            ForEach(problems) { p in
                VStack(alignment: .leading) {
                    Text("\(p.exercise): \(Fmt.kg(p.kg)) isn't on \(p.equipment)").font(.callout)
                    Picker("Use", selection: Binding(get: { loadChoices[p.line] }, set: { loadChoices[p.line] = $0 })) {
                        Text("Choose").tag(Double?.none)
                        if let lower = p.lower { Text(Fmt.kg(lower)).tag(Double?.some(lower)) }
                        if let higher = p.higher { Text(Fmt.kg(higher)).tag(Double?.some(higher)) }
                    }
                    .pickerStyle(.segmented)
                }
            }
        } header: { Text("Choose a weight") }
    }

    private var unknownSection: some View {
        Section {
            ForEach(unknown, id: \.self) { name in
                NavigationLink {
                    ExercisePicker(title: name, library: library) { mapping[name] = $0 }
                } label: {
                    LabeledContent(name, value: mapping[name].map { "→ \($0)" } ?? "Create new")
                }
            }
        } header: { Text("New exercises") } footer: {
            Text("Map each to one you already have (it's remembered as an alias), or leave it to be created.")
        }
    }

    private func issuesSection(_ parsed: PlanImport) -> some View {
        // Load and unknown-exercise warnings are handled above; show the rest.
        let shown = parsed.issues.filter { $0.severity == .error
            || !($0.message.contains("isn't available on") || $0.message.contains("isn't in your library")) }
        return Section("Checks") {
            if shown.isEmpty { Label("No other problems", systemImage: "checkmark.circle").foregroundStyle(.green) }
            ForEach(Array(shown.enumerated()), id: \.offset) { _, issue in
                Label(issue.description, systemImage: issue.severity == .error ? "xmark.octagon" : "exclamationmark.triangle")
                    .foregroundStyle(issue.severity == .error ? .red : .orange)
                    .font(.callout)
            }
        }
    }

    private func preview(_ record: WorkoutRecord) -> some View {
        // Ramp-only blocks done inside the superset after them show under their exercise there, fainter, as in
        // the workout; no tips here (James, 14 Dec).
        var hidden = Set<Int>()
        var extra: [String: [SetRecord]] = [:]   // "block index|exercise" → ramps
        var waiting: [(index: Int, name: String, sets: [SetRecord])] = []
        for (i, block) in record.blocks.enumerated() {
            if block.kind == .single {
                if block.exercises.count == 1, let e = block.exercises.first, !e.sets.isEmpty,
                   e.sets.allSatisfy({ $0.kind == .ramp || $0.kind == .warmup }) {
                    waiting.append((i, e.exercise, e.sets))
                } else { waiting = [] }
                continue
            }
            for w in waiting where block.exercises.contains(where: { $0.exercise.lowercased() == w.name.lowercased() }) {
                hidden.insert(w.index)
                extra["\(i)|\(w.name.lowercased())", default: []] += w.sets
            }
            waiting = []
        }
        // Blocks numbered as shown, and the warm-up and mobility singles at the start in one block (James, 15 Dec).
        struct Group { var title: String; var items: [(index: Int, entry: ExerciseEntry)] }
        var groups: [Group] = []
        var warming = true
        for (i, block) in record.blocks.enumerated() where !hidden.contains(i) {
            let warm = block.kind == .single && block.exercises.allSatisfy { e in
                !e.sets.isEmpty && e.sets.allSatisfy { $0.kind == .warmup || $0.kind == .mobility }
            }
            let items = block.exercises.map { (index: i, entry: $0) }
            if warm && warming {
                if groups.first?.title == "Warm-up" { groups[0].items += items }
                else { groups.append(Group(title: "Warm-up", items: items)) }
                continue
            }
            warming = false
            let n = groups.filter { $0.title != "Warm-up" }.count + 1
            groups.append(Group(title: block.kind == .single ? "Block \(n)" : "Block \(n) · \(block.kind.rawValue) × \(block.rounds)", items: items))
        }
        return ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
            Section(group.title) {
                ForEach(Array(group.items.enumerated()), id: \.offset) { _, item in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.entry.exercise).font(.headline)
                        ForEach(Array(((extra["\(item.index)|\(item.entry.exercise.lowercased())"] ?? []) + item.entry.sets).enumerated()), id: \.offset) { _, set in
                            Text(target(set)).font(.callout).foregroundStyle(set.kind == .working ? .primary : .secondary)
                        }
                    }
                }
            }
        }
    }

    private func target(_ s: SetRecord) -> String {
        var parts = [s.kind == .working ? "" : s.kind.rawValue.capitalized]
        if let reps = s.targetReps { parts.append("\(reps) reps") }
        if let kg = s.targetWeightKg { parts.append(Fmt.kg(kg)) }
        if let d = s.targetDurationS { parts.append(Fmt.duration(d)) }
        if let l = s.targetLevel { parts.append("level " + PlanParser.format(l)) }
        if let c = Ride.rpm(s.targetCadenceRpm, s.targetCadenceMaxRpm) { parts.append(c) }
        if let rir = s.targetRIR { parts.append("RIR \(rir)") }
        if let rest = s.restS { parts.append(rest == 0 ? "no rest" : "rest \(Fmt.duration(Double(rest)))") }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func load() {
        let store = GymStore(context)
        library = (try? store.library()) ?? ExerciseLibrary()
        let result = PlanParser.parse(text, library: library)
        parsed = result
        if let plan = result.plan, let w = try? store.workout(uid: WorkoutRecord(plan: plan).id) {
            existing = WorkoutStatus(rawValue: w.statusRaw)
        }
        // Nothing to resolve (no loads to choose, no new exercises, no errors): go straight to the workout.
        if autoStart, appendTo == nil, canSave, problems.isEmpty, unknown.isEmpty { save(start: true) }
    }

    private func save(start: Bool = false) {
        guard let adjusted else { return }
        do {
            let store = GymStore(context)
            var lib = library
            for name in unknown {
                if let target = mapping[name], var ref = lib.match(target) {
                    ref.aliases.append(name)
                    lib.upsert(ref)
                } else if mapping[name] == nil {
                    lib.add(PlanReview.newExercise(name, in: adjusted))
                }
            }
            try store.upsert(library: lib)
            if let appendTo {
                guard let w = try store.workout(uid: appendTo) else { saveError = "That workout is no longer here."; return }
                try store.append(WorkoutRecord(plan: adjusted), to: w)
                LiveWorkout.update(w)
                Exporter.shared.schedule()
            } else {
                let record = WorkoutRecord(plan: adjusted)
                try store.savePlan(record)
                if let offer = CloudSync.shared.plans.first(where: { $0.planId == cloudPlanID }) { ClaudeNotes.keep(offer.note, for: record.id) }
                if let cloudPlanID { CloudSync.shared.mark(planID: cloudPlanID, "imported") }
                if start, let w = try store.workout(uid: record.id) {
                    Session.start(w, context)
                    router.openWorkout = w.uid
                }
            }
            dismiss()
        } catch {
            saveError = error.localizedDescription
        }
    }
}

struct ExercisePicker: View {
    let title: String
    let library: ExerciseLibrary
    let choose: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @State private var search = ""
    /// Loaded here when the caller's library wasn't ready yet (James, 14 Dec: an empty list on a blank workout).
    @State private var loaded: ExerciseLibrary?

    var body: some View {
        let library = loaded ?? self.library
        List {
            if search.isEmpty {
                ForEach(Letters.grouped(library.exercises, by: \.name), id: \.letter) { g in
                    Section(g.letter) {
                        ForEach(g.items, id: \.name) { e in Button(e.name) { choose(e.name); dismiss() } }
                    }
                    .sectionIndexLabel(Text(g.letter))
                }
            }
            // Stretches are exercises like any other; "stretch" finds them all, whatever they're called (James, 17 Dec).
            // Alternative names count (James, 15 Dec): "chest press" finds Machine Bench Press.
            ForEach(library.exercises.filter { e in
                !search.isEmpty && (ExerciseSearch.matches(search, name: e.name, aliases: e.aliases)
                    || ExerciseClass(e).region == .mobility && Stretches.matches(search, name: e.name, aliases: e.aliases))
            }, id: \.name) { e in
                Button(e.name) { choose(e.name); dismiss() }
            }
        }
        .listSectionIndexVisibility(search.isEmpty ? .visible : .hidden)
        .searchable(text: $search)
        .navigationTitle(title)
        .task { if self.library.exercises.isEmpty { loaded = try? GymStore(context).library() } }
    }
}

/// One workout screen (James, 15 Dec): a plan goes straight into a workout and opens on the workout page, with
/// Start in the floating bar. What used to need the preview (a weight the equipment doesn't have, an exercise
/// that's new, other warnings) shows as a banner at the top of the workout to fix there. Only a plan that can't
/// be read at all still opens the preview, to show why.
@MainActor
enum PlanLoader {
    /// Something to fix or know about in a workout that came from a plan, kept until it's dealt with.
    struct Issue: Codable, Hashable, Identifiable {
        enum Kind: String, Codable { case load, unknown, note }
        var kind: Kind
        var exercise: String = ""
        var kg: Double? = nil
        var lower: Double? = nil
        var higher: Double? = nil
        var text: String = ""
        var id: String { "\(kind.rawValue)|\(exercise)|\(kg ?? -1)|\(text)" }
    }

    /// Returns false when the plan needs the preview (it can't be saved as it is).
    static func handle(_ pending: PendingPlan, router: AppRouter, _ context: ModelContext) -> Bool {
        let store = GymStore(context)
        var library = (try? store.library()) ?? ExerciseLibrary()
        let parsed = PlanParser.parse(pending.text, library: library)
        guard let plan = parsed.plan, parsed.canSave else { return false }
        var record = WorkoutRecord(plan: plan)
        // Warm-up stretches for the day's muscles in front, unless the plan has its own warm-up (James, 15 Dec).
        if pending.appendTo == nil, UserDefaults.standard.object(forKey: "stretches.auto") as? Bool ?? true {
            record = Stretches.withWarmUp(record, library: library)
        }
        do {
            if pending.appendTo == nil, let existing = try store.workout(uid: record.id), existing.statusRaw != WorkoutStatus.planned.rawValue {
                // Already started or done: open it rather than replace it.
                if let id = pending.cloudPlanID { CloudSync.shared.mark(planID: id, "imported") }
                router.openWorkout = existing.uid
                return true
            }
            var issues: [Issue] = PlanReview.loadProblems(plan, library: library).map {
                Issue(kind: .load, exercise: $0.exercise, kg: $0.kg, lower: $0.lower, higher: $0.higher, text: $0.equipment)
            }
            // One fix per exercise and weight, however many sets share it.
            issues = Array(Set(issues)).sorted { $0.exercise < $1.exercise }
            for name in PlanReview.unknownExercises(plan, library: library) {
                library.add(PlanReview.newExercise(name, in: plan))
                issues.append(Issue(kind: .unknown, exercise: name))
            }
            for w in parsed.warnings where !(w.message.contains("isn't available on") || w.message.contains("isn't in your library")) {
                issues.append(Issue(kind: .note, text: w.description))
            }
            for w in PlanReview.supersetWarnings(plan, library: library, equipment: (try? store.equipmentList()) ?? Equipment.gym) {
                issues.append(Issue(kind: .note, text: w))
            }
            try store.upsert(library: library)
            let target: Workout
            if let appendTo = pending.appendTo {
                guard let w = try store.workout(uid: appendTo) else { router.notice = "That workout is no longer here."; return true }
                try store.append(record, to: w)
                LiveWorkout.update(w)
                Exporter.shared.schedule()
                target = w
            } else {
                try store.savePlan(record)
                if let offer = CloudSync.shared.plans.first(where: { $0.planId == pending.cloudPlanID }) { ClaudeNotes.keep(offer.note, for: record.id) }
                if let id = pending.cloudPlanID { CloudSync.shared.mark(planID: id, "imported") }
                guard let w = try store.workout(uid: record.id) else { return true }
                target = w
            }
            set(issues + self.issues(for: target.uid), for: target.uid)
            // Start now (Claude's card, a widget, Shortcuts) starts at once when there's nothing to fix.
            if pending.autoStart, issues.allSatisfy({ $0.kind == .note }), target.statusRaw == WorkoutStatus.planned.rawValue {
                Session.start(target, context)
            }
            if pending.appendTo == nil && !pending.quiet { router.openWorkout = target.uid }
        } catch {
            router.notice = "Couldn't save the plan: \(error.localizedDescription)"
        }
        return true
    }

    // Kept by workout in UserDefaults, so the banner survives the app being closed.
    private static let key = "plan.issues"

    static func issues(for uid: UUID) -> [Issue] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let all = try? JSONDecoder().decode([String: [Issue]].self, from: data) else { return [] }
        return all[uid.uuidString] ?? []
    }

    static func set(_ issues: [Issue], for uid: UUID) {
        var all = (UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([String: [Issue]].self, from: $0) }) ?? [:]
        var seen = Set<String>()
        let unique = issues.filter { seen.insert($0.id).inserted }
        all[uid.uuidString] = unique.isEmpty ? nil : unique
        UserDefaults.standard.set(try? JSONEncoder().encode(all), forKey: key)
        PlanIssueStore.shared.version += 1
    }
}

/// Tells the banner to redraw when issues change.
@MainActor @Observable final class PlanIssueStore {
    static let shared = PlanIssueStore()
    var version = 0
}

/// The plan's problems at the top of the workout, each fixed in place (James, 15 Dec: a banner, not a screen).
struct PlanIssuesBanner: View {
    let workout: Workout
    @Environment(\.modelContext) private var context
    @State private var store = PlanIssueStore.shared
    @State private var matching: PlanLoader.Issue?
    @State private var library = ExerciseLibrary()

    var body: some View {
        let _ = store.version
        let issues = PlanLoader.issues(for: workout.uid)
        if !issues.isEmpty {
            Section {
                ForEach(issues) { issue in
                    switch issue.kind {
                    case .load:
                        VStack(alignment: .leading, spacing: 6) {
                            Label("\(issue.exercise): \(Fmt.kg(issue.kg ?? 0)) isn't on \(issue.text)", systemImage: "scalemass")
                                .font(.callout)
                            HStack {
                                if let lower = issue.lower { Button("Use \(Fmt.kg(lower))") { use(lower, issue) } }
                                if let higher = issue.higher { Button("Use \(Fmt.kg(higher))") { use(higher, issue) } }
                                Button("Keep") { drop(issue) }.tint(.secondary)
                            }
                            .buttonStyle(.bordered).font(.subheadline.weight(.semibold))
                        }
                    case .unknown:
                        VStack(alignment: .leading, spacing: 6) {
                            Label("\(issue.exercise) is new to the app", systemImage: "questionmark.circle").font(.callout)
                            HStack {
                                Button("Match one I have") { matching = issue }
                                Button("Keep as new") { drop(issue) }.tint(.secondary)
                            }
                            .buttonStyle(.bordered).font(.subheadline.weight(.semibold))
                        }
                    case .note:
                        HStack(alignment: .top) {
                            Label(issue.text, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.secondary)
                            Spacer()
                            Button { drop(issue) } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                        }
                    }
                }
            } header: {
                Label("Check the plan", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            .buttonStyle(.borderless)
            .sheet(item: $matching) { issue in
                NavigationStack {
                    ExercisePicker(title: issue.exercise, library: library) { match(issue, to: $0) }
                }
                .task { library = (try? GymStore(context).library()) ?? ExerciseLibrary() }
            }
        }
    }

    private var entries: [WorkoutExercise] { workout.orderedBlocks.flatMap(\.orderedExercises) }

    private func drop(_ issue: PlanLoader.Issue) {
        withAnimation { PlanLoader.set(PlanLoader.issues(for: workout.uid).filter { $0 != issue }, for: workout.uid) }
    }

    /// The chosen weight for every planned set of that exercise at the missing weight.
    private func use(_ kg: Double, _ issue: PlanLoader.Issue) {
        for e in entries where e.exerciseName == issue.exercise {
            for s in e.orderedSets where s.status == .planned && s.targetWeightKg == issue.kg {
                s.targetWeightKg = kg
                if s.weightKg == issue.kg { s.weightKg = kg }
            }
        }
        try? context.save()
        LiveWorkout.update(workout)
        drop(issue)
    }

    /// The new name becomes an alias of the chosen exercise, which takes its place; the stand-in made for it goes.
    private func match(_ issue: PlanLoader.Issue, to name: String) {
        let store = GymStore(context)
        if var lib = try? store.library(), var ref = lib.match(name) {
            ref.aliases.append(issue.exercise)
            lib.upsert(ref)
            try? store.upsert(library: lib)
        }
        for e in entries where e.exerciseName == issue.exercise { WorkoutEdit.swap(e, to: name, context) }
        let gone = issue.exercise
        var d = FetchDescriptor<Exercise>(predicate: #Predicate { $0.name == gone })
        d.fetchLimit = 1
        if let stand = try? context.fetch(d).first, (stand.uses ?? []).isEmpty {
            Background.delete { context.delete(stand); try? context.save() }
        }
        LiveWorkout.update(workout)
        drop(issue)
    }
}
