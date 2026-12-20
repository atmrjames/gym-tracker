import SwiftData
import SwiftUI
import UIKit
import GymCore
import GymStore

/// Everything about an exercise in one sheet, from the ⓘ by its name (James, 18 Dec): its history, priority, tips,
/// notes, instructions, muscles and equipment.
struct ExerciseInfoSheet: View {
    enum Part: String, Identifiable {
        case all, instructions, muscles, equipment
        var id: String { rawValue }
        var title: String { switch self { case .all: "About"; case .instructions: "Instructions"; case .muscles: "Target muscles"; case .equipment: "Equipment" } }
    }

    let entry: WorkoutExercise
    let part: Part
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query(sort: \GymEquipment.name) private var gear: [GymEquipment]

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
                if part == .all, let e {
                    // Everything about the exercise is here now, not in its ⋯ menu (James, 18 Dec).
                    Section {
                        NavigationLink { ExerciseDetailView(exercise: e) } label: {
                            Label("Exercise history", systemImage: "clock.arrow.circlepath")
                        }
                    }
                    ExercisePreferenceSection(exercise: e)
                    CoachingSection(exercise: e)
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
                    Section("Instructions") {
                        if let steps { Text(steps) }
                        if steps == nil && e?.link == nil {
                            Text("No instructions for this one yet.").foregroundStyle(.secondary)
                        }
                        if let link = e?.link, let url = URL(string: link) { Link("Video or guide", destination: url) }
                    }
                    if let e { ExerciseNotesSection(exercise: e) }
                }
                if part == .all || part == .muscles {
                    Section("Target muscles") {
                        if let e, !(e.primaryMuscles + e.secondaryMuscles + e.tertiaryMuscles).isEmpty { MuscleRows(exercise: e) }
                        else { Text("No muscles set for this one.").foregroundStyle(.secondary) }
                    }
                }
                if part == .all || part == .equipment {
                    Section("Equipment") {
                        if let e, e.equipmentNames.isEmpty || e.equipmentNames == ["Mobility"], e.categoryRaw == ExerciseCategory.mobility.rawValue || e.weightModeRaw == WeightMode.bodyweight.rawValue {
                            Text("None needed.").foregroundStyle(.secondary)
                        } else if let e, !e.equipmentNames.isEmpty {
                            EquipmentPhotos(exercise: e)
                            // Change it here mid-workout (James, 20 Dec): which way for this workout, and each piece
                            // opens its own page to edit.
                            if e.options.count > 1, entry.block?.workout?.status != .completed {
                                Picker("This workout", selection: Binding(
                                    get: { entry.equipment ?? GymStore.pickEquipment(for: entry) ?? "" },
                                    set: { label in
                                        if let o = e.options.first(where: { $0.label == label }) {
                                            Session.setEquipment(o, entry: entry, context)
                                            if let w = entry.block?.workout { LiveWorkout.update(w) }
                                        }
                                    })) {
                                    ForEach(e.options, id: \.label) { Text($0.label).tag($0.label) }
                                }
                            }
                            ForEach(e.equipmentNames, id: \.self) { name in
                                if let piece = gear.first(where: { $0.name == name }) {
                                    NavigationLink { EquipmentDetailView(item: piece) } label: { Text(name) }
                                } else { Text(name) }
                            }
                        } else { Text("No equipment set for this one.").foregroundStyle(.secondary) }
                    }
                }
            }
            .navigationTitle(entry.exerciseName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { LookUpButton(name: entry.exerciseName, category: entry.exercise?.categoryRaw.flatMap(ExerciseCategory.init)) }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .navigationDestination(for: Workout.self) { WorkoutDetailView(workout: $0) }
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
    /// Only the photos of the setup it's done on (exercise.setupName), smaller: on the exercise card as it starts.
    var setupOnly = false
    var height: CGFloat = 120

    var body: some View {
        // Every photo of every piece it uses; the photos of its own setup (Claude, 20 Dec: setupName) first.
        let mine = exercise.setupName?.lowercased()
        let photos = (exercise.equipment ?? []).flatMap { e in
            e.orderedPhotos.filter { p in
                setupOnly ? (mine != nil && p.setupName?.lowercased() == mine)
                    : p.setupName == nil || exercise.equipmentNames.contains(p.setupName!) || p.setupName?.lowercased() == mine
            }
            .sorted { ($0.setupName?.lowercased() == mine ? 0 : 1) < ($1.setupName?.lowercased() == mine ? 0 : 1) }
            .compactMap { p in p.data.flatMap(UIImage.init(data:)).map { (p.setupName ?? e.name, $0, p.uid) } }
        }
        if !photos.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(photos, id: \.2) { name, image, _ in
                        Image(uiImage: image).resizable().scaledToFill().frame(width: height * 4 / 3, height: height)
                            .clipShape(.rect(cornerRadius: 10)).accessibilityLabel(name)
                    }
                }
            }
        }
    }
}

