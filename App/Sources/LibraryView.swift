import SwiftUI
import Charts
import SwiftData
import GymCore
import GymStore

struct LibraryView: View {
    @Query(sort: \Exercise.name) private var exercises: [Exercise]
    @State private var search = ""
    /// Name order to start with, so every exercise is where its letter is (James, 18 Dec); a new key, so it applies
    /// to a list last left in another order.
    @AppStorage("library.order") private var sort = Sort.name
    @State private var muscle: Muscle?
    /// Opened filtered to a muscle, from the recovery map (James, 15 Dec).
    init(muscle: Muscle? = nil) { _muscle = State(initialValue: muscle) }
    @State private var region: ExerciseClass.Region?
    @State private var pattern: ExerciseClass.Pattern?
    @State private var activity = ActivityLog.shared
    @Environment(\.modelContext) private var context

    enum Sort: String, CaseIterable { case used = "Most used", recent = "Recently done", name = "Name", muscle = "Muscle", priority = "Priority" }
    /// Filter by priority (James, 18 Dec): "" is normal.
    @State private var priority: String?
    static let priorities: [(tag: String, label: String)] = [("preferred", "Preferred"), ("", "Normal"), ("low", "Low"), ("avoid", "Avoid")]
    private static func rank(_ e: Exercise) -> Int { priorities.firstIndex { $0.tag == e.priority } ?? 1 }

    private var usage: [PersistentIdentifier: ExerciseUsage] { activity.usage }

    private var title: String {
        let parts = [region.map { ExerciseClass(region: $0).label }, pattern.map { $0.rawValue.capitalized },
                     muscle.map(\.displayName), priority.map { p in Self.priorities.first { $0.tag == p }!.label }].compactMap { $0 }
        return parts.isEmpty ? "Exercises (\(exercises.count))" : parts.joined(separator: " · ") + " (\(shown.count))"
    }

    private var filtered: Bool { muscle != nil || region != nil || pattern != nil || priority != nil }

    private var shown: [Exercise] {
        var list = exercises
        if !search.isEmpty {
            list = list.filter { e in
                ExerciseSearch.matches(search, name: e.name, aliases: e.aliases)
                    || e.exerciseClass.region == .mobility && Stretches.matches(search, name: e.name, aliases: e.aliases)
                    || Fmt.muscles(e.primaryMuscles).localizedCaseInsensitiveContains(search)
            }
        }
        if let region { list = list.filter { $0.exerciseClass.region == region } }
        if let pattern { list = list.filter { $0.exerciseClass.pattern == pattern } }
        if let muscle { list = list.filter { $0.primaryMuscles.contains(muscle.rawValue) || $0.secondaryMuscles.contains(muscle.rawValue) } }
        if let priority { list = list.filter { $0.priority == priority } }
        switch sort {
        case .name: return list
        case .priority: return list.sorted { (Self.rank($0), $0.name) < (Self.rank($1), $1.name) }
        case .muscle:
            return list.sorted { (Fmt.muscles($0.primaryMuscles), $0.name) < (Fmt.muscles($1.primaryMuscles), $1.name) }
        // Counts and dates come from the background build: walking every exercise's uses here made the tab slow.
        case .used: return list.sorted { (usage[$0.persistentModelID]?.count ?? 0) > (usage[$1.persistentModelID]?.count ?? 0) }
        case .recent:
            return list.sorted { (usage[$0.persistentModelID]?.last ?? .distantPast) > (usage[$1.persistentModelID]?.last ?? .distantPast) }
        }
    }

