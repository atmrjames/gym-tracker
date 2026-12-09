import SwiftUI
import Charts
import SwiftData
import GymCore
import GymStore

struct LibraryView: View {
    @Query(sort: \Exercise.name) private var exercises: [Exercise]
    @State private var search = ""
    @AppStorage("library.sort") private var sort = Sort.used
    @State private var muscle: Muscle?

    enum Sort: String, CaseIterable { case used = "Most used", recent = "Recently done", name = "Name" }

    private var shown: [Exercise] {
        var list = exercises
        if !search.isEmpty {
            list = list.filter { e in
                ([e.name] + e.aliases).contains { $0.localizedCaseInsensitiveContains(search) }
                    || Fmt.muscles(e.primaryMuscles).localizedCaseInsensitiveContains(search)
            }
        }
        if let muscle { list = list.filter { $0.primaryMuscles.contains(muscle.rawValue) || $0.secondaryMuscles.contains(muscle.rawValue) } }
        switch sort {
        case .name: return list
        case .used: return list.sorted { ($0.uses?.count ?? 0) > ($1.uses?.count ?? 0) }
        case .recent:
            let last = Dictionary(list.map { ($0.persistentModelID, $0.lastDone ?? .distantPast) }) { a, _ in a }
            return list.sorted { last[$0.persistentModelID]! > last[$1.persistentModelID]! }
        }
    }

    var body: some View {
        NavigationStack {
            List(shown) { e in
                NavigationLink(value: e) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(e.name)
                            if let p = e.preferenceRaw, p != ExercisePreference.occasional.rawValue {
                                Text(p.capitalized).font(.caption2).padding(.horizontal, 4)
                                    .background(.quaternary, in: .capsule)
                            }
                        }
                        Text(Fmt.muscles(e.primaryMuscles)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .searchable(text: $search, prompt: "Exercise or muscle")
            .navigationTitle(muscle.map { "\($0.displayName) (\(shown.count))" } ?? "Exercises (\(exercises.count))")
            .toolbar {
                Menu {
                    Picker("Sort", selection: $sort) { ForEach(Sort.allCases, id: \.self) { Text($0.rawValue) } }
                    Picker("Muscle", selection: $muscle) {
                        Text("All muscles").tag(Muscle?.none)
                        ForEach(Muscle.allCases, id: \.self) { Text($0.displayName).tag(Muscle?.some($0)) }
                    }
                } label: { Image(systemName: "line.3.horizontal.decrease.circle") }
            }
            .navigationDestination(for: Exercise.self) { ExerciseDetailView(exercise: $0) }
            .navigationDestination(for: Workout.self) { WorkoutDetailView(workout: $0) }
        }
    }
}

extension Exercise {
    var lastDone: Date? { (uses ?? []).compactMap { $0.block?.workout?.startedAt }.max() }

    /// Completed sessions of this exercise, from every workout that used it.
    var progress: ExerciseProgress {
        ExerciseProgress((uses ?? []).compactMap { use in
            guard let w = use.block?.workout, w.statusRaw == WorkoutStatus.completed.rawValue, let date = w.startedAt else { return nil }
            return .init(id: w.uid, date: date, sets: use.orderedSets.map(\.record), effortRPE: use.effortRPE)
        })
    }
}

struct ExerciseDetailView: View {
    let exercise: Exercise
    @State private var metric: ExerciseProgress.Metric?
    @State private var range = Range.year
    @State private var showAll = false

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
        let progress = exercise.progress
        let workouts = Dictionary((exercise.uses ?? []).compactMap { $0.block?.workout }.map { ($0.uid, $0) }) { a, _ in a }
        List {
            if let p = exercise.precautions {
                Section { Label(p, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            }
            if !progress.sessions.isEmpty {
                Section { chart(progress) }
                records(progress)
                Section("History (\(progress.sessions.count) sessions)") {
                    ForEach(showAll ? progress.sessions : Array(progress.sessions.prefix(10))) { s in
                        let row = VStack(alignment: .leading, spacing: 2) {
                            Text(s.date, format: .dateTime.weekday(.abbreviated).day().month().year()).font(.caption).foregroundStyle(.secondary)
                            Text(s.line)
                        }
                        if let w = workouts[s.id] { NavigationLink(value: w) { row } } else { row }
                    }
                    if progress.sessions.count > 10 && !showAll { Button("Show all") { showAll = true } }
                }
            }
            Section("Muscles") {
                row("Primary", Fmt.muscles(exercise.primaryMuscles))
                row("Secondary", Fmt.muscles(exercise.secondaryMuscles))
                row("Tertiary", Fmt.muscles(exercise.tertiaryMuscles))
            }
            Section("Setup") {
                row("Equipment", exercise.equipmentNames.joined(separator: ", "))
                row("Measured as", exercise.measurementRaw)
                row("Weight", exercise.weightModeRaw ?? "")
                row("Sides", exercise.sideModeRaw ?? "")
                row("Priority", exercise.preferenceRaw ?? "")
                row("Default rest", exercise.defaultRestS.map { Fmt.duration(Double($0)) } ?? "")
                row("Also called", exercise.aliases.joined(separator: ", "))
            }
            if let notes = exercise.notes { Section("Notes") { Text(notes) } }
            if let link = exercise.link, let url = URL(string: link) { Section { Link("Video or guide", destination: url) } }
        }
        .navigationTitle(exercise.name)
        .navigationBarTitleDisplayMode(.inline)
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
                Chart(points, id: \.date) { p in
                    LineMark(x: .value("Date", p.date), y: .value(chosen.rawValue, p.value))
                    PointMark(x: .value("Date", p.date), y: .value(chosen.rawValue, p.value)).symbolSize(20)
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .frame(height: 160)
            }
            Picker("Period", selection: $range) { ForEach(Range.allCases, id: \.self) { Text($0.rawValue) } }
                .pickerStyle(.segmented)
            Text(unit(chosen)).font(.caption2).foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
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

    @ViewBuilder private func row(_ label: String, _ value: String) -> some View {
        if !value.isEmpty { LabeledContent(label, value: value) }
    }
}
