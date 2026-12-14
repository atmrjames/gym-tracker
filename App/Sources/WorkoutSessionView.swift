import SwiftUI
import SwiftData
import GymCore
import GymStore

/// A planned or active workout: start it, log sets in order, rest, give feedback, end it.
struct WorkoutSessionView: View {
    @Bindable var workout: Workout
    @Environment(\.modelContext) private var context
    @Environment(AppRouter.self) private var router
    @State private var confirmEnd = false
    @State private var editing = false
    @State private var countdown = Countdown.shared

    private var active: Bool { workout.status == .active }

    var body: some View {
        if workout.status == .completed {
            WorkoutDetailView(workout: workout, showsDone: true)   // straight after End
        } else {
            session
        }
    }

    private var session: some View {
        let next = workout.nextSet
        let ramps = workout.carriedRamps
        // Worked out once here, not in every set row (each one walked the whole plan; 14 Dec freeze).
        let rests = workout.restsAfter()
        return List {
            if workout.orderedBlocks.isEmpty {
                Section {
                    Button("Paste plan", systemImage: "doc.on.clipboard", action: pastePlan)
                    Button("Add exercises", systemImage: "plus.circle") { editing = true }
                } footer: {
                    Text("Copy the plan's CSV from ChatGPT, or build the workout as you go.")
                }
            }
            // Ramp-only blocks done inside a superset are drawn inside its card, in the order they're done.
            ForEach(workout.orderedBlocks.filter { !ramps.hidden.contains($0.persistentModelID) }) { block in
                Section {
                    ForEach(block.orderedExercises) { entry in
                        ExerciseCard(entry: entry, workout: workout, next: next, active: active,
                                     extraSets: ramps.extra[entry.persistentModelID] ?? [], rests: rests)
                    }
                } header: {
                    if block.kindRaw != BlockType.single.rawValue {
                        Text("\(block.kindRaw.capitalized) · \(block.rounds) round\(block.rounds == 1 ? "" : "s")")
                    }
                }
            }
        }
        // The rest timer floats above the list, so starting or ending a rest never shifts what you're looking at.
        .safeAreaInset(edge: .bottom) {
            if workout.status == .planned {
                Button { Session.start(workout, context) } label: {
                    Label("Start workout", systemImage: "play.fill").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .padding(.horizontal).padding(.bottom, 4)
            } else if active, workout.pausedAt != nil {
                PausedBanner(workout: workout)
            } else if active, let set = countdown.running(in: workout) {
                CountdownBanner(set: set, workout: workout)
            } else if active, let ends = workout.restEndsAt {
                RestBanner(ends: ends, workout: workout)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(workout.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { hideKeyboard() }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Edit routine", systemImage: "list.bullet.indent") { editing = true }
                    Button("Paste plan", systemImage: "doc.on.clipboard", action: pastePlan)
                } label: { Image(systemName: "slider.horizontal.3") }
                .accessibilityLabel("Change routine")
            }
            if active, let start = workout.startedAt {
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 10) {
                        // A timer Text takes all the width it's offered, which squeezed the heart rate to "…".
                        // Tap the clock to pause or resume (James, 14 Dec).
                        Menu {
                            if workout.pausedAt == nil {
                                Button("Pause", systemImage: "pause.fill") { Session.pause(workout, context) }
                            } else {
                                Button("Resume", systemImage: "play.fill") { Session.resume(workout, context) }
                            }
                        } label: {
                            Label {
                                Group {
                                    if workout.pausedAt != nil { Text(Fmt.duration(workout.elapsed())) }
                                    else { Text(workout.clockStart ?? start, style: .timer) }
                                }
                                .monospacedDigit().frame(maxWidth: 72, alignment: .leading)
                            } icon: { Image(systemName: workout.pausedAt == nil ? "stopwatch" : "pause.circle.fill") }
                            .labelStyle(.titleAndIcon)   // toolbars show icons only otherwise
                            .font(.headline)
                        }
                        .accessibilityLabel(workout.pausedAt == nil ? "Workout time, tap to pause" : "Paused, tap to resume")
                        if let hr = WatchLink.shared.heartRate { HeartRateBadge(bpm: hr).fixedSize().layoutPriority(1) }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    // The confirmation is attached to the button so it opens from it, not at the foot of the screen.
                    Button("End") { confirmEnd = true }
                        .confirmationDialog("End workout?", isPresented: $confirmEnd, titleVisibility: .visible) {
                            Button("End workout", role: .destructive) { Session.end(workout, context) }
                            Button("Go back and fill in", role: .cancel) {}
                        } message: {
                            Text(endReminder)
                        }
                }
            }
        }
        .sheet(isPresented: $editing) {
            NavigationStack {
                WorkoutEditForm(workout: workout)
                    .navigationTitle("Routine")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { editing = false } } }
            }
        }
    }

    /// What's still missing before ending (James, 14 Dec): sets not logged and exercises with no RIR.
    private var endReminder: String {
        let left = workout.executionOrder.filter { $0.status == .planned }.count
        let noRIR = workout.orderedBlocks.flatMap(\.orderedExercises).filter { e in
            e.orderedSets.contains { $0.status == .completed && $0.kind == .working }
                && (e.effortRPE == nil || e.logsEachSide && e.effortRPERight == nil)
        }.map(\.exerciseName)
        var lines: [String] = []
        if left > 0 { lines.append("\(left) set\(left == 1 ? "" : "s") not logged will be marked skipped.") }
        if !noRIR.isEmpty { lines.append("No RIR yet: " + noRIR.joined(separator: ", ") + ".") }
        return lines.isEmpty ? "All sets and RIRs are in." : lines.joined(separator: "\n")
    }

    /// Adds the copied plan after what's already here (the preview checks it first).
    private func pastePlan() {
        if let text = UIPasteboard.general.string { router.pendingPlan = PendingPlan(text: text, appendTo: workout.uid) }
        else { router.notice = "The clipboard has no text. Copy the plan's CSV from ChatGPT first." }
    }
}

