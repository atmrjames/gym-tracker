import SwiftUI
import SwiftData
import UIKit
import GymCore
import GymStore

extension Workout {
    /// Summary with PRs and "vs last" measured against workouts done before this one.
    var summary: WorkoutSummary {
        let start = startedAt ?? .distantFuture
        func working(_ use: WorkoutExercise) -> [SetRecord] {
            use.orderedSets.filter { $0.status == .completed && $0.kind == .working }.map(\.record)
        }
        let entries = orderedBlocks.flatMap(\.orderedExercises)
        var summary = WorkoutSummary(
            name: sourceRaw == WorkoutSource.fitbod.rawValue ? "" : name, startedAt: startedAt, endedAt: endedAt,
            sessionRPE: sessionRPE, notes: notes, estimatedMinutes: estimatedMinutes,
            exercises: entries.map { e in
                // Earlier completed workouts with this exercise, whichever app logged them, grouped per workout so a
                // ramp block and its superset count as one session.
                var byWorkout: [UUID: (date: Date, sets: [SetRecord])] = [:]
                for use in e.exercise?.uses ?? [] {
                    guard let w = use.block?.workout, w !== self, w.status == .completed,
                          let date = w.startedAt, date < start else { continue }
                    byWorkout[w.uid, default: (date, [])].sets += working(use)
                }
                let last = byWorkout.values.filter { !$0.sets.isEmpty }.max { $0.date < $1.date }
                let block = e.block
                let grouped = block.map { $0.kindRaw != BlockType.single.rawValue } ?? false
                    && e.orderedSets.contains { $0.kind == .working }
                return .init(name: e.exerciseName,
                             primaryMuscles: (e.exercise?.primaryMuscles ?? []).compactMap(Muscle.init(rawValue:)),
                             sets: e.orderedSets.map(\.record), effortRPE: e.effortRPE, tags: e.feedbackTags,
                             notes: e.notes, history: byWorkout.values.flatMap(\.sets),
                             lastTime: last?.sets ?? [], lastDate: last?.date,
                             volumeFactor: volumeFactor(e.exercise?.weightModeRaw.flatMap(WeightMode.init(rawValue:)),
                                                        e.exercise?.sideModeRaw.flatMap(SideMode.init(rawValue:))),
                             group: grouped ? "\(block!.kindRaw.capitalized) \(block!.order + 1)" : nil,
                             effortRPERight: e.effortRPERight)
            })
        summary.temperatureC = temperatureC
        summary.humidity = humidity
        return summary
    }
}

/// After End, and from History: totals, PRs, session effort, notes and Copy summary for the AI.
struct WorkoutSummaryView: View {
    @Bindable var workout: Workout
    /// Straight after End: a Done button back to Home.
    var showsDone = false
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var weatherProblem: String?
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
                if let weather = s.weather { LabeledContent("Weather", value: weather) }
                else if let weatherProblem { LabeledContent("Weather", value: weatherProblem).foregroundStyle(.secondary) }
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
        .toolbar {
            if showsDone {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { saveNotes(); dismiss() }
                }
            }
        }
        .onAppear { notes = workout.notes ?? "" }
        .task(id: workout.uid) { weatherProblem = await WorkoutWeather.fill(workout, context) }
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

    /// Apple Fitness's effort scale: four bands, each in its colour, with the chosen score's label.
    private var effort: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach([(1...3), (4...6), (7...8), (9...10)], id: \.lowerBound) { band in
                HStack(spacing: 6) {
                    Text(EffortScale.label(band.lowerBound)).font(.subheadline.weight(.semibold))
                        .foregroundStyle(EffortScale.colour(band.lowerBound)).frame(width: 84, alignment: .leading)
                    ForEach(Array(band), id: \.self) { n in
                        let chosen = workout.sessionRPE == Double(n)
                        Button {
                            workout.sessionRPE = chosen ? nil : Double(n)
                            try? context.save()
                            Exporter.shared.schedule()
                            Task { await HealthWorkout.effortChanged(workout) }
                            copied = false
                        } label: {
                            Text("\(n)").font(.headline.monospacedDigit()).frame(width: 34, height: 30)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(chosen ? EffortScale.colour(n) : EffortScale.colour(n).opacity(0.25))
                    }
                }
            }
            if let rpe = workout.sessionRPE {
                Text("\(Int(rpe)) · \(EffortScale.label(Int(rpe)))").font(.title3.bold()).foregroundStyle(EffortScale.colour(Int(rpe)))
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