    private func row(_ e: Exercise) -> some View {
                NavigationLink(value: e) {
                    HStack(spacing: 10) {
                    ExerciseIcon(exercise: e, name: e.name)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(e.name).lineLimit(1)
                            PriorityTag(exercise: e)
                        }
                        let muscles = Fmt.muscles(e.primaryMuscles)
                        Text([muscles == e.muscleGroup.label ? "" : e.muscleGroup.label, muscles,
                              usage[e.persistentModelID]?.last.map { "last " + $0.formatted(Date.FormatStyle.dateTime.day().month().withYear(unlessThisYear: $0)) } ?? ""]
                                .filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    // Times done (James, 11 Dec): workouts it was in, not blocks (a ramp block and its sets are one).
                    if let n = usage[e.persistentModelID]?.count, n > 0 {
                        Text("\(n)×").font(.subheadline.monospacedDigit().weight(.semibold)).foregroundStyle(.secondary)
                    }
                    }
                }
    }

    var body: some View {
        // Pushed from Settings (James, 12 Dec: no tab bar), inside its navigation stack.
        Group {
            List {
                if filtered {
                    // Plain to see and one tap away (James, 11 Dec): the toolbar icon alone was easy to miss.
                    Button { muscle = nil; region = nil; pattern = nil; priority = nil } label: {
                        Label("Clear filters", systemImage: "xmark.circle.fill")
                    }
                }
                // Letters down the right edge to run a finger along, in name order (James, 18 Dec).
                if sort == .name && search.isEmpty {
                    ForEach(Letters.grouped(shown, by: \.name), id: \.letter) { g in
                        Section(g.letter) { ForEach(g.items) { row($0) } }.sectionIndexLabel(Text(g.letter))
                    }
                } else if sort == .priority {
                    // A section for each priority (James, 18 Dec).
                    let list = shown
                    ForEach(Self.priorities, id: \.tag) { p in
                        let items = list.filter { $0.priority == p.tag }
                        if !items.isEmpty { Section(p.label) { ForEach(items) { row($0) } } }
                    }
                } else {
                    ForEach(shown) { row($0) }
                }
            }
            .listSectionIndexVisibility(sort == .name && search.isEmpty ? .visible : .hidden)
            .searchable(text: $search, prompt: "Exercise or muscle")
            .task { await activity.refresh(context.container) }
            .navigationTitle(title)
            .toolbar {
                Menu {
                    Picker("Sort by", selection: $sort) { ForEach(Sort.allCases, id: \.self) { Text($0.rawValue) } }
                } label: { Image(systemName: "arrow.up.arrow.down") }
                Menu {
                    Picker("Priority", selection: $priority) {
                        Text("Any priority").tag(String?.none)
                        ForEach(Self.priorities, id: \.tag) { Text($0.label).tag(String?.some($0.tag)) }
                    }
                    Picker("Push or pull", selection: $pattern) {
                        Text("Push and pull").tag(ExerciseClass.Pattern?.none)
                        Text("Push").tag(ExerciseClass.Pattern?.some(.push))
                        Text("Pull").tag(ExerciseClass.Pattern?.some(.pull))
                    }
                    Picker("Type", selection: $region) {
                        Text("All types").tag(ExerciseClass.Region?.none)
                        ForEach(ExerciseClass.Region.allCases, id: \.self) { Text(ExerciseClass(region: $0).label).tag(ExerciseClass.Region?.some($0)) }
                    }
                    Picker("Muscle", selection: $muscle) {
                        Text("All muscles").tag(Muscle?.none)
                        ForEach(Muscle.allCases, id: \.self) { Text($0.displayName).tag(Muscle?.some($0)) }
                    }
                } label: {
                    Image(systemName: filtered ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                }
            }
            // A muscle already sits in one type (upper, lower, core), so the two filters replace each other.
            .onChange(of: muscle) { _, m in if m != nil { region = nil } }
            .onChange(of: region) { _, r in if r != nil { muscle = nil } }
        }
    }
}

/// A list cut up by first letter, for the letters down its edge; anything else is under #.
enum Letters {
    static func grouped<T>(_ items: [T], by name: (T) -> String) -> [(letter: String, items: [T])] {
        let groups = Dictionary(grouping: items) { item in
            let c = name(item).folding(options: .diacriticInsensitive, locale: nil).prefix(1).uppercased()
            return c.first.map { ("A"..."Z").contains(String($0)) } == true ? c : "#"
        }
        return groups.keys.sorted { ($0 == "#" ? "~" : $0) < ($1 == "#" ? "~" : $1) }.map { k in
            (k, groups[k]!.sorted { name($0).localizedCaseInsensitiveCompare(name($1)) == .orderedAscending })
        }
    }
}

extension Exercise {
    var lastDone: Date? { (uses ?? []).compactMap { $0.block?.workout?.startedAt }.max() }

