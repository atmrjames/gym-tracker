import SwiftUI
import SwiftData
import GymCore
import GymStore

struct LibraryView: View {
    @Query(sort: \Exercise.name) private var exercises: [Exercise]
    @State private var search = ""

    private var shown: [Exercise] {
        guard !search.isEmpty else { return exercises }
        return exercises.filter { e in
            ([e.name] + e.aliases).contains { $0.localizedCaseInsensitiveContains(search) }
                || Fmt.muscles(e.primaryMuscles).localizedCaseInsensitiveContains(search)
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
            .navigationTitle("Exercises (\(exercises.count))")
            .navigationDestination(for: Exercise.self) { ExerciseDetailView(exercise: $0) }
        }
    }
}

struct ExerciseDetailView: View {
    let exercise: Exercise

    private var sets: [WorkoutSet] {
        (exercise.uses ?? []).flatMap { $0.sets ?? [] }.filter { $0.statusRaw == SetStatus.completed.rawValue }
    }

    var body: some View {
        List {
            if let p = exercise.precautions {
                Section { Label(p, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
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
            Section("History") {
                row("Sets logged", "\(sets.count)")
                if let last = (exercise.uses ?? []).compactMap({ $0.block?.workout?.startedAt }).max() {
                    row("Last done", last.formatted(.dateTime.day().month().year()))
                }
            }
            if let notes = exercise.notes { Section("Notes") { Text(notes) } }
        }
        .navigationTitle(exercise.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private func row(_ label: String, _ value: String) -> some View {
        if !value.isEmpty { LabeledContent(label, value: value) }
    }
}
