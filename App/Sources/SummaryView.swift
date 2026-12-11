import SwiftUI
import SwiftData
import UIKit
import GymCore
import GymStore

extension Workout {
    /// Summary with PRs and "vs last" measured against workouts done before this one.
    var summary: WorkoutSummary {
        let start = startedAt ?? .distantFuture
        func earlier(_ use: WorkoutExercise) -> Bool {
            guard let w = use.block?.workout, w !== self, w.status == .completed else { return false }
            return (w.startedAt ?? .distantPast) < start
        }
        func working(_ use: WorkoutExercise) -> [SetRecord] {
            use.orderedSets.filter { $0.status == .completed && $0.kind == .working }.map(\.record)
        }
        let entries = orderedBlocks.flatMap(\.orderedExercises)
        return WorkoutSummary(
            name: sourceRaw == WorkoutSource.fitbod.rawValue ? "" : name, startedAt: startedAt, endedAt: endedAt,
            sessionRPE: sessionRPE, notes: notes,
            exercises: entries.map { e in
                let previous = (e.exercise?.uses ?? []).filter(earlier)
                let last = previous.max { ($0.block?.workout?.startedAt ?? .distantPast) < ($1.block?.workout?.startedAt ?? .distantPast) }
                return .init(name: e.exerciseName,
                             primaryMuscles: (e.exercise?.primaryMuscles ?? []).compactMap(Muscle.init(rawValue:)),
                             sets: e.orderedSets.map(\.record), effortRPE: e.effortRPE, tags: e.feedbackTags,
                             notes: e.notes, history: previous.flatMap(working), lastTime: last.map(working) ?? [])
            })
    }
}

/// After End, and from History: totals, PRs, session effort, notes and Copy summary for the AI.
struct WorkoutSummaryView: View {
    @Bindable var workout: Workout
    @Environment(\.modelContext) private var context
    @State private var copied = false
    @State private var notes = ""
    @State private var calories: Double?
    @FocusState private var editingNotes: Bool

    var body: some View {
        let s = workout.summary
        List {
            Section {
                LabeledContent("Duration", value: s.durationS.map(Fmt.minutes) ?? "–")
                LabeledContent("Sets", value: "\(s.completedSets)" + (s.skippedSets > 0 ? " (\(s.skippedSets) skipped)" : ""))
                if s.volumeKg > 0 { LabeledContent("Volume", value: Fmt.kg(s.volumeKg.rounded())) }
                if let calories { LabeledContent("Active calories", value: "\(Int(calories.rounded())) kcal") }
                if !s.musclesWorked.isEmpty {
                    LabeledContent("Muscles", value: s.musclesWorked.map(\.displayName).joined(separator: ", "))
                }
            }
            let records = s.records
            if !records.isEmpty {
                Section("Personal records") {
                    ForEach(records.map(\.text), id: \.self) { Label($0, systemImage: "trophy.fill").foregroundStyle(.orange) }
                }
            }
            Section {
                effort
            } header: {
                Text("How hard was the workout?")
            } footer: {
                Text("1 easy, 10 all out. Saved as the session effort" + (workout.healthKitWorkoutID == nil ? "." : " and as the effort score in Apple Fitness."))
            }
            Section("Notes") {
                TextField("How it went, anything to change", text: $notes, axis: .vertical)
                    .lineLimit(2...6).focused($editingNotes)
                    .onChange(of: editingNotes) { _, editing in if !editing { saveNotes() } }
            }
            Section("Exercises") {
                ForEach(s.exercises.indices, id: \.self) { i in
                    Text(WorkoutSummary.line(s.exercises[i])).font(.callout)
                }
            }
            Section {
                Button {
                    saveNotes()
                    UIPasteboard.general.string = workout.summary.text()
                    copied = true
                } label: {
                    Label(copied ? "Copied" : "Copy summary", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                ShareLink(item: s.text()) { Label("Share summary", systemImage: "square.and.arrow.up") }
            }
        }
        .navigationTitle("Summary")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { notes = workout.notes ?? "" }
        .task(id: workout.healthKitWorkoutID) {
            // A workout the Watch recorded reaches the iPhone's Health a little after it ends: keep looking.
            for _ in 0..<12 where workout.healthKitWorkoutID == nil && HealthWorkout.belongsInHealth(workout) {
                await HealthWorkout.save(workout, context)
                if workout.healthKitWorkoutID == nil { try? await Task.sleep(for: .seconds(10)) }
            }
            calories = await HealthWorkout.calories(workout)
        }
        .onDisappear(perform: saveNotes)
    }

    private var effort: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 5)
        return LazyVGrid(columns: columns, spacing: 6) {
            ForEach(1...10, id: \.self) { n in
                let chosen = workout.sessionRPE == Double(n)
                Button("\(n)") {
                    workout.sessionRPE = chosen ? nil : Double(n)
                    try? context.save()
                    Exporter.shared.schedule()
                    Task { await HealthWorkout.effortChanged(workout) }
                    copied = false
                }
                .buttonStyle(.bordered).tint(chosen ? Color.accentColor : Color.gray)
            }
        }
        .buttonStyle(.borderless)
    }

    private func saveNotes() {
        let trimmed = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = trimmed.isEmpty ? nil : trimmed
        guard value != workout.notes else { return }
        workout.notes = value
        try? context.save()
        Exporter.shared.schedule()
        copied = false
    }
}
