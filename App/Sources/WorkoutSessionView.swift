import SwiftUI
import SwiftData
import GymCore
import GymStore

/// A planned or active workout: start it, log sets in order, rest, give feedback, end it.
struct WorkoutSessionView: View {
    @Bindable var workout: Workout
    @Environment(\.modelContext) private var context
    @State private var confirmEnd = false

    private var active: Bool { workout.status == .active }

    var body: some View {
        if workout.status == .completed {
            WorkoutSummaryView(workout: workout)   // straight after End
        } else {
            session
        }
    }

    private var session: some View {
        let next = workout.nextSet
        return List {
            if workout.status == .planned {
                Section {
                    Button { Session.start(workout, context) } label: {
                        Label("Start workout", systemImage: "play.fill").font(.headline)
                    }
                }
            }
            ForEach(workout.orderedBlocks) { block in
                Section {
                    ForEach(block.orderedExercises) { entry in
                        ExerciseCard(entry: entry, workout: workout, next: next, active: active)
                    }
                } header: {
                    if block.kindRaw != BlockType.single.rawValue {
                        Text("\(block.kindRaw.capitalized) · \(block.rounds) rounds")
                    }
                }
            }
        }
        // The rest timer floats above the list, so starting or ending a rest never shifts what you're looking at.
        .safeAreaInset(edge: .bottom) {
            if active, let ends = workout.restEndsAt { RestBanner(ends: ends, workout: workout) }
        }
        .navigationTitle(workout.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if active, let start = workout.startedAt {
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 8) {
                        Text(start, style: .timer).monospacedDigit().font(.headline)
                        if let hr = WatchLink.shared.heartRate {
                            Label("\(Int(hr))", systemImage: "heart.fill").font(.subheadline.monospacedDigit()).foregroundStyle(.red)
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) { Button("End") { confirmEnd = true } }
            }
        }
        .confirmationDialog("End workout?", isPresented: $confirmEnd) {
            Button("End workout") { Session.end(workout, context) }
        } message: {
            let left = workout.executionOrder.filter { $0.status == .planned }.count
            Text(left == 0 ? "All sets are done." : "\(left) sets not logged will be marked skipped.")
        }
    }
}

struct RestBanner: View {
    let ends: Date
    let workout: Workout
    @Environment(\.modelContext) private var context

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                let remaining = ends.timeIntervalSince(timeline.date)
                HStack {
                    Label(remaining > 0 ? Fmt.duration(remaining) : "Rest done", systemImage: "timer")
                        .font(.title2.monospacedDigit().bold())
                        .foregroundStyle(remaining > 0 ? Color.primary : Color.green)
                    Spacer()
                    Button("+30 s") { Session.addRest(30, workout, context) }.buttonStyle(.bordered)
                    Button("Skip") { Session.skipRest(workout, context) }.buttonStyle(.bordered)
                }
            }
            if let next = workout.nextSet {
                Text("Next: \(next.workoutExercise?.exerciseName ?? "") \(next.marker) \(SetRow.target(next))")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(12)
        .background(.regularMaterial, in: .rect(cornerRadius: 16))
        .padding(.horizontal)
        .padding(.bottom, 4)
    }
}

struct ExerciseCard: View {
    let entry: WorkoutExercise
    let workout: Workout
    let next: WorkoutSet?
    let active: Bool
    @Environment(\.modelContext) private var context

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(entry.exerciseName).font(.headline)
                if entry.exercise?.preferenceRaw == ExercisePreference.low.rawValue {
                    Text("Low priority").font(.caption2).padding(.horizontal, 4).background(.quaternary, in: .capsule)
                }
            }
            if let p = entry.exercise?.precautions {
                Label(p, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
            }
            if let cue = entry.cue { Text(cue).font(.caption) }
            if let progression = entry.progression { Text(progression).font(.caption).foregroundStyle(.secondary) }
            let last = entry.lastTime(excluding: workout)
            if !last.sets.isEmpty {
                Text("Last time\(last.date.map { " (\($0.formatted(.dateTime.day().month())))" } ?? ""): "
                     + last.sets.map(\.summary).joined(separator: ", "))
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(entry.orderedSets) { set in
                SetRow(set: set, workout: workout, isNext: set === next, active: active)
            }
            if active && entry.orderedSets.allSatisfy({ $0.status != .planned })
                && entry.orderedSets.contains(where: { $0.status == .completed }) { feedback }
        }
        .padding(.vertical, 4)
    }

    private var feedback: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Effort only means something for working sets, not a warm-up spin or mobility drill.
            if entry.orderedSets.contains(where: { $0.status == .completed && $0.kind == .working }) {
            HStack {
                Text("RIR").font(.caption)
                ForEach(0...4, id: \.self) { rir in
                    let chosen = entry.effortRPE.map { Int(10 - $0) } == rir
                    Button("\(rir)\(rir == 4 ? "+" : "")") { Session.setEffort(rir: chosen ? nil : rir, entry, context) }
                        .buttonStyle(.bordered).tint(chosen ? Color.accentColor : Color.gray)
                }
            }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    ForEach(Session.feedbackTags, id: \.self) { tag in
                        let on = entry.feedbackTags.contains(tag)
                        Button(tag) { Session.toggle(tag: tag, entry, context) }
                            .buttonStyle(.bordered).tint(on ? Color.accentColor : Color.gray).font(.caption)
                    }
                }
            }
        }
        .buttonStyle(.borderless)
    }
}

