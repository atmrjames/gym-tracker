import SwiftData
import SwiftUI
import UIKit
import GymCore
import GymStore

/// An exercise's tips, instructions, muscles and equipment in a sheet (James, 18 Dec: a modal view, not a popover).
/// The exercise's menu opens it at one of them.
struct ExerciseInfoSheet: View {
    enum Part: String, Identifiable {
        case all, instructions, muscles, equipment
        var id: String { rawValue }
        var title: String { switch self { case .all: "About"; case .instructions: "Instructions"; case .muscles: "Target muscles"; case .equipment: "Equipment" } }
    }

    let entry: WorkoutExercise
    let part: Part
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let e = entry.exercise
        NavigationStack {
            List {
                // The exercise's icon and name at the top, as on its own page (James, 18 Dec).
                Section {
                    HStack(spacing: 14) {
                        ExerciseIcon(exercise: e, name: entry.exerciseName, box: 46)
                            .frame(width: 64, height: 64)
                            .background((e?.colour ?? .secondary).opacity(0.15), in: .rect(cornerRadius: 14))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.exerciseName).font(.title3.bold())
                            if let e { Text(e.muscleGroup.label).font(.subheadline).foregroundStyle(.secondary) }
                        }
                    }
                }
                if part == .all {
                    if let p = e?.precautions {
                        Section("Take care") { Label(p, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                    }
                    // A stretch's cue is its instructions: once is enough.
                    let cue = entry.cue == HowTo.text(for: entry.exerciseName) ? nil : entry.cue
                    if cue != nil || entry.progression != nil {
                        Section("For this workout") {
                            if let cue { Label(cue, systemImage: "lightbulb") }
                            if let p = entry.progression { Label(p, systemImage: "chart.line.uptrend.xyaxis") }
                        }
                    }
                }
                if part == .all || part == .instructions {
                    let steps = HowTo.text(for: entry.exerciseName)
                    let notes = e?.notes == steps ? nil : e?.notes
                    Section("Instructions") {
                        if let steps { Text(steps) }
                        if steps == nil && notes == nil && e?.link == nil {
                            Text("No instructions for this one yet.").foregroundStyle(.secondary)
                        }
                        if let link = e?.link, let url = URL(string: link) { Link("Video or guide", destination: url) }
                    }
                    if let notes { Section("Your notes") { Text(notes) } }
                }
                if part == .all || part == .muscles {
                    Section("Target muscles") {
                        if let e, !(e.primaryMuscles + e.secondaryMuscles + e.tertiaryMuscles).isEmpty { MuscleRows(exercise: e) }
                        else { Text("No muscles set for this one.").foregroundStyle(.secondary) }
                    }
                }
                if part == .all || part == .equipment {
                    Section("Equipment") {
                        if e?.equipmentNames == ["Mobility"] {
                            Text("None needed.").foregroundStyle(.secondary)
                        } else if let e, !e.equipmentNames.isEmpty {
                            EquipmentPhotos(exercise: e)
                            ForEach(e.equipmentNames, id: \.self) { Text($0) }
                        } else { Text("No equipment set for this one.").foregroundStyle(.secondary) }
                    }
                }
            }
            .navigationTitle(entry.exerciseName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents(part == .instructions || part == .equipment ? [.medium, .large] : [.large])
    }
}

/// Which muscles an exercise works, on the body map: primary strong, secondary lighter (James, 15 Dec).
struct MuscleRows: View {
    let exercise: Exercise

    var body: some View {
        let primary = Set(exercise.primaryMuscles), secondary = Set(exercise.secondaryMuscles + exercise.tertiaryMuscles)
        HStack(spacing: 16) {
            ForEach([BodyMap.Side.front, .back], id: \.self) { side in
                BodyMap(side: side, freshness: [:], colour: { m in
                    primary.contains(m.rawValue) ? exercise.colour : secondary.contains(m.rawValue) ? exercise.colour.opacity(0.35) : Color.gray.opacity(0.15)
                })
            }
        }
        .frame(height: 220).frame(maxWidth: .infinity)
        row("Primary", exercise.primaryMuscles)
        row("Secondary", exercise.secondaryMuscles)
        row("Tertiary", exercise.tertiaryMuscles)
    }

    @ViewBuilder private func row(_ label: String, _ muscles: [String]) -> some View {
        if !muscles.isEmpty { LabeledContent(label, value: Fmt.muscles(muscles)) }
    }
}

/// The machine's photos, from Settings › Gym equipment (James, 15 Dec).
struct EquipmentPhotos: View {
    let exercise: Exercise

    var body: some View {
        let photos = (exercise.equipment ?? []).compactMap { e in e.photo.flatMap(UIImage.init(data:)).map { (e.name, $0) } }
        if !photos.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(photos, id: \.0) { name, image in
                        Image(uiImage: image).resizable().scaledToFill().frame(width: 160, height: 120)
                            .clipShape(.rect(cornerRadius: 10)).accessibilityLabel(name)
                    }
                }
            }
        }
    }
}

/// An exercise's history over the workout, with its sessions to open.
struct ExerciseHistorySheet: View {
    let exercise: Exercise
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ExerciseDetailView(exercise: exercise)
                .navigationDestination(for: Workout.self) { WorkoutDetailView(workout: $0) }
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

extension Exercise {
    /// The exercise menu's three choices; "occasional" counts as normal.
    var priority: String {
        get { preferenceRaw == nil || preferenceRaw == ExercisePreference.occasional.rawValue ? "" : preferenceRaw! }
        set { preferenceRaw = newValue.isEmpty ? nil : newValue }
    }
}

/// Types a note of his own for an exercise, from the pencil in its quick notes (James, 18 Dec). A system alert of our
/// own: the floating bar that opens it leaves the screen while the keyboard is up, and would take its alert with it.
@MainActor enum NotePrompt {
    private(set) static var showing = false

    static func ask(_ entry: WorkoutExercise, _ context: ModelContext) {
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        guard !showing, var top = window?.rootViewController else { return }
        while let next = top.presentedViewController { top = next }
        let alert = UIAlertController(title: entry.exerciseName, message: "A note for this exercise. It's added to the summary.", preferredStyle: .alert)
        alert.addTextField {
            $0.text = entry.notes
            $0.placeholder = "Note"
            $0.autocapitalizationType = .sentences
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in showing = false })
        let save = UIAlertAction(title: "Save", style: .default) { [weak alert] _ in
            showing = false
            Session.note(alert?.textFields?.first?.text ?? "", entry, context)
        }
        alert.addAction(save)
        alert.preferredAction = save
        showing = true
        top.present(alert, animated: true)
    }
}

extension Session {
    static func note(_ text: String, _ entry: WorkoutExercise, _ context: ModelContext) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        entry.notes = t.isEmpty ? nil : t
        try? context.save()
        Exporter.shared.schedule()
    }
}

extension WorkoutBlock {
    /// "Superset • 2 exercises • 2 rounds" (James, 18 Dec).
    var heading: String {
        let n = orderedExercises.count
        return "\(kindRaw.capitalized) • \(n) exercise\(n == 1 ? "" : "s") • \(rounds) round\(rounds == 1 ? "" : "s")"
    }
}