    /// Completed sessions of this exercise, from every workout that used it.
    var progress: ExerciseProgress {
        ExerciseProgress((uses ?? []).compactMap { use in
            guard let w = use.block?.workout, w.statusRaw == WorkoutStatus.completed.rawValue, let date = w.startedAt else { return nil }
            return .init(id: w.uid, date: date, sets: use.orderedSets.map(\.record), effortRPE: use.effortRPE, equipment: use.equipment)
        })
    }
}

struct ExerciseDetailView: View {
    let exercise: Exercise
    @Environment(\.modelContext) private var context
    /// Built off the main thread (walking every use of a common exercise took about 100 ms), with each session's
    /// workout so its row can open it.
    @State private var loaded: (progress: ExerciseProgress, workouts: [UUID: PersistentIdentifier])?
    @State private var metric: ExerciseProgress.Metric?
    @State private var range = Range.year
    @State private var showAll = false
    @State private var pickingSymbol = false
    /// Charts and records for one kind of equipment, for an exercise done several ways (James, 19 Dec).
    @State private var gear: String?
    @State private var newAlias = ""
    @State private var confirmSplit = false

    enum Range: String, CaseIterable {
        case quarter = "3M", year = "1Y", all = "All"
        var since: Date {
            switch self {
            case .quarter: Calendar.current.date(byAdding: .month, value: -3, to: .now)!
            case .year: Calendar.current.date(byAdding: .year, value: -1, to: .now)!
            case .all: .distantPast
            }
        }
    }