/// His own say on an exercise, on its page and under a workout's ⓘ (James, 18 Dec): how much he wants it in plans,
/// and notes of his own.
struct ExercisePreferenceSection: View {
    let exercise: Exercise
    @Environment(\.modelContext) private var context

    var body: some View {
        Section {
            Picker("Priority", selection: Binding(get: { exercise.priority }, set: {
                exercise.priority = $0
                try? context.save()
                Exporter.shared.schedule()
            })) {
                Text("Preferred").tag(ExercisePreference.preferred.rawValue)
                Text("Normal").tag("")
                Text("Low").tag(ExercisePreference.low.rawValue)
                Text("Avoid").tag(ExercisePreference.avoid.rawValue)
            }
            .pickerStyle(.segmented)
            .listRowSeparator(.hidden)
            // A temporary priority (an Avoid until the physio review) comes up for a look on its date (Claude, 19 Dec).
            if !exercise.priority.isEmpty {
                Toggle("Review on a date", isOn: Binding(get: { exercise.reviewOn != nil }, set: { on in
                    exercise.reviewOn = on ? DayPlan.key(Calendar.current.date(byAdding: .day, value: 7, to: .now)!) : nil
                    save()
                }))
                if let key = exercise.reviewOn, let date = DayPlan.date(fromKey: key) {
                    DatePicker("Review", selection: Binding(get: { date }, set: { exercise.reviewOn = DayPlan.key($0); save() }),
                               displayedComponents: .date)
                    if date <= .now { Label("Due for review", systemImage: "exclamationmark.circle").foregroundStyle(.orange) }
                }
            }
        } header: {
            Text("Priority")
        } footer: {
            Text(Self.explain(exercise.priority))
        }
    }

    private func save() {
        try? context.save()
        Exporter.shared.schedule()
    }

    /// "Avoid with this", "Low priority with this", for one way of doing an exercise.
    static func label(_ p: ExercisePreference) -> String {
        switch p {
        case .avoid: "Avoid with this"
        case .low: "Low priority with this"
        case .preferred: "Preferred with this"
        case .occasional: "Normal with this"
        }
    }

    static func explain(_ priority: String) -> String {
        switch priority {
        case ExercisePreference.preferred.rawValue: "Claude picks this one first when it fits the day."
        case ExercisePreference.low.rawValue: "Claude uses this one only when there's nothing better."
        case ExercisePreference.avoid.rawValue: "Claude leaves this one out of plans. Say why in Your notes (an injury, a physio's advice): Claude reads them."
        default: "Claude uses this one as normal."
        }
    }
}

/// Notes of his own on an exercise, typed straight in (James, 18 Dec). Kept with the exercise, so they show
/// wherever it does.
struct ExerciseNotesSection: View {
    let exercise: Exercise
    @Environment(\.modelContext) private var context
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        Section("Your notes") {
            TextField("Seat height, grip, what to watch for…", text: $text, axis: .vertical)
                .lineLimit(2...10)
                .focused($focused)
                .onChange(of: focused) { _, now in if !now { save() } }
        }
        .onAppear { text = exercise.notes == HowTo.text(for: exercise.name) ? "" : exercise.notes ?? "" }
        .onDisappear(perform: save)
    }

    private func save() {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let old = exercise.notes == HowTo.text(for: exercise.name) ? nil : exercise.notes
        guard (t.isEmpty ? nil : t) != old else { return }
        exercise.notes = t.isEmpty ? nil : t
        try? context.save()
        Exporter.shared.schedule()
    }
}

/// A small tag by an exercise's name for his priority: red for Avoid, so one that slips into a plan stands out
/// (James, 18 Dec: avoiding leg press for his knee).
struct PriorityTag: View {
    let exercise: Exercise?
    /// Just the red hand, where the name needs the room (a workout's exercise headers).
    var iconOnly = false