/// In the rest banner's place while the workout is paused.
struct PausedBanner: View {
    let workout: Workout
    @Environment(\.modelContext) private var context

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 0) {
                Text("PAUSED").font(.caption.bold()).opacity(0.85)
                Text(Fmt.duration(workout.elapsed())).font(.system(size: 44, weight: .bold, design: .rounded).monospacedDigit())
            }
            Spacer()
            Button { Session.resume(workout, context) } label: { Label("Resume", systemImage: "play.fill").font(.headline) }
                .buttonStyle(.bordered).tint(.white)
        }
        .foregroundStyle(.white)
        .padding(14)
        .background(Color.gray, in: .rect(cornerRadius: 18))
        .shadow(color: .black.opacity(0.25), radius: 8, y: 2)
        .padding(.horizontal)
        .padding(.bottom, 4)
    }
}

struct RestBanner: View {
    let ends: Date
    let workout: Workout
    @Environment(\.modelContext) private var context

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            let remaining = ends.timeIntervalSince(timeline.date)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(remaining > 0 ? "REST" : "REST DONE").font(.caption.bold()).opacity(0.85)
                        Text(remaining > 0 ? Fmt.duration(remaining) : "Go")
                            .font(.system(size: 44, weight: .bold, design: .rounded).monospacedDigit())
                    }
                    Spacer()
                    Button { Session.addRest(10, workout, context) } label: { Text("+10 s").font(.headline).padding(.horizontal, 4) }
                        .buttonStyle(.bordered).tint(.white)
                    Button { Session.skipRest(workout, context) } label: { Text("Skip").font(.headline).padding(.horizontal, 4) }
                        .buttonStyle(.bordered).tint(.white)
                }
                if let next = workout.nextSet {
                    Label("\(next.workoutExercise?.exerciseName ?? "") · \(SetRow.target(next))", systemImage: "arrow.forward.circle")
                        .font(.subheadline.weight(.medium)).lineLimit(1)
                }
            }
            .foregroundStyle(.white)
            .padding(14)
            .background(remaining > 0 ? Color.indigo : Color.green, in: .rect(cornerRadius: 18))
            .shadow(color: .black.opacity(0.25), radius: 8, y: 2)
        }
        .padding(.horizontal)
        .padding(.bottom, 4)
    }
}