    var body: some View {
        let all = loaded?.progress ?? ExerciseProgress([])
        let progress = all.only(gear.flatMap { all.equipmentUsed.contains($0) ? $0 : nil })
        let workouts = loaded?.workouts ?? [:]
        List {
            let c = exercise.exerciseClass
            Section {
                HStack(spacing: 16) {
                    let colour = exercise.colour
                    // Tap to pick another symbol (James, 14 Dec: custom symbols).
                    Button { pickingSymbol = true } label: {
                        Group {
                            if exercise.symbol == nil, let glyph = exercise.glyph {
                                ExerciseGlyphView(glyph: glyph).frame(width: 46, height: 46)
                            } else {
                                Image(systemName: ExerciseIcon.checked(exercise.symbol ?? c.symbol(name: exercise.name)))
                                    .font(.system(size: 40))
                            }
                        }
                        .foregroundStyle(colour)
                            .frame(width: 64, height: 64)
                            .background(colour.opacity(0.15), in: .rect(cornerRadius: 16))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Change the symbol")
                    .sheet(isPresented: $pickingSymbol) { NavigationStack { SymbolPicker(exercise: exercise) } }
                    // The exercise first and biggest; its muscle group a small coloured tag above it, as on a
                    // Health workout's page (James, 16 Dec).
                    VStack(alignment: .leading, spacing: 2) {
                        Text(exercise.muscleGroup.label.uppercased()).font(.caption.weight(.heavy)).foregroundStyle(colour)
                        Text(exercise.name).font(.title2.bold()).lineLimit(2).minimumScaleFactor(0.8)
                        Text(c.label + " · " + Fmt.muscles(exercise.primaryMuscles)).font(.subheadline).foregroundStyle(.secondary)
                        if !progress.sessions.isEmpty {
                            Text("Done \(progress.sessions.count) time\(progress.sessions.count == 1 ? "" : "s")").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.vertical, 4)
            }
            if let p = exercise.precautions {
                Section { Label(p, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            }
            SetupSection(exercise: exercise)
            CoachingSection(exercise: exercise)
            PainTrend(exercise: exercise)
            // His priority near the top, where it's seen, and changeable here (James, 18 Dec).
            ExercisePreferenceSection(exercise: exercise)
            if !all.equipmentUsed.isEmpty {
                Section {
                    Picker("Equipment", selection: $gear) {
                        Text("All equipment").tag(String?.none)
                        ForEach(all.equipmentUsed, id: \.self) { Text($0).tag(Optional($0)) }
                    }
                } footer: { Text("Weights on different equipment don't compare, so charts and records can show one at a time.") }
            }
            if !progress.sessions.isEmpty {
                Section { chart(progress) }
                records(progress)
                Section("History (\(progress.sessions.count) sessions)") {
                    ForEach(showAll ? progress.sessions : Array(progress.sessions.prefix(10))) { s in
                        let row = VStack(alignment: .leading, spacing: 2) {
                            Text(s.date, format: .dateTime.weekday(.abbreviated).day().month().year()).font(.caption).foregroundStyle(.secondary)
                            Text((gear == nil && !all.equipmentUsed.isEmpty ? (s.equipment.map { "\($0): " } ?? "") : "") + s.line)
                        }
                        if let id = workouts[s.id], let w = context.model(for: id) as? Workout { NavigationLink(value: w) { row } } else { row }
                    }
                    if progress.sessions.count > 10 && !showAll { Button("Show all") { showAll = true } }
                }
            }
            if !(exercise.primaryMuscles + exercise.secondaryMuscles + exercise.tertiaryMuscles).isEmpty {
                Section("Muscles") {
                    MuscleRows(exercise: exercise)
                }
            }
            Section("Equipment") {
                EquipmentPhotos(exercise: exercise)
                let options = exercise.options
                if options.count > 1 {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Done with").foregroundStyle(.secondary)
                        ForEach(options, id: \.self) { o in
                            VStack(alignment: .leading, spacing: 1) {
                                Text("• " + o.label + (o.weightMode.map { " (\(Self.label($0.rawValue).lowercased()))" } ?? ""))
                                // This way's own say (Claude, 19 Dec): dumbbells low while the machine is fine.
                                if let p = o.preference {
                                    Text(ExercisePreferenceSection.label(p)).font(.caption).foregroundStyle(p == .avoid ? .red : .secondary)
                                }
                                if let pre = o.precautions { Text(pre).font(.caption).foregroundStyle(.secondary) }
                            }
                        }
                    }
                } else {
                    row("Equipment", exercise.equipmentNames.joined(separator: ", "))
                }
                row("Measured as", Self.label(exercise.measurementRaw))
                row("Weight", Self.label(exercise.weightModeRaw))
                row("Sides", Self.label(exercise.sideModeRaw))
                row("Default rest", exercise.defaultRestS.map { Fmt.duration(Double($0)) } ?? "")
            }
            // Its other names (James, 19 Dec): what plans and old history may call it. Editable.
            Section {
                ForEach(exercise.aliases, id: \.self) { Text($0) }
                    .onDelete { i in exercise.aliases.remove(atOffsets: i); try? context.save(); Exporter.shared.schedule() }
                HStack {
                    TextField("Add another name", text: $newAlias).submitLabel(.done).onSubmit(addAlias)
                    if !newAlias.isEmpty { Button("Add", action: addAlias) }
                }
            } header: { Text("Also known as") } footer: {
                Text("Plans and history under any of these names count as \(exercise.name).")
            }
            if let from = exercise.mergedFrom, !from.isEmpty {
                Section {
                    Button(from.count > 1 ? "Split back into \(from.joined(separator: ", "))" : "Undo the rename to \(exercise.name)",
                           systemImage: "arrow.triangle.branch") { confirmSplit = true }
                } footer: {
                    Text(from.count > 1 ? "Merged from these on 19 Dec. Splitting puts each back with the history logged under its name." : "Was \(from[0]).")
                }
            }
            ExerciseNotesSection(exercise: exercise)
            if let link = exercise.link, let url = URL(string: link) { Section { Link("Video or guide", destination: url) } }
        }
        .navigationTitle(exercise.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .primaryAction) { LookUpButton(name: exercise.name, category: exercise.categoryRaw.flatMap(ExerciseCategory.init)) } }
        .confirmationDialog("Split \(exercise.name) back?", isPresented: $confirmSplit, titleVisibility: .visible) {
            Button("Split back") {
                try? GymStore(context).split(exercise)
                Exporter.shared.schedule()
            }
        }
        .task {
            let id = exercise.persistentModelID
            loaded = try? await Background.run(context.container) { ctx in
                guard let e = ctx.model(for: id) as? Exercise else { return (ExerciseProgress([]), [:]) }
                let ids = Dictionary((e.uses ?? []).compactMap { $0.block?.workout }.map { ($0.uid, $0.persistentModelID) }) { a, _ in a }
                return (e.progress, ids)
            }
        }
    }

    private func addAlias() {
        let n = newAlias.trimmingCharacters(in: .whitespaces)
        newAlias = ""
        guard !n.isEmpty, n.lowercased() != exercise.name.lowercased(), !exercise.aliases.contains(where: { $0.lowercased() == n.lowercased() }) else { return }
        exercise.aliases.append(n)
        try? context.save()
        Exporter.shared.schedule()
    }

    @ViewBuilder private func chart(_ progress: ExerciseProgress) -> some View {
        let metrics = progress.metrics
        let chosen = metric.flatMap { metrics.contains($0) ? $0 : nil } ?? metrics.first ?? .topWeight
        let points = progress.series(chosen, since: range.since)
        VStack(alignment: .leading, spacing: 8) {
            if metrics.count > 1 {
                Picker("Measure", selection: Binding(get: { chosen }, set: { metric = $0 })) {
                    ForEach(metrics) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            if points.isEmpty {
                Text("Nothing in this period.").font(.caption).foregroundStyle(.secondary).frame(height: 160)
            } else {
                let trend = Self.trend(points.map { ($0.date, $0.value) })
                Chart {
                    ForEach(points, id: \.date) { p in
                        LineMark(x: .value("Date", p.date), y: .value(chosen.rawValue, p.value), series: .value("Series", "Sessions"))
                        PointMark(x: .value("Date", p.date), y: .value(chosen.rawValue, p.value)).symbolSize(20)
                    }
                    // A straight best-fit line over the period (James, 16 Dec).
                    if let trend {
                        ForEach([trend.from, trend.to], id: \.date) { t in
                            LineMark(x: .value("Date", t.date), y: .value(chosen.rawValue, t.value), series: .value("Series", "Trend"))
                                .foregroundStyle(.orange)
                                .lineStyle(StrokeStyle(lineWidth: 2, dash: [5, 4]))
                        }
                    }
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .frame(height: 160)
            }
            Picker("Period", selection: $range) { ForEach(Range.allCases, id: \.self) { Text($0.rawValue) } }
                .pickerStyle(.segmented)
            HStack {
                Text(unit(chosen))
                Spacer()
                if let trend = Self.trend(points.map { ($0.date, $0.value) }) {
                    let perMonth = trend.slopePerDay * 30.4
                    // Icon tight against its label (James, 17 Dec).
                    HStack(spacing: 3) {
                        Image(systemName: "line.diagonal")
                        Text(String(format: "Trend %@%.1f a month", perMonth >= 0 ? "+" : "−", abs(perMonth)))
                    }
                    .foregroundStyle(.orange)
                }
            }
            .font(.caption2).foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }

    /// Least-squares line through the points: its ends at the first and last date. Needs three sessions.
    static func trend(_ points: [(date: Date, value: Double)]) -> (from: (date: Date, value: Double), to: (date: Date, value: Double), slopePerDay: Double)? {
        guard points.count >= 3, let first = points.first?.date, let last = points.last?.date, last > first else { return nil }
        let xs = points.map { $0.date.timeIntervalSince(first) / 86_400 }
        let ys = points.map(\.value)
        let n = Double(points.count)
        let mx = xs.reduce(0, +) / n, my = ys.reduce(0, +) / n
        let sxx = zip(xs, xs).map { ($0 - mx) * ($1 - mx) }.reduce(0, +)
        guard sxx > 0 else { return nil }
        let slope = zip(xs, ys).map { ($0 - mx) * ($1 - my) }.reduce(0, +) / sxx
        let at = { (x: Double) in my + slope * (x - mx) }
        let span = last.timeIntervalSince(first) / 86_400
        return (from: (date: first, value: at(0)), to: (date: last, value: at(span)), slopePerDay: slope)
    }

    @ViewBuilder private func records(_ progress: ExerciseProgress) -> some View {
        let atWeight = progress.repsAtWeight
        if progress.heaviest != nil || progress.mostReps != nil {
            Section("Personal records") {
                if let h = progress.heaviest { record("Heaviest", "\(Fmt.kg(h.kg ?? 0)) × \(h.reps ?? 0)", h.date) }
                if let b = progress.bestSet {
                    record("Best set", "\(Fmt.kg(b.kg ?? 0)) × \(b.reps ?? 0) = \(Fmt.kg(((b.kg ?? 0) * Double(b.reps ?? 0)).rounded()))", b.date)
                }
                if progress.heaviest == nil, let r = progress.mostReps { record("Most reps", "\(r.reps ?? 0)", r.date) }
                if atWeight.count > 1 {
                    DisclosureGroup("Most reps at each weight") {
                        ForEach(atWeight, id: \.kg) { b in record(Fmt.kg(b.kg ?? 0), "\(b.reps ?? 0) reps", b.date) }
                    }
                }
            }
        }
    }

    private func record(_ label: String, _ value: String, _ date: Date) -> some View {
        LabeledContent {
            VStack(alignment: .trailing) {
                Text(value)
                Text(date, format: .dateTime.day().month().year()).font(.caption2)
            }
        } label: { Text(label) }
    }

    private func unit(_ metric: ExerciseProgress.Metric) -> String {
        switch metric {
        case .topWeight: "Heaviest working set each session, kg"
        case .volume: "Reps × kg over working sets each session"
        case .bestReps: "Most reps in one working set each session"
        case .duration: "Minutes each session"
        }
    }

    /// Friendly names for the stored measurement, weight and side modes.
    static func label(_ raw: String?) -> String {
        switch raw {
        case nil: ""
        case "repsWeight": "Reps × weight"
        case "repsOnly": "Reps only"
        case "duration": "Time"
        case "durationDistance": "Time and distance"
        case "stack": "Weight stack"
        case "total": "Total weight"
        case "perSide": "Per hand or side"
        case "bodyweight": "Bodyweight"
        case "bodyweightPlus": "Bodyweight plus added weight"
        case "assisted": "Assisted"
        case "bilateral": "Both sides together"
        case "alternating": "Alternating"
        case "eachSide": "Each side in turn"
        case let other?: other
        }
    }

    @ViewBuilder private func row(_ label: String, _ value: String) -> some View {
        if !value.isEmpty { LabeledContent(label, value: value) }
    }
}

/// Apple's fitness symbols to choose from for an exercise; Automatic goes back to the one worked out from it.
struct SymbolPicker: View {
    let exercise: Exercise
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    static let symbols = [
        "dumbbell.fill", "figure.strengthtraining.traditional", "figure.strengthtraining.functional", "figure.cross.training",
        "figure.core.training", "figure.highintensity.intervaltraining", "figure.step.training", "figure.stairs",
        "figure.arms.open", "figure.flexibility", "figure.yoga", "figure.pilates", "figure.rolling", "figure.cooldown",
        "figure.mixed.cardio", "figure.rower", "figure.indoor.cycle", "figure.elliptical", "figure.run", "figure.run.treadmill",
        "figure.walk", "figure.walk.treadmill", "figure.stair.stepper", "figure.jumprope", "figure.boxing", "figure.kickboxing",
        "figure.climbing", "figure.pool.swim", "figure.hand.cycling", "figure.martial.arts", "figure.barre", "figure.taichi",
        "figure.wrestling", "figure.gymnastics", "figure.play", "figure.mind.and.body", "scalemass.fill", "bolt.heart.fill",
        "flame.fill", "heart.fill", "lungs.fill", "hand.raised.fill", "hand.point.up.left.fill", "arrow.up.and.down",
        "arrow.left.and.right", "arrow.triangle.2.circlepath", "circle.grid.cross.fill", "target",
    ]

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 64))], spacing: 12) {
                ForEach(Self.symbols.filter { UIImage(systemName: $0) != nil }, id: \.self) { name in
                    Button { set(name) } label: {
                        Image(systemName: name).font(.title).frame(width: 60, height: 60)
                            .foregroundStyle(exercise.colour)
                            .background(exercise.symbol == name ? exercise.colour.opacity(0.25) : Color(.secondarySystemFill), in: .rect(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding()
        }
        .navigationTitle("Symbol")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Automatic") { set(nil) } }
            ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
        }
    }

    private func set(_ name: String?) {
        exercise.symbol = name
        try? context.save()
        dismiss()
    }
}


/// Pain scores on this exercise over time, during and the next morning (Claude, 20 Dec), with the physio's limit.
struct PainTrend: View {
    let exercise: Exercise
    private struct Point: Identifiable { var date: Date; var score: Int; var kind: String; var id: String { "\(date)\(kind)" } }

    var body: some View {
        let points = (exercise.uses ?? []).compactMap { u -> [Point]? in
            guard let d = u.block?.workout?.startedAt, u.block?.workout?.statusRaw == "completed" else { return nil }
            return [u.painScore.map { Point(date: d, score: $0, kind: "During") },
                    u.painNextDay.map { Point(date: d.addingTimeInterval(86_400), score: $0, kind: "Next morning") }].compactMap { $0 }
        }.flatMap { $0 }.sorted { $0.date < $1.date }
        if !points.isEmpty {
            Section("Pain") {
                Chart {
                    RuleMark(y: .value("Limit", PainLog.limit)).foregroundStyle(.orange.opacity(0.6))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    ForEach(points) { p in
                        LineMark(x: .value("Day", p.date), y: .value("Pain", p.score)).foregroundStyle(by: .value("When", p.kind))
                        PointMark(x: .value("Day", p.date), y: .value("Pain", p.score)).foregroundStyle(by: .value("When", p.kind))
                    }
                }
                .chartYScale(domain: 0...10)
                // Days only: with a day or two of data the default labels showed hours ("19 Dec at 10").
                .chartXAxis {
                    AxisMarks(values: .stride(by: .day, count: max(1, Int((points.last?.date ?? .now).timeIntervalSince(points.first?.date ?? .now) / 86400) / 5))) {
                        AxisGridLine(); AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                    }
                }
                .frame(height: 160)
                if let last = points.last, last.score > PainLog.limit {
                    Label("Last score \(last.score)/10 is over the physio's 2-3/10 limit", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange).font(.footnote)
                }
            }
        }
    }
}

/// Opens a Google search for the exercise in the browser (James, 20 Dec).
struct LookUpButton: View {
    let name: String
    var category: ExerciseCategory? = nil

    var body: some View {
        if let url = Self.url(name, category: category) {
            Link(destination: url) { Label("Look up", systemImage: "safari") }
                .accessibilityLabel("Look up \(name) on Google")
        }
    }

    /// "Cat Cow stretch", "Lat Pulldown exercise": the word keeps short names like "Superman" on topic.
    static func url(_ name: String, category: ExerciseCategory?) -> URL? {
        var c = URLComponents(string: "https://www.google.com/search")
        c?.queryItems = [URLQueryItem(name: "q", value: name + (category == .mobility ? " stretch" : " exercise"))]
        return c?.url
    }
}