struct SetRow: View {
    let set: WorkoutSet
    let workout: Workout
    let isNext: Bool
    let active: Bool
    @Environment(\.modelContext) private var context
    @State private var reps = ""
    @State private var weight = ""
    @State private var seconds = ""

    private var measurement: GymCore.Measurement { self.set.workoutExercise?.measurement ?? .repsWeight }
    private var showsWeight: Bool { measurement == .repsWeight || set.targetWeightKg != nil }
    private var timed: Bool { measurement == .duration || measurement == .durationDistance }

    var body: some View {
        HStack(spacing: 8) {
            Text(set.marker).font(.caption.bold()).frame(width: 14)
            switch set.status {
            case .completed:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text(set.summary)
                Spacer()
                if active { Button("Undo") { Session.undo(set, in: workout, context) }.font(.caption) }
            case .skipped:
                Text(Self.target(set)).strikethrough().foregroundStyle(.secondary)
                Spacer()
                if active { Button("Unskip") { Session.skip(set, false, context) }.font(.caption) }
            case .planned:
                if active {
                    if timed {
                        field("sec", $seconds)
                    } else {
                        field("reps", $reps)
                        if showsWeight { field("kg", $weight) }
                    }
                    Text(Self.target(set)).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                    Spacer()
                    Button { log() } label: { Image(systemName: "checkmark.circle").font(.title2) }
                    Button { Session.skip(set, true, context) } label: { Image(systemName: "forward.end") }
                        .foregroundStyle(.secondary)
                } else {
                    Text(Self.target(set))
                }
            }
        }
        .buttonStyle(.borderless)
        .padding(6)
        .background(isNext && active ? Color.accentColor.opacity(0.12) : .clear, in: .rect(cornerRadius: 8))
        .onAppear(perform: prefill)
    }

    private func field(_ unit: String, _ text: Binding<String>) -> some View {
        HStack(spacing: 2) {
            TextField(unit, text: text).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 48)
                .textFieldStyle(.roundedBorder)
            Text(unit).font(.caption2).foregroundStyle(.secondary)
        }
    }

    /// Starts from what was already entered, else the plan's target (lowest reps of the range).
    private func prefill() {
        reps = (set.reps ?? set.targetRepsMin).map(String.init) ?? ""
        weight = (set.weightKg ?? set.targetWeightKg).map { $0 == $0.rounded() ? String(Int($0)) : String($0) } ?? ""
        seconds = (set.durationS ?? set.targetDurationS).map { String(Int($0)) } ?? ""
    }

    private func log() {
        func number(_ s: String) -> Double? { Double(s.replacingOccurrences(of: ",", with: ".")) }
        Session.log(set, reps: timed ? nil : Int(reps), weightKg: timed ? nil : number(weight),
                    durationS: timed ? number(seconds) : nil, distanceM: nil, in: workout, context)
    }

    static func target(_ s: WorkoutSet) -> String {
        var parts: [String] = []
        if let lo = s.targetRepsMin { parts.append(lo == (s.targetRepsMax ?? lo) ? "\(lo) reps" : "\(lo)-\(s.targetRepsMax!) reps") }
        if let kg = s.targetWeightKg { parts.append(Fmt.kg(kg)) }
        if let d = s.targetDurationS { parts.append(Fmt.duration(d)) }
        if let rir = s.targetRIR { parts.append("RIR \(rir)") }
        return parts.isEmpty ? s.summary : parts.joined(separator: " · ")
    }
}