/// A timed set counting down, in the rest banner's place. It logs itself at zero.
struct CountdownBanner: View {
    let set: WorkoutSet
    let workout: Workout
    @State private var countdown = Countdown.shared

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            let remaining = max(0, (countdown.ends ?? .now).timeIntervalSince(timeline.date))
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(set.workoutExercise?.exerciseName.uppercased() ?? "TIMED SET").font(.caption.bold()).opacity(0.85).lineLimit(1)
                    Text(Fmt.duration(remaining.rounded(.up)))
                        .font(.system(size: 44, weight: .bold, design: .rounded).monospacedDigit())
                }
                Spacer()
                Button { countdown.cancel() } label: { Text("Cancel").font(.headline).padding(.horizontal, 4) }
                    .buttonStyle(.bordered).tint(.white)
                Button { countdown.finish() } label: { Text("Stop").font(.headline).padding(.horizontal, 4) }
                    .buttonStyle(.bordered).tint(.white)
            }
            .foregroundStyle(.white)
            .padding(14)
            .background(Color.orange, in: .rect(cornerRadius: 18))
            .shadow(color: .black.opacity(0.25), radius: 8, y: 2)
        }
        .padding(.horizontal)
        .padding(.bottom, 4)
    }
}

/// Live heart rate with its Apple Fitness zone, from the Watch.
struct HeartRateBadge: View {
    let bpm: Double

    var body: some View {
        let zone = HeartZones.mine.zone(for: bpm)
        HStack(spacing: 4) {
            Image(systemName: "heart.fill").foregroundStyle(.red)
            Text("\(Int(bpm))").font(.headline.monospacedDigit())
            Text("\(zone)").font(.caption.bold().monospacedDigit()).foregroundStyle(.black)
                .frame(minWidth: 18).padding(.vertical, 1)
                .background(HeartZones.colour(zone), in: .rect(cornerRadius: 4))
        }
    }
}