    var body: some View {
        switch exercise?.preferenceRaw {
        case ExercisePreference.avoid.rawValue? where iconOnly:
            Image(systemName: "hand.raised.circle.fill").font(.title3).foregroundStyle(.white, .red)
                .accessibilityLabel("Set to avoid")
        case ExercisePreference.avoid.rawValue?:
            HStack(spacing: 3) { Image(systemName: "hand.raised.fill"); Text("Avoid") }
                .font(.caption2.weight(.bold)).foregroundStyle(.white)
                .padding(.horizontal, 6).padding(.vertical, 2).background(.red, in: .capsule).fixedSize()
        case ExercisePreference.low.rawValue?:
            Text("Low priority").font(.caption2).padding(.horizontal, 4).background(.quaternary, in: .capsule).fixedSize()
        case ExercisePreference.preferred.rawValue?:
            Text("Preferred").font(.caption2).padding(.horizontal, 4).background(.quaternary, in: .capsule).fixedSize()
        default: EmptyView()
        }
    }
}

extension Exercise {
    /// The priority choices; "occasional" counts as normal.
    var priority: String {
        get { preferenceRaw == nil || preferenceRaw == ExercisePreference.occasional.rawValue ? "" : preferenceRaw! }
        set { preferenceRaw = newValue.isEmpty ? nil : newValue }
    }
}

/// Types a note of his own for an exercise, from the pencil in its quick notes (James, 18 Dec). A system alert of our
/// own: the floating bar that opens it leaves the screen while the keyboard is up, and would take its alert with it.
@MainActor enum NotePrompt {
    private(set) static var showing = false

    /// A small sheet whose note box wraps and grows as it's typed in (James, 18 Dec: the alert's one line didn't).
    static func ask(_ entry: WorkoutExercise, _ context: ModelContext) {
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        guard !showing, var top = window?.rootViewController else { return }
        while let next = top.presentedViewController { top = next }
        let host = UIHostingController(rootView: NoteEditor(entry: entry, initial: entry.notes ?? "") { text in
            showing = false
            if let text { Session.note(text, entry, context) }
            top.dismiss(animated: true)
        })
        host.presentationController?.delegate = Dismissal.shared
        if let sheet = host.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
        }
        showing = true
        top.present(host, animated: true)
    }

    /// Swiped away: free to ask again.
    private final class Dismissal: NSObject, UIAdaptivePresentationControllerDelegate {
        static let shared = Dismissal()
        func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
            MainActor.assumeIsolated { NotePrompt.showing = false }
        }
    }
}

private struct NoteEditor: View {
    let entry: WorkoutExercise
    @State var initial: String
    let done: (String?) -> Void
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Note", text: $initial, axis: .vertical)
                        .lineLimit(3...12)
                        .textInputAutocapitalization(.sentences)
                        .focused($focused)
                } footer: { Text("A note for this exercise. It's added to the summary.") }
            }
            .navigationTitle(entry.exerciseName).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { done(nil) } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { done(initial) }.bold() }
            }
            .onAppear { focused = true }
        }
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


/// Where an exercise stands and what comes next (Claude, 20 Dec): progression, the next plan's must-do, its setup,
/// and a stall flag with options the gym allows. Claude sets the first two; he can edit next time and setup.
struct CoachingSection: View {
    let exercise: Exercise
    @Environment(\.modelContext) private var context
    @State private var stall: Stalls.Entry?

    var body: some View {
        let ref = GymStore.ref(exercise)
        Section("Progress") {
            if let p = ref.progression, !p.line.isEmpty {
                Label(p.line, systemImage: "chart.line.uptrend.xyaxis")
            }
            if let stall {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Stalled: \(stall.reason)", systemImage: "pause.circle").foregroundStyle(.orange)
                    Text("Try " + stall.suggestions.joined(separator: "; ") + ".").font(.footnote).foregroundStyle(.secondary)
                }
            }
            TextField("Next time (e.g. go up to 9 kg)", text: text(\.nextTime), axis: .vertical)
            TextField("Setup (seat, pin, handle)", text: text(\.setup), axis: .vertical)
            // Pain 0-10 asked during it and the next morning, without tagging it each time (Claude, 20 Dec).
            Toggle("Track pain", isOn: Binding(get: { exercise.painTracked == true }, set: {
                exercise.painTracked = $0 ? true : nil
                try? context.save()
                Exporter.shared.schedule()
            }))
        }
        .task(id: exercise.uid) {
            let store = GymStore(context)
            stall = Stalls.check(ref, sessions: GymStore.sessions(of: exercise), equipment: (try? store.equipmentList()) ?? Equipment.gym)
        }
    }

    private func text(_ key: ReferenceWritableKeyPath<Exercise, String?>) -> Binding<String> {
        Binding(get: { exercise[keyPath: key] ?? "" }, set: {
            exercise[keyPath: key] = $0.isEmpty ? nil : $0
            try? context.save()
            Exporter.shared.schedule()
        })
    }
}