struct ExerciseCard: View {
    let entry: WorkoutExercise
    let workout: Workout
    let next: WorkoutSet?
    let active: Bool
    /// Ramps from a ramp-only block that's done inside this superset.
    var extraSets: [WorkoutSet] = []
    var rests: [UUID: Int] = [:]
    @Environment(\.modelContext) private var context
    @State private var showInfo = false
    @State private var showTips = false
    @State private var showHistory = false
    @State private var swapping = false
    @State private var library = ExerciseLibrary()
    /// Last time's working sets: looked up once when the card appears, not on every redraw while scrolling.
    @State private var last: (date: Date?, sets: [WorkoutSet]) = (nil, [])

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            let precaution = entry.exercise?.precautions
            let eachSide = (entry.sideModeRaw ?? entry.exercise?.sideModeRaw) == SideMode.eachSide.rawValue
            let hasTips = entry.cue != nil || entry.progression != nil
            HStack(spacing: 10) {
                ExerciseIcon(exercise: entry.exercise, name: entry.exerciseName)
                Text(entry.exerciseName).font(.headline).foregroundStyle(.tint)
                if entry.exercise?.preferenceRaw == ExercisePreference.low.rawValue {
                    Text("Low priority").font(.caption2).padding(.horizontal, 4).background(.quaternary, in: .capsule)
                }
                Spacer()
                if !last.sets.isEmpty {
                    Button { showHistory.toggle() } label: {
                        Image(systemName: showHistory ? "clock.arrow.circlepath" : "clock.arrow.circlepath").font(.title3)
                            .symbolVariant(showHistory ? .fill : .none)
                    }
                    .accessibilityLabel("Last time")
                }
                if eachSide {
                    // Each-side exercises are logged once for both sides unless this is on.
                    Button { Session.toggleEachSide(entry, context) } label: {
                        Text("L | R").font(.caption.bold()).padding(.horizontal, 6).padding(.vertical, 3)
                            .background(entry.logsEachSide ? Color.accentColor.opacity(0.2) : Color.clear, in: .capsule)
                            .overlay(Capsule().stroke(entry.logsEachSide ? Color.accentColor : Color.secondary.opacity(0.5)))
                    }
                    .accessibilityLabel(entry.logsEachSide ? "Logging each side separately" : "Log each side separately")
                }
                if hasTips {
                    Button { showTips.toggle() } label: {
                        Image(systemName: "lightbulb").font(.title3).symbolVariant(showTips ? .fill : .none)
                    }
                    .accessibilityLabel("Tips")
                }
                if workout.status != .completed && entry.orderedSets.contains(where: { $0.status == .planned }) {
                    // Swap for another exercise (James, 12 Dec), e.g. when the machine is taken.
                    Button { swapping = true } label: {
                        Image(systemName: "arrow.triangle.2.circlepath").font(.title3)
                    }
                    .accessibilityLabel("Swap exercise")
                }
                if precaution != nil {
                    Button { showInfo.toggle() } label: {
                        // Orange, so it's never missed even though it's tucked away.
                        Image(systemName: "exclamationmark.triangle").font(.title3)
                            .symbolVariant(showInfo ? .fill : .none).foregroundStyle(.orange)
                    }
                    .accessibilityLabel("Precautions")
                }
            }
            .buttonStyle(.borderless)
            if showInfo, let p = precaution {
                Label(p, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
            }
            if showTips {
                if let cue = entry.cue { Label(cue, systemImage: "lightbulb").font(.caption) }
                if let progression = entry.progression { Label(progression, systemImage: "chart.line.uptrend.xyaxis").font(.caption).foregroundStyle(.secondary) }
            }
            if showHistory {
                Label("\(last.date.map { $0.formatted(Date.FormatStyle.dateTime.day().month().withYear(unlessThisYear: $0)) } ?? "Last time"): "
                      + last.sets.map(\.summary).joined(separator: ", "), systemImage: "clock.arrow.circlepath")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(extraSets + entry.orderedSets) { set in
                SetRow(set: set, workout: workout, isNext: set === next, active: active, rest: rests[set.uid] ?? set.restSeconds)
            }
            if active && entry.orderedSets.allSatisfy({ $0.status != .planned })
                && entry.orderedSets.contains(where: { $0.status == .completed }) { feedback }
        }
        .padding(.vertical, 4)
        .task(id: entry.exerciseName) { last = entry.lastTime(excluding: workout) }
        .sheet(isPresented: $swapping) {
            NavigationStack { SwapExercisePicker(entry: entry, library: library) }
                .task { library = (try? GymStore(context).library()) ?? ExerciseLibrary() }
        }
    }

    private func rir(_ label: String, _ stored: Double?, right: Bool) -> some View {
        HStack {
            Text(label).font(.caption).frame(minWidth: 30, alignment: .leading)
            ForEach(0...4, id: \.self) { rir in
                let chosen = stored.map { Int(10 - $0) } == rir
                Button("\(rir)\(rir == 4 ? "+" : "")") { Session.setEffort(rir: chosen ? nil : rir, right: right, entry, context) }
                    .buttonStyle(.bordered).tint(chosen ? Color.accentColor : Color.gray)
            }
        }
    }

    private var feedback: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Effort only means something for working sets, not a warm-up spin or mobility drill.
            if entry.orderedSets.contains(where: { $0.status == .completed && $0.kind == .working }) {
                if entry.logsEachSide {
                    rir("RIR L", entry.effortRPE, right: false)
                    rir("RIR R", entry.effortRPERight, right: true)
                } else {
                    rir("RIR", entry.effortRPE, right: false)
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
    /// Rest after this set (Workout.restsAfter, worked out once for the whole list).
    let rest: Int
    @Environment(\.modelContext) private var context
    @State private var reps = ""
    @State private var weight = ""
    @State private var seconds = ""
    @State private var repsRight = ""
    @State private var weightRight = ""

    /// Each-side exercise the person chose to log side by side.
    private var bySide: Bool { self.set.workoutExercise?.logsEachSide == true && !timed }
    private var measurement: GymCore.Measurement { self.set.workoutExercise?.measurement ?? .repsWeight }
    private var showsWeight: Bool { measurement == .repsWeight || self.set.targetWeightKg != nil }
    private var timed: Bool { self.set.isTimed }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text(self.set.marker).font(.caption.bold()).foregroundStyle(.secondary).frame(width: 14)
                switch self.set.status {
                case .completed:
                    Text(self.set.summary).font(.body.weight(.medium))
                    Spacer()
                    toggle("checkmark.circle.fill", .green, label: "Logged, tap to undo") { Session.undo(self.set, in: workout, context) }
                case .skipped:
                    Text(Self.target(self.set)).strikethrough().foregroundStyle(.secondary)
                    Spacer()
                    toggle("forward.end.circle.fill", .orange, label: "Skipped, tap to undo") { Session.skip(self.set, false, context) }
                case .planned:
                    if active {
                        if timed {
                            NumberEntry(unit: "sec", text: $seconds, decimals: false)
                            if let total = Double(seconds) ?? self.set.targetDurationS, total > 0 {
                                // Counts down and logs itself at zero.
                                Button {
                                    hideKeyboard()
                                    Countdown.shared.start(self.set, seconds: total, in: workout, context)
                                } label: { Image(systemName: "play.circle.fill").font(.system(size: 30)).foregroundStyle(.orange) }
                                .frame(minWidth: 44, minHeight: 44)
                                .accessibilityLabel("Start countdown")
                            }
                        } else if bySide {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text("L").font(.caption.bold()).foregroundStyle(.secondary)
                                    NumberEntry(unit: "reps", text: $reps, decimals: false)
                                    if showsWeight { NumberEntry(unit: "kg", text: $weight, decimals: true) }
                                }
                                HStack(spacing: 6) {
                                    Text("R").font(.caption.bold()).foregroundStyle(.secondary)
                                    NumberEntry(unit: "reps", text: $repsRight, decimals: false)
                                    if showsWeight { NumberEntry(unit: "kg", text: $weightRight, decimals: true) }
                                }
                            }
                        } else {
                            NumberEntry(unit: "reps", text: $reps, decimals: false)
                            if showsWeight { NumberEntry(unit: "kg", text: $weight, decimals: true) }
                        }
                        Spacer(minLength: 4)
                        toggle("forward.end.circle", .secondary, label: "Skip") { Session.skip(self.set, true, context) }
                            .padding(.trailing, 14)   // well apart from Log
                        toggle("checkmark.circle", .accentColor, label: "Log") { log() }
                    } else {
                        Text(Self.target(self.set))
                    }
                }
            }
            // Only what the boxes don't already show: a rep range, the RIR, or a target you've moved away from.
            if self.set.status == .planned && active, let extra = extraTarget {
                Text(extra).font(.caption2).foregroundStyle(.secondary).padding(.leading, 22).lineLimit(2)
            }
            // Rest after this set, so the plan's pacing is visible at a glance.
            if self.set.status == .planned, rest > 0 {
                Label(Fmt.duration(Double(rest)) + " rest", systemImage: "timer")
                    .font(.caption2).foregroundStyle(.indigo).padding(.leading, 22)
            }
        }
        .buttonStyle(.borderless)
        .padding(6)
        .background(isNext && active ? Color.accentColor.opacity(0.12) : .clear, in: .rect(cornerRadius: 8))
        .onAppear(perform: prefill)
    }

    private func toggle(_ symbol: String, _ colour: Color, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 30)).foregroundStyle(colour) }
            .frame(minWidth: 44, minHeight: 44)
            .disabled(!active)
            .accessibilityLabel(label)
    }

    /// Starts from what was already entered, else the plan's target (lowest reps of the range).
    private func prefill() {
        reps = (self.set.reps ?? self.set.targetRepsMin).map(String.init) ?? ""
        weight = (self.set.weightKg ?? self.set.targetWeightKg).map { $0 == $0.rounded() ? String(Int($0)) : String($0) } ?? ""
        seconds = (self.set.durationS ?? self.set.targetDurationS).map { String(Int($0)) } ?? ""
        repsRight = (self.set.repsRight ?? self.set.reps ?? self.set.targetRepsMin).map(String.init) ?? ""
        weightRight = (self.set.weightKgRight ?? self.set.weightKg ?? self.set.targetWeightKg)
            .map { $0 == $0.rounded() ? String(Int($0)) : String($0) } ?? ""
    }

    private func log() {
        func number(_ s: String) -> Double? { Double(s.replacingOccurrences(of: ",", with: ".")) }
        // A box still focused and empty keeps the value it had.
        let r = Int(reps) ?? self.set.reps ?? self.set.targetRepsMin
        let kg = number(weight) ?? self.set.weightKg ?? self.set.targetWeightKg
        let sec = number(seconds) ?? self.set.durationS ?? self.set.targetDurationS
        let rRight = bySide ? Int(repsRight) ?? self.set.repsRight ?? r : nil
        let kgRight = bySide && showsWeight ? number(weightRight) ?? self.set.weightKgRight ?? kg : nil
        hideKeyboard()
        Session.log(self.set, reps: timed ? nil : r, weightKg: timed || !showsWeight ? nil : kg,
                    durationS: timed ? sec : nil, distanceM: nil, repsRight: rRight, weightKgRight: kgRight,
                    in: workout, context)
    }

    private var extraTarget: String? {
        let s = self.set
        var parts: [String] = []
        if timed {
            if let d = s.targetDurationS, Double(seconds) != d { parts.append("target " + Fmt.duration(d)) }
        } else {
            if let lo = s.targetRepsMin {
                if let hi = s.targetRepsMax, hi != lo { parts.append("\(lo)-\(hi) reps") }
                else if Int(reps) != lo { parts.append("target \(lo) reps") }
            }
            if let kg = s.targetWeightKg, Double(weight.replacingOccurrences(of: ",", with: ".")) != kg {
                parts.append("target " + Fmt.kg(kg))
            }
        }
        if let rir = s.targetRIR { parts.append("RIR \(rir)") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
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

/// A small number box. Tapping it starts a fresh number (the old one shows faintly until you type), so there's
/// nothing to delete first; leaving it empty keeps the old value. Number pad for whole numbers.
struct NumberEntry: View {
    let unit: String
    @Binding var text: String
    let decimals: Bool
    @FocusState private var focused: Bool
    @State private var before = ""

    var body: some View {
        HStack(spacing: 2) {
            TextField(before.isEmpty ? unit : before, text: $text)
                .keyboardType(decimals ? .decimalPad : .numberPad)
                .multilineTextAlignment(.center).frame(width: 52)
                .font(.body.monospacedDigit().weight(.semibold))
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onChange(of: focused) { _, isFocused in
                    if isFocused { before = text; text = "" }
                    else if text.isEmpty { text = before }
                }
            Text(unit).font(.caption2).foregroundStyle(.secondary)
        }
    }
}

@MainActor func hideKeyboard() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
}
