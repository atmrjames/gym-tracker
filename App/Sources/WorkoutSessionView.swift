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
    @State private var renaming = ""
    @State private var scrollRequest = 0
    @State private var keyboardUp = false
    @State private var countdown = Countdown.shared
    @State private var addingExercise = false
    /// Swapping the exercise on now, from the top menu or the floating bar (James, 18 Dec: easy to find mid-workout).
    @State private var swappingEntry: WorkoutExercise?
    @State private var showingHeart = false
    @State private var library = ExerciseLibrary()
    /// Finished and later exercises fold to one line, the one you're on stays open (James, 15 Dec).
    @AppStorage("workout.compact") private var compact = false
    /// Exercises in the order they were done, not the plan's (James, 15 Dec).
    @AppStorage("workout.timeline") private var timeline = false
    @State private var connectingMachine = false
    @State private var focusing = false
    /// Full screen has shrunk back to the bar's place: the real one shows under it before it goes, so there's no gap.
    @State private var landing = false
    /// Where the floating bar is, for full screen to grow out of.
    @State private var barFrame = CGRect.zero
    @State private var reorder = Reorder()
    @Environment(\.dismiss) private var dismiss

    private var active: Bool { workout.status == .active }

    var body: some View {
        if workout.status == .completed {
            WorkoutDetailView(workout: workout, showsDone: true)   // straight after End
        } else {
            session
        }
    }

    /// Blocks as the list shows them: the leading warm-up singles together, the rest one each.
    static func sections(_ blocks: [WorkoutBlock]) -> [[WorkoutBlock]] {
        var out: [[WorkoutBlock]] = []
        var warming = true
        for b in blocks {
            let sets = b.orderedExercises.flatMap(\.orderedSets)
            let warm = b.kindRaw == BlockType.single.rawValue && !sets.isEmpty
                && sets.allSatisfy { $0.kind == .warmup || $0.kind == .mobility }
            if warm && warming, let last = out.last, !last.isEmpty, out.count == 1 { out[0].append(b); continue }
            if warm && warming && out.isEmpty { out.append([b]); continue }
            warming = false
            out.append([b])
        }
        return out
    }

    private var session: some View {
        let next = workout.nextSet
        let ramps = workout.carriedRamps
        // Worked out once here, not in every set row (each one walked the whole plan; 14 Dec freeze).
        let rests = workout.restsAfter()
        return ScrollViewReader { proxy in List {
            PlanIssuesBanner(workout: workout)
            if workout.orderedBlocks.isEmpty {
                Section {
                    Button("Paste plan", systemImage: "doc.on.clipboard", action: pastePlan)
                    Button("Add exercises", systemImage: "plus.circle") { addingExercise = true }
                } footer: {
                    Text("Copy the plan's CSV from ChatGPT, or build the workout as you go.")
                }
            }
            // Ramp-only blocks done inside a superset are drawn inside its card, in the order they're done.
            // The warm-up and mobility singles at the start share one card, like a superset (James, 15 Dec).
            if timeline {
                // Every set in the order it's done, supersets interleaved (James, 15 and 17 Dec: timeline order).
                TimelineRows(workout: workout, next: next, active: active, rests: rests, compact: compact)
            } else {
            ForEach(Self.sections(workout.orderedBlocks.filter { !ramps.hidden.contains($0.persistentModelID) }),
                    id: \.first!.persistentModelID) { blocks in
                let current = blocks.contains { $0 === next?.workoutExercise?.block }
                Section {
                    ForEach(blocks) { block in
                        ForEach(block.orderedExercises) { entry in
                            // Warm-ups and stretches fold even while they're on (James, 17 Dec); the bar logs them.
                            ExerciseRows(entry: entry, workout: workout, next: next, active: active,
                                         extraSets: ramps.extra[entry.persistentModelID] ?? [], rests: rests,
                                         compact: compact && (!current || WorkoutEdit.isWarmUp(entry)))
                        }
                    }
                } header: {
                    if blocks.count > 1 {
                        Text("Warm-up")
                    } else if let block = blocks.first, block.kindRaw != BlockType.single.rawValue {
                        Text(block.heading)
                            .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading).contentShape(.rect)
                            // Held and dragged, the whole superset moves together.
                            .gesture(HoldAndDrag(entry: block.orderedExercises.first, whole: true, workout: workout, reorder: reorder, context: context))
                    }
                }
            }
            }
            // A + at the foot of the list adds an exercise at the end (James, 16 Dec).
            if !workout.orderedBlocks.isEmpty {
                Section {
                    Button { addingExercise = true } label: {
                        // The + in the app's teal (James, 24 Dec), the words still grey.
                        Label { Text("Add exercise") } icon: { Image(systemName: "plus.circle").foregroundStyle(Color.accentColor) }
                            .font(.subheadline)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            // Quieter than the exercises' cards (James, 20 Dec: lower contrast).
                            .background(Color(.secondarySystemGroupedBackground).opacity(0.5), in: .rect(cornerRadius: 16))
                    }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
        }
        .workoutPage()
        // Logging from the floating bar (or AirPods, Watch) keeps the list on the set that's up next.
        // During the rest after an exercise's last set, the list stays on that exercise so its RIR and quick notes
        // can be filled in; it moves on when the rest ends (James, 20 Dec).
        .onChange(of: next?.uid) { _, uid in
            guard let uid else { return }
            let last = workout.executionOrder.filter { $0.status == .completed }.max { ($0.loggedAt ?? .distantPast) < ($1.loggedAt ?? .distantPast) }
            if let last, last.workoutExercise !== next?.workoutExercise, (workout.restEndsAt ?? .distantPast) > .now {
                withAnimation { proxy.scrollTo(last.uid, anchor: .center) }
            } else {
                withAnimation { proxy.scrollTo(uid, anchor: .center) }
            }
        }
        .task(id: workout.restEndsAt) {
            // Skipped (or no rest): straight on to what's next.
            if let ends = workout.restEndsAt, ends > .now { try? await Task.sleep(for: .seconds(ends.timeIntervalSinceNow)) }
            guard !Task.isCancelled, let uid = workout.nextSet?.uid else { return }
            withAnimation { proxy.scrollTo(uid, anchor: .center) }
        }
        // Tapping the bar's empty space comes back to what's next (James, 15 Dec).
        .onChange(of: scrollRequest) { _, _ in
            let target = Session.awaitingRIR(workout)?.orderedSets.last?.uid ?? workout.nextSet?.uid
            if let target { withAnimation { proxy.scrollTo(target, anchor: .center) } }
        }
        }
        // Exercise headers dragged to a new place (James, 15 and 17 Dec), over a list of just the headers.
        .environment(\.reorder, reorder)
        // The rest timer floats above the list, so starting or ending a rest never shifts what you're looking at.
        .safeAreaInset(edge: .bottom) {
            if workout.status == .planned {
                // Full screen before starting too (James, 18 Dec): swipe up, or the menu.
                if !keyboardUp {
                    PlannedBar(workout: workout)
                        .modifier(GlassBubble(swipeUp: expand))
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { barFrame = $0 }
                        .opacity(focusing && !landing ? 0 : 1)
                }
            } else if active, !keyboardUp || workout.pausedAt != nil || countdown.running(in: workout) != nil {
                // Whatever the bar shows (paused, a timed set, a rest, a set), swiping it up grows it to fill the
                // screen (James, 17 Dec). It stays under the keyboard rather than riding up with it (James, 15 Dec).
                bar
                // Hold the bar for what's often wanted mid-set (James, 18 Dec: Swap should be easy to find).
                .contextMenu {
                    if let entry = workout.nextSet?.workoutExercise {
                        Button("Swap \(entry.exerciseName)", systemImage: "arrow.triangle.2.circlepath") { swappingEntry = entry }
                        Button(entry.notes == nil ? "Add note" : "Edit note", systemImage: "note.text") { NotePrompt.ask(entry, context) }
                    }
                    Button("Full screen", systemImage: "arrow.up.left.and.arrow.down.right") { expand() }
                }
                .modifier(GlassBubble(swipeUp: expand))
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { barFrame = $0 }
                .opacity(focusing && !landing ? 0 : 1)
            }
        }
        // After the bar, so it covers that too and has the whole screen.
        .overlay { if reorder.dragging != nil { ReorderPanel(reorder: reorder).transition(.opacity) } }
        .animation(.easeOut(duration: 0.15), value: reorder.dragging != nil)
        .scrollDismissesKeyboard(.interactively)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in if !NotePrompt.showing { keyboardUp = true } }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardUp = false }
        .navigationTitle(workout.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                // In the app's accent colour, so it's easy to find (James, 16 Dec).
                Button("Done") { hideKeyboard() }.buttonStyle(.borderedProminent).bold()
            }
            ToolbarItem(placement: .topBarTrailing) {   // always on the right (James, 17 Dec)
                // Everything else is edited in place on this page (James, 15 Dec: one workout screen).
                Menu {
                    if workout.status == .planned {
                        // Keep it under Planned on Home and start it later, the same day or another (James, 14 Dec).
                        Button("Save for later", systemImage: "tray.and.arrow.down") { try? context.save(); dismiss() }
                    }
                    Button("Rename workout", systemImage: "pencil") { renaming = workout.name; editing = true }
                    Button("Add exercise", systemImage: "plus.circle") { addingExercise = true }
                    if active, let entry = workout.nextSet?.workoutExercise {
                        Button("Swap \(entry.exerciseName)", systemImage: "arrow.triangle.2.circlepath") { swappingEntry = entry }
                    }
                    Button("Paste plan", systemImage: "doc.on.clipboard", action: pastePlan)
                    Button(MachineLink.shared.isConnected ? "Machine: \(MachineLink.shared.connectedName ?? "")" : "Connect machine",
                           systemImage: "antenna.radiowaves.left.and.right") { connectingMachine = true }
                    Divider()
                    if active || workout.status == .planned { Button("Full screen", systemImage: "arrow.up.left.and.arrow.down.right") { expand() } }
                    Toggle(isOn: $compact.animation(.smooth(duration: 0.25))) { Label("Compact view", systemImage: "rectangle.compress.vertical") }
                    Toggle(isOn: $timeline.animation(.smooth(duration: 0.25))) { Label("Timeline order", systemImage: "list.number") }
                } label: { Image(systemName: "ellipsis.circle") }
                .accessibilityLabel("Change routine")
            }
            if active, let start = workout.startedAt {
                ToolbarItem(placement: .principal) {
                    // The heart rate under the time, so it's narrow enough to sit centred with the menu and End both
                    // on the right (James, 17 Dec).
                    VStack(spacing: 0) {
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
                                // Its own width, not a timer Text's greedy one, so the clock and heart rate sit centred (James, 15 Dec).
                                TimelineView(.periodic(from: start, by: 1)) { _ in
                                    Text(Fmt.duration(workout.elapsed())).monospacedDigit().fixedSize()
                                }
                            } icon: { Image(systemName: workout.pausedAt == nil ? "stopwatch" : "pause.circle.fill") }
                            .labelStyle(.titleAndIcon)   // toolbars show icons only otherwise
                            .font(.headline)
                        }
                        .accessibilityLabel(workout.pausedAt == nil ? "Workout time, tap to pause" : "Paused, tap to resume")
                        if let hr = WatchLink.shared.heartRate {
                            Button { showingHeart = true } label: {
                                HStack(spacing: 6) {
                                    HeartRateBadge(bpm: hr, small: true)
                                    if let kcal = WatchLink.shared.calories { CaloriesBadge(kcal: kcal) }
                                }
                            }
                            .buttonStyle(.plain).fixedSize().layoutPriority(1).accessibilityHint("Shows the heart rate chart")
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    // The confirmation is attached to the button so it opens from it, not at the foot of the screen.
                    // Cleared first: tapping away from the dialog can leave this true, and then End did nothing.
                    Button("End") { confirmEnd = false; Task { confirmEnd = true } }
                        .confirmationDialog("End workout?", isPresented: $confirmEnd, titleVisibility: .visible) {
                            Button("End workout", role: .destructive) { Session.end(workout, context) }
                            Button("Go back and fill in", role: .cancel) {}
                        } message: {
                            Text(endReminder)
                        }
                }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { MachineStrip() }
        .fullScreenCover(isPresented: $focusing) {
            FocusView(workout: workout, bar: barFrame,
                      small: workout.status == .planned ? AnyView(PlannedBar(workout: workout)) : AnyView(bar), endReminder: endReminder,
                      close: {
                          instantly { landing = true }
                          Task { try? await Task.sleep(for: .milliseconds(60)); instantly { focusing = false; landing = false } }
                      },
                      end: { instantly { focusing = false }; Session.end(workout, context) })
                .presentationBackground(.clear)
        }
        .sheet(isPresented: $connectingMachine) { NavigationStack { MachinePicker() } }
        .sheet(isPresented: $showingHeart) { LiveHeartSheet(workout: workout) }
        .sheet(item: $swappingEntry) { entry in
            NavigationStack { SwapExercisePicker(entry: entry, library: library) }
                .task { library = (try? GymStore(context).library()) ?? ExerciseLibrary() }
        }
        .sheet(isPresented: $addingExercise) {
            NavigationStack {
                ExercisePicker(title: "Add exercise", library: library) {
                    WorkoutEdit.addExercise($0, to: workout, context)
                    LiveWorkout.update(workout)
                }
            }
            .task { library = (try? GymStore(context).library()) ?? ExerciseLibrary() }
        }
        .alert("Rename workout", isPresented: $editing) {
            TextField("Name", text: $renaming)
            Button("Save") { if !renaming.trimmingCharacters(in: .whitespaces).isEmpty { workout.name = renaming; try? context.save(); LiveWorkout.update(workout) } }
            Button("Cancel", role: .cancel) {}
        }
    }

    /// The cover itself comes and goes unseen; FocusView draws the bar growing and shrinking.
    private func instantly(_ change: () -> Void) {
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t, change)
    }

    /// The floating bar: full screen draws it too, as it grows out of it and shrinks back.
    private var bar: some View {
        Group {
            if workout.pausedAt != nil {
                PausedBanner(workout: workout)
            } else if let set = countdown.running(in: workout) {
                CountdownBanner(set: set, workout: workout)
            } else {
                // Already looking at what's next, a tap grows the bar to full screen (James, 18 Dec).
                WorkoutBar(workout: workout, open: { if NextRow.visible { expand() } else { scrollRequest += 1 } }, end: { Session.end(workout, context) }, endReminder: endReminder)
            }
        }
        .overlay(alignment: .top) { Capsule().fill(.white.opacity(0.5)).frame(width: 36, height: 5).padding(.top, 6).allowsHitTesting(false) }
    }

    private func expand() { hideKeyboard(); instantly { focusing = true } }

    /// What's still missing before ending (James, 14 Dec): sets not logged and exercises with no RIR.
    private var endReminder: String {
        let left = workout.executionOrder.filter { $0.status == .planned }.count
        let noRIR = workout.orderedBlocks.flatMap(\.orderedExercises).filter { e in
            e.orderedSets.contains { $0.status == .completed && $0.kind == .working }
                && !e.isRide && (e.effortRPE == nil || e.logsEachSide && e.effortRPERight == nil)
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

/// The floating bar as a glass bubble (James, 18 Dec): it squishes a little when touched, follows the finger a short
/// way with some give, and springs back; swiped up, it grows to fill the screen.
/// Whether the set up next is in view in the workout's list.
@MainActor enum NextRow { static var visible = false }

struct GlassBubble: ViewModifier {
    var swipeUp: (() -> Void)?
    @State private var pressed = false
    @State private var drag = CGSize.zero

    /// Moves less the further it's pulled, up to about 50 points.
    private static func give(_ d: CGFloat) -> CGFloat {
        let limit: CGFloat = 50
        return (d < 0 ? -1 : 1) * limit * (1 - 1 / (abs(d) / limit * 0.6 + 1))
    }

    func body(content: Content) -> some View {
        let up = max(0, -drag.height)
        content
            .scaleEffect(x: pressed ? 1.015 : 1, y: (pressed ? 0.975 : 1) + min(0.05, up / 1200), anchor: .bottom)
            .offset(x: Self.give(drag.width) * 0.4, y: Self.give(drag.height))
            .simultaneousGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        if !pressed { withAnimation(.spring(duration: 0.22, bounce: 0.5)) { pressed = true } }
                        drag = v.translation
                    }
                    .onEnded { v in
                        let swiped = v.translation.height < -40 || v.predictedEndTranslation.height < -160
                        if swiped, let swipeUp { swipeUp() }
                        withAnimation(.spring(duration: 0.5, bounce: 0.45)) { pressed = false; drag = .zero }
                    }
            )
    }
}

/// A planned workout's floating bar: what it is at a glance and Start (James, 15 Dec: Start in the bar).
struct PlannedBar: View {
    let workout: Workout
    @Environment(\.modelContext) private var context

    var body: some View {
        let entries = workout.workingEntries   // as Home's card counts them: warm-ups left out
        let working = entries.flatMap(\.orderedSets).filter { $0.kind == .working }.count
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(workout.title).font(.headline).lineLimit(1)
                // His own pace from past sessions, else the plan's guess (James, 15 Dec).
                // Time, exercises, sets: the order of Home's card (James, 18 Dec).
                Text([(Estimates.shared.minutesLeft(workout) ?? workout.estimatedMinutes).map { "~\($0) min" },
                      "\(entries.count) exercise\(entries.count == 1 ? "" : "s")", "\(working) set\(working == 1 ? "" : "s")"]
                    .compactMap { $0 }.joined(separator: " · "))
                    .font(.subheadline).opacity(0.85)
            }
            Spacer(minLength: 4)
            Button { Session.start(workout, context) } label: {
                Label("Start", systemImage: "play.fill").font(.title3.bold()).padding(.horizontal, 18).padding(.vertical, 14)
            }
            .buttonStyle(BarButtonStyle(colour: .green))
            .disabled(entries.isEmpty)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 18).padding(.vertical, 16)
        .background(Color.green.opacity(0.72), in: .rect(cornerRadius: 24))
        .glassEffect(.regular.tint(Color.green.opacity(0.5)).interactive(), in: .rect(cornerRadius: 24))
        .shadow(color: .black.opacity(0.2), radius: 8, y: 2)
        .padding(.horizontal)
        .padding(.bottom, 4)
    }
}

/// In the rest banner's place while the workout is paused.
struct PausedBanner: View {
    let workout: Workout
    @Environment(\.modelContext) private var context
    @State private var nudge = PauseNudge.shared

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
        // Shakes and swells when a set is logged while paused, so it's clear why nothing happened (James, 16 Dec).
        .keyframeAnimator(initialValue: Nudge(), trigger: nudge.count) { content, v in
            content.offset(x: v.x).scaleEffect(v.scale)
        } keyframes: { _ in
            KeyframeTrack(\.x) {
                CubicKeyframe(-14, duration: 0.07); CubicKeyframe(14, duration: 0.1)
                CubicKeyframe(-9, duration: 0.09); CubicKeyframe(9, duration: 0.09); CubicKeyframe(0, duration: 0.08)
            }
            KeyframeTrack(\.scale) {
                SpringKeyframe(1.05, duration: 0.18); SpringKeyframe(1, duration: 0.3)
            }
        }
        .padding(.horizontal)
        .padding(.bottom, 4)
    }

    struct Nudge { var x = 0.0; var scale = 1.0 }
}

/// The floating bars' main button: white with the bar's colour, darkened, for the label, so it reads in
/// bright light (James, 16 Dec: the label all but vanished on white).
struct BarButtonStyle: ButtonStyle {
    let colour: Color
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(colour.mix(with: .black, by: 0.45))
            .background(Color.white.opacity(configuration.isPressed ? 0.75 : 1), in: .capsule)
            .opacity(enabled ? 1 : 0.5)
    }
}

/// What the floating bar is showing beyond the workout itself, shared by the bar, the copy of it that full screen
/// grows out of, and full screen. Each kept its own, so after a set or an RIR done in full screen the bar came back
/// showing something else, at another height, then jumped (James, 24 Dec).
@MainActor @Observable
final class BarState {
    static let shared = BarState()
    /// The exercise whose RIR is being asked for: kept after the RIR is picked, so quick notes can follow, until Done
    /// (15 Dec) or until the workout moves on from the set that was next then.
    private var held: (exercise: PersistentIdentifier, next: UUID?)?
    private(set) var finish: Date?

    func hold(_ entry: WorkoutExercise, _ workout: Workout) { held = (entry.persistentModelID, workout.nextSet?.uid) }
    func release() { held = nil }

    /// Looked up in the workout each time, so a deleted exercise just drops out.
    func asking(_ workout: Workout) -> WorkoutExercise? {
        if let entry = Session.awaitingRIR(workout) { return entry }
        guard let held, held.next == workout.nextSet?.uid else { return nil }
        return workout.orderedBlocks.flatMap(\.orderedExercises).first { $0.persistentModelID == held.exercise }
    }

    func updateFinish(_ workout: Workout) {
        let new = Estimates.shared.finish(workout)
        if new != finish { finish = new }
    }
}

extension View {
    /// Keeps BarState up with the workout.
    func followsBar(_ workout: Workout) -> some View {
        onChange(of: Session.awaitingRIR(workout)?.persistentModelID, initial: true) { _, id in
            if id != nil, let entry = Session.awaitingRIR(workout) { BarState.shared.hold(entry, workout) }
        }
        // And again every 20 s, so it follows how the session is really going (James, 18 Dec).
        .task(id: workout.nextSet?.uid) {
            while !Task.isCancelled {
                BarState.shared.updateFinish(workout)
                try? await Task.sleep(for: .seconds(20))
            }
        }
    }
}

/// The floating bar (James, 14 Dec): rest, then what's up next with a Log button, and the RIR once an exercise
/// is done, so a workout that goes to plan can be run from the bar alone. Home shows it too while a workout is
/// under way (tap it to go back).
struct WorkoutBar: View {
    let workout: Workout
    /// Tapping the bar's empty space: on Home, opens the workout; in it, scrolls back to what's next (James, 15 Dec).
    var open: (() -> Void)? = nil
    /// End from the bar once every set is done (James, 15 Dec); nil on Home, where tapping opens the workout.
    var end: (() -> Void)? = nil
    /// What's still missing, shown in the End confirmation (which opens from the bar's own button).
    var endReminder: String = ""
    @Environment(\.modelContext) private var context
    @State private var confirmEnd = false
    @State private var state = BarState.shared

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            let remaining = (workout.restEndsAt ?? .distantPast).timeIntervalSince(timeline.date)
            let resting = remaining > 0
            let next = workout.nextSet
            let colour = resting ? Color.indigo : Color.green
            let rirEntry = state.asking(workout)
            VStack(alignment: .leading, spacing: 12) {
                if resting {
                    HStack(alignment: .center) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text("REST").font(.caption.bold()).opacity(0.85)
                            Text(Fmt.duration(remaining)).font(.system(size: 44, weight: .bold, design: .rounded).monospacedDigit())
                        }
                        Spacer()
                        // −10 s too (James, 15 Dec).
                        barButton("−10 s") { Session.addRest(-10, workout, context) }
                        barButton("+10 s") { Session.addRest(10, workout, context) }
                        barButton("Skip") { Session.skipRest(workout, context) }
                    }
                }
                if rirEntry == nil, let done = Session.justRated(workout) {
                    FeedbackLine(entry: done) { state.hold(done, workout) }
                }
                if let entry = rirEntry {
                    RIRPanel(entry: entry, workout: workout) { state.release() }
                } else if let next {
                    // Icon and name, the numbers big on their own line, and Log: readable from the bench (James, 15 Dec).
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                ExerciseIcon(exercise: next.workoutExercise?.exercise, name: next.workoutExercise?.exerciseName ?? "", size: .headline, tint: .white)
                                Text(next.workoutExercise?.exerciseName ?? "").font(.headline).lineLimit(1)
                            }
                            .opacity(resting ? 0.9 : 1)
                            // The RIR target smaller than the reps, weight or time (James, 16 Dec).
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(SetRow.target(next, rir: false, hand: false, cadence: false))
                                    .font(resting ? .title2.weight(.bold) : .system(size: 32, weight: .heavy, design: .rounded))
                                    .lineLimit(1).minimumScaleFactor(0.6).layoutPriority(1)
                                if let rir = next.targetRIR {
                                    Text("RIR \(rir)").font(.subheadline.bold()).opacity(0.85).fixedSize()
                                }
                            }
                            .monospacedDigit()
                            // When it should finish at his usual pace (James, 15 Dec: predict the session's length).
                            // "Per hand" down here, so the numbers keep their room (James, 18 Dec).
                            Text([next.setLabel, next.cadenceTarget, next.perHand && (next.weightKg ?? next.targetWeightKg) != nil ? "per hand" : nil, state.finish.map { "done ~" + $0.formatted(date: .omitted, time: .shortened) }]
                                .compactMap { $0 }.joined(separator: " · "))
                                .font(.caption.bold()).opacity(0.8)
                        }
                        Spacer(minLength: 4)
                        Button { Session.logNext(workout, context) } label: {
                            Label(Session.sideLabel(next) ?? (next.hasCountdown ? "Start" : "Log"), systemImage: next.hasCountdown ? "stopwatch.fill" : "checkmark")
                                .font(.title3.bold()).padding(.horizontal, 18).padding(.vertical, 14)
                        }
                        .buttonStyle(BarButtonStyle(colour: colour))
                    }
                } else if let end {
                    HStack {
                        Text("All sets done").font(.title3.bold())
                        Spacer()
                        // The confirmation opens from this button, not the top bar's End (James, 15 Dec).
                        Button { confirmEnd = false; Task { confirmEnd = true } } label: {
                            Label("End workout", systemImage: "flag.checkered").font(.headline).padding(.horizontal, 14).padding(.vertical, 10)
                        }
                        .buttonStyle(BarButtonStyle(colour: .green))
                        .confirmationDialog("End workout?", isPresented: $confirmEnd, titleVisibility: .visible) {
                            Button("End workout", role: .destructive, action: end)
                            Button("Go back and fill in", role: .cancel) {}
                        } message: { Text(endReminder) }
                    }
                } else {
                    Text("All sets done. Tap End when you're ready.").font(.headline)
                }
            }
            .followsBar(workout)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(.white)
            .padding(.horizontal, 18).padding(.vertical, 16)
            // Liquid Glass, tinted strongly so it stays mostly opaque and saturated (James, 15 Dec).
            .background(colour.opacity(0.72), in: .rect(cornerRadius: 24))
            .glassEffect(.regular.tint(colour.opacity(0.5)).interactive(), in: .rect(cornerRadius: 24))
            .shadow(color: .black.opacity(0.2), radius: 8, y: 2)
            .contentShape(.rect)
            .onTapGesture { open?() }
        }
        .buttonStyle(.borderless)
        .padding(.horizontal)
        .padding(.bottom, 4)
    }

    private func barButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).font(.headline).padding(.horizontal, 2).padding(.vertical, 4) }
            .buttonStyle(.bordered).tint(.white)
    }
}

/// The RIR and quick notes just given for the exercise before, so he can see what he picked (James, 17 Dec). Tap it
/// to change them.
struct FeedbackLine: View {
    let entry: WorkoutExercise
    let edit: () -> Void

    var body: some View {
        Button(action: edit) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                Text(([entry.exerciseName] + Session.feedbackText(entry) + [entry.notes].compactMap { $0 }).joined(separator: " · ")).lineLimit(2).multilineTextAlignment(.leading)
                Image(systemName: "pencil").opacity(0.7)
            }
            .font(.subheadline.weight(.semibold)).opacity(0.9).contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityHint("Tap to change")
    }
}

/// RIR as five even buttons, the quick notes, then Done once it's picked: in the floating bar and full screen.
struct RIRPanel: View {
    let entry: WorkoutExercise
    let workout: Workout
    /// Nothing more to ask: back to the next set.
    let close: () -> Void
    @Environment(\.modelContext) private var context

    var body: some View {
        VStack(alignment: .leading, spacing: 12) { rows }
    }

    @ViewBuilder private var rows: some View {
        HStack(spacing: 8) {
            ExerciseIcon(exercise: entry.exercise, name: entry.exerciseName, size: .headline, tint: .white)
            Text("RIR · \(entry.exerciseName)").font(.headline).lineLimit(1)
            Spacer(minLength: 4)
        }
        // Once picked, the buttons fold to the choice, so he can see what he picked; tap it to change (James,
        // 17 Dec). It keeps their place and height (James, 18 Dec).
        rir(right: false, label: entry.logsEachSide ? "L" : nil)
        if entry.logsEachSide { rir(right: true, label: "R") }
        // As many quick notes as apply, or one of his own from the pencil (James, 18 Dec); Done closes the panel.
        ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                Button { NotePrompt.ask(entry, context) } label: {
                    Image(systemName: "pencil").font(.subheadline.weight(.bold)).padding(.horizontal, 12).padding(.vertical, 7)
                        .foregroundStyle(entry.notes == nil ? .white : Color.green)
                        .background(entry.notes == nil ? Color.white.opacity(0.2) : Color.white, in: .capsule)
                }
                .accessibilityLabel(entry.notes == nil ? "Write a note" : "Edit the note")
                ForEach(Session.feedbackTags, id: \.self) { tag in
                    let on = entry.feedbackTags.contains(tag)
                    Button {
                        Session.toggle(tag: tag, entry, context)
                    } label: {
                        Text(tag).font(.subheadline.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 7)
                            .foregroundStyle(on ? Color.green : .white)
                            .background(on ? Color.white : Color.white.opacity(0.2), in: .capsule)
                    }
                }
            }
        }
        // Tagged pain: how much, 0-10 (Claude, 20 Dec).
        if entry.feedbackTags.contains("Pain") || entry.exercise?.painTracked == true { PainScale(entry: entry, onPanel: true) }
        if let note = entry.notes {
            Button { NotePrompt.ask(entry, context) } label: {
                Label(note, systemImage: "note.text").font(.subheadline).lineLimit(2).opacity(0.9).multilineTextAlignment(.leading)
            }
            .buttonStyle(.plain)
        }
        // Always there, so picking a RIR doesn't make the panel grow (James, 18 Dec: it jumped as he chose). Before
        // a RIR it skips: back to the next set, and the RIR can still be given in the list.
        let rated = Session.awaitingRIR(workout) == nil
        Button {
            if !rated { RIRSkips.ids.insert(entry.persistentModelID); LiveWorkout.update(workout) }
            close()
        } label: {
            Text(rated ? "Done" : "Skip").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 10)
        }
        .buttonStyle(BarButtonStyle(colour: .green))
        .transaction { $0.animation = nil }
    }

    @ViewBuilder private func rir(right: Bool, label: String?) -> some View {
        if let rpe = right ? entry.effortRPERight : entry.effortRPE {
            HStack(spacing: 8) {
                if let label { Text(label).font(.headline).frame(width: 18) }
                Button { Session.setEffort(rir: nil, right: right, entry, context) } label: {
                    Label(Session.rirText(rpe), systemImage: "checkmark").font(.title3.bold().monospacedDigit())
                        .padding(.horizontal, 18).frame(minHeight: 46)
                        .foregroundStyle(Color.green).background(Color.white, in: .rect(cornerRadius: 12))
                }
                .accessibilityHint("Tap to change")
            }
        } else {
            rirButtons(entry, right: right, label: label)
        }
    }

    private func rirButtons(_ entry: WorkoutExercise, right: Bool, label: String?) -> some View {
        let stored = right ? entry.effortRPERight : entry.effortRPE
        return HStack(spacing: 8) {
            if let label { Text(label).font(.headline).frame(width: 18) }
            ForEach(0...4, id: \.self) { n in
                let chosen = stored.map { Int(10 - $0) } == n
                Button { Session.setEffort(rir: chosen ? nil : n, right: right, entry, context) } label: {
                    Text(n == 4 ? "4+" : "\(n)").font(.title3.bold().monospacedDigit())
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .foregroundStyle(chosen ? Color.green : .white)
                        .background(chosen ? Color.white : Color.white.opacity(0.2), in: .rect(cornerRadius: 12))
                }
            }
        }
    }
}

/// A timed set counting down, in the rest banner's place. It logs itself at zero.
struct CountdownBanner: View {
    let set: WorkoutSet
    let workout: Workout
    @State private var countdown = Countdown.shared

    var body: some View {
        // Read against the clock now, not the last tick, so tapping the 3, 2, 1 switches at once (James, 16 Dec).
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            let now = Date.now
            let remaining = countdown.remaining(at: now) ?? 0
            let leadIn = (countdown.started ?? .distantPast).timeIntervalSince(now)
            if leadIn > 0 {
                // 3, 2, 1: tap to start straight away (no label needed, James 16 Dec).
                HStack {
                    Text(set.workoutExercise?.exerciseName.uppercased() ?? "TIMED SET").font(.caption.bold()).opacity(0.85).lineLimit(1)
                    Spacer()
                    Text("\(Int(leadIn.rounded(.up)))").font(.system(size: 56, weight: .heavy, design: .rounded).monospacedDigit())
                    Spacer()
                }
                .foregroundStyle(.white)
                .padding(14)
                .background(Color.orange, in: .rect(cornerRadius: 18))
                .contentShape(.rect)
                .onTapGesture { countdown.startNow() }
            } else {
            VStack(spacing: 10) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(set.workoutExercise?.exerciseName.uppercased() ?? "TIMED SET").font(.caption.bold()).opacity(0.85).lineLimit(1)
                    Text(Fmt.duration(remaining.rounded(.up)))
                        .font(.system(size: 44, weight: .bold, design: .rounded).monospacedDigit())
                }
                Spacer()
                Button { countdown.discard(); LiveWorkout.update(workout) } label: { Text("Discard").font(.headline).padding(.horizontal, 4) }
                    .buttonStyle(.bordered).tint(.white)
                Button { countdown.finish() } label: { Text("Log").font(.headline).padding(.horizontal, 4) }
                    .buttonStyle(.bordered).tint(.white)
            }
            if set.isRide { RideBarLevel(set: set) }
            }
            .foregroundStyle(.white)
            .padding(14)
            .background(Color.orange, in: .rect(cornerRadius: 18))
            .shadow(color: .black.opacity(0.25), radius: 8, y: 2)
            }
        }
        .padding(.horizontal)
        .padding(.bottom, 4)
    }
}

/// Live heart rate with its Apple Fitness zone, from the Watch.
struct HeartRateBadge: View {
    let bpm: Double
    var small = false

    var body: some View {
        let zone = HeartZones.mine.zone(for: bpm)
        HStack(spacing: 4) {
            Image(systemName: "heart.fill").font(small ? .caption2 : .body).foregroundStyle(.red)
            Text("\(Int(bpm))").font((small ? Font.caption.bold() : .headline).monospacedDigit())
            Text("Z\(zone)").font((small ? Font.caption2 : .caption).bold().monospacedDigit()).foregroundStyle(.black)
                .frame(minWidth: 24).padding(.vertical, 1)
                .background(HeartZones.colour(zone), in: .rect(cornerRadius: 4))
        }
    }
}

/// Active calories so far, beside the heart rate (James, 24 Dec).
struct CaloriesBadge: View {
    let kcal: Double
    var body: some View {
        HStack(spacing: 2) {
            Image(systemName: "flame.fill").font(.caption2).foregroundStyle(.orange)
            Text("\(Int(kcal.rounded()))").font(.caption.bold().monospacedDigit())
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("\(Int(kcal.rounded())) active calories")
    }
}

/// One exercise as rows of the session list (header, a row per set, footer), so a set can be swiped away.
/// Warnings and tips sit behind one info button; last time is always shown under the name (James, 14 Dec).
struct ExerciseRows: View {
    let entry: WorkoutExercise
    let workout: Workout
    let next: WorkoutSet?
    let active: Bool
    /// Ramps from a ramp-only block that's done inside this superset.
    var extraSets: [WorkoutSet] = []
    var rests: [UUID: Int] = [:]
    /// Sets folded to one line until tapped.
    var compact = false
    @Environment(\.modelContext) private var context
    @State private var opened = false

    var body: some View {
        if compact && !opened {
            // Just the header, with its sets summed up in it; tap it to open the sets (James, 17 Dec). A warm-up is
            // one short line (James, 18 Dec).
            Group {
                if WorkoutEdit.isWarmUp(entry) {
                    WarmUpLine(entry: entry, summary: Self.summary(extraSets + entry.orderedSets))
                } else {
                    ExerciseHeader(entry: entry, workout: workout, summary: Self.summary(extraSets + entry.orderedSets))
                }
            }
            .contentShape(.rect)
            .onTapGesture { withAnimation(.smooth(duration: 0.25)) { opened = true } }
        } else {
            // Tapping the header again folds it (James, 18 Dec).
            ExerciseHeader(entry: entry, workout: workout)
                .contentShape(.rect)
                .onTapGesture { if compact { withAnimation(.smooth(duration: 0.25)) { opened = false } } }
            sets
            if compact {
                Button("Show less", systemImage: "chevron.up") { withAnimation(.smooth(duration: 0.25)) { opened = false } }
                    .font(.footnote).foregroundStyle(.secondary).quietCell(WorkoutEdit.isWarmUp(entry))
            }
        }
        if let note = entry.notes {
            // Tap to edit it (James, 18 Dec).
            Button { NotePrompt.ask(entry, context) } label: {
                Label(note, systemImage: "note.text").font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.leading)
            }
            .buttonStyle(.borderless)
            .accessibilityHint("Edits the note")
            .quietCell(WorkoutEdit.isWarmUp(entry))
        }
    }

    /// The sets summed up for a folded header: "✓ 2 ramp sets · 3 × 10 × 125 kg (1/3)".
    static func summary(_ sets: [WorkoutSet]) -> String {
        groups(sets).map { g in
            // A tick only for sets done, not ones passed over.
            g.skipped == g.count && g.count > 0 ? g.text + " skipped" : g.done == g.count && g.count > 0 ? "✓ " + g.text : g.done > 0 ? g.text + " (\(g.done)/\(g.count))" : g.text
        }.joined(separator: " · ")
    }

    struct SetGroup: Identifiable {
        var id: UUID
        var ramp: Bool
        var count: Int
        var done: Int
        var skipped = 0
        var text: String
    }

    /// One set's shape: "10 × 125 kg", "0:45", "0:45 × 20 kg".
    static func shape(_ s: WorkoutSet) -> String {
        let reps = s.reps ?? s.targetRepsMax ?? s.targetRepsMin
        let kg = s.weightKg ?? s.targetWeightKg
        let secs = s.durationS ?? s.targetDurationS
        var what = ""
        if let secs, secs > 0 { what = Fmt.duration(secs) + (s.isRide ? s.nowLevel.map { " level " + PlanParser.format($0) } ?? "" : "") } else if let reps { what = (kg ?? 0) > 0 ? "\(reps)" : "\(reps) reps" }
        if let kg, kg > 0 { what += (what.isEmpty ? "" : " × ") + Fmt.kg(kg) }
        return what
    }

    /// Ramps and warm-ups as one line; then each run of working sets that look the same as one row.
    static func groups(_ sets: [WorkoutSet]) -> [SetGroup] {
        var out: [SetGroup] = []
        // A warm-up on its own (a ride, a stretch) says what it is: "0:20", "5 reps". Only ramps before work fold to a count.
        let work = sets.contains { $0.kind == .working }
        let ramps = work ? sets.filter { $0.kind == .ramp || $0.kind == .warmup } : []
        if let first = ramps.first {
            out.append(SetGroup(id: first.uid, ramp: true, count: ramps.count, done: ramps.filter { $0.status != .planned }.count,
                             skipped: ramps.filter { $0.status == .skipped }.count,
                             text: "\(ramps.count) ramp set\(ramps.count == 1 ? "" : "s")"))
        }
        var last = ""
        for s in sets where !work || (s.kind != .ramp && s.kind != .warmup) {
            let shape = shape(s)
            let done = s.status != .planned ? 1 : 0, skipped = s.status == .skipped ? 1 : 0
            if let i = out.indices.last, !out[i].ramp, shape == last {
                out[i].count += 1; out[i].done += done; out[i].skipped += skipped
            } else {
                out.append(SetGroup(id: s.uid, ramp: false, count: 1, done: done, skipped: skipped, text: shape))
            }
            last = shape
        }
        for i in out.indices where !out[i].ramp {
            let shape = out[i].text.isEmpty ? "set" : out[i].text
            out[i].text = out[i].count > 1 ? "\(out[i].count) × \(shape)" : shape
        }
        return out
    }

    @ViewBuilder private var sets: some View {
        ForEach(extraSets + entry.orderedSets) { set in
            SetRow(set: set, workout: workout, isNext: set === next, active: active, rest: rests[set.uid] ?? set.restSeconds)
                .swipeActions(edge: .trailing) {
                    Button("Delete", systemImage: "trash", role: .destructive) {
                        // The last set takes its exercise with it (James, 14 Dec).
                        if entry.orderedSets.count <= 1 && set.workoutExercise === entry { WorkoutEdit.delete(entry, context) }
                        else { WorkoutEdit.delete(set, context) }
                        LiveWorkout.update(workout)
                    }
                }
                .id(set.uid)
        }
        if active && entry.orderedSets.allSatisfy({ $0.status != .planned })
            && entry.orderedSets.contains(where: { $0.status == .completed }) {
            ExerciseFeedback(entry: entry).quietCell(WorkoutEdit.isWarmUp(entry))
        }
    }
}

struct ExerciseHeader: View {
    /// "65 kg on the stack ≈ 26 kg at the handles", for a piece whose ratio isn't 1 and the next weight planned.
    static func feltLine(_ entry: WorkoutExercise) -> String? {
        let way = entry.equipment ?? GymStore.pickEquipment(for: entry) ?? ""
        guard let piece = (entry.exercise?.equipment ?? []).first(where: { $0.forceRatio != nil && (way.isEmpty || way.contains($0.name)) }),
              let kg = (entry.orderedSets.first { $0.status == .planned } ?? entry.orderedSets.last).flatMap({ $0.weightKg ?? $0.targetWeightKg }),
              let felt = piece.core.felt(kg) else { return nil }
        return "\(Fmt.kg(kg)) on the stack ≈ \(Fmt.kg(felt)) at the \((piece.forceRatio ?? 1) > 1 ? "plate" : "handles")"
    }

    let entry: WorkoutExercise
    let workout: Workout
    /// In the compact view: the sets summed up, under the name.
    var summary: String? = nil
    @Environment(\.modelContext) private var context
    @State private var info: ExerciseInfoSheet.Part?
    @AppStorage("workout.compact") private var compact = false
    @State private var swapping = false
    @State private var pickingRest = false
    @State private var pickingSideRest = false
    @State private var settingUp = false
    @State private var library = ExerciseLibrary()
    @Environment(\.reorder) private var reorder
    /// Last time's working sets: looked up once when the row appears, not on every redraw while scrolling.
    @State private var last: (date: Date?, sets: [WorkoutSet]) = (nil, [])

    var body: some View {
        let precaution = entry.exercise?.precautions
        let eachSide = (entry.sideModeRaw ?? entry.exercise?.sideModeRaw) == SideMode.eachSide.rawValue
        let grouped = entry.block.map { $0.kindRaw != BlockType.single.rawValue } ?? false
        let warmUp = WorkoutEdit.isWarmUp(entry)
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                ExerciseIcon(exercise: entry.exercise, name: entry.exerciseName)
                // One size for every header (a warm-up's a step down, James, 24 Dec): it shrank where the row was tight, so some looked bigger than others (James, 17 Dec).
                Text(entry.exerciseName).font(warmUp ? .headline : .title3.bold()).foregroundStyle(.tint).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                // Low or Avoid by the name; Preferred isn't worth the room here.
                if entry.exercise?.preferenceRaw != ExercisePreference.preferred.rawValue { PriorityTag(exercise: entry.exercise, iconOnly: true) }
                Spacer()
                if eachSide {
                    // Each-side exercises are logged once for both sides unless this is on.
                    Button { Session.toggleEachSide(entry, context) } label: {
                        Text("L | R").font(.caption.bold()).padding(.horizontal, 6).padding(.vertical, 3)
                            .background(entry.logsEachSide ? Color.accentColor.opacity(0.2) : Color.clear, in: .capsule)
                            .overlay(Capsule().stroke(entry.logsEachSide ? Color.accentColor : Color.secondary.opacity(0.5)))
                    }
                    .accessibilityLabel(entry.logsEachSide ? "Logging each side separately" : "Log each side separately")
                }
                // Always there: history, priority, notes, instructions, muscles and equipment are all under it (James, 18 Dec).
                Button { info = .all } label: {
                    Image(systemName: "info.circle").font(.title3).foregroundStyle(precaution != nil ? Color.orange : Color.accentColor)
                }
                .accessibilityLabel("About this exercise")
                Menu {
                    Button("Add ramp set", systemImage: "stairs") { WorkoutEdit.addSet(to: entry, kind: .ramp, context); LiveWorkout.update(workout) }
                    Button(entry.isRide ? "Add section" : "Add set", systemImage: "plus") { WorkoutEdit.addSet(to: entry, kind: .working, context); LiveWorkout.update(workout) }
                    // A note for this exercise, shown under it and gathered in the summary (James, 15 Dec).
                    Button(entry.notes == nil ? "Add note" : "Edit note", systemImage: "note.text") { NotePrompt.ask(entry, context) }
                    // How he sets it up, with photos: kept with the exercise, not this workout (James, 24 Dec).
                    if entry.exercise != nil {
                        Button("Setup and photos", systemImage: "camera") { settingUp = true }
                    }
                    if workout.status != .completed && entry.orderedSets.contains(where: { $0.status == .planned }) {
                        // Swap for another exercise (James, 12 Dec), e.g. when the machine is taken.
                        Button("Swap exercise", systemImage: "arrow.triangle.2.circlepath") { swapping = true }
                    }
                    Button("Move up", systemImage: "arrow.up") { WorkoutEdit.move(entry, by: -1, context); LiveWorkout.update(workout) }
                        .disabled(!WorkoutEdit.canMove(entry, by: -1))
                    Button("Move down", systemImage: "arrow.down") { WorkoutEdit.move(entry, by: 1, context); LiveWorkout.update(workout) }
                        .disabled(!WorkoutEdit.canMove(entry, by: 1))
                    if let previous = WorkoutEdit.previousEntry(entry) {
                        Button("Superset with previous", systemImage: "link") { WorkoutEdit.supersetWithNext(previous, context); LiveWorkout.update(workout) }
                    }
                    if WorkoutEdit.canSupersetWithNext(entry) {
                        Button("Superset with next", systemImage: "link") { WorkoutEdit.supersetWithNext(entry, context); LiveWorkout.update(workout) }
                    }
                    if eachSide && workout.status != .completed {
                        // Timed after the first side's Log (James, 18 Dec), in a superset too.
                        Button(entry.sideRestS.map { "Rest between sides: " + Fmt.duration(Double($0)) } ?? "Rest between sides",
                               systemImage: "arrow.left.and.right") { pickingSideRest = true }
                    }
                    if grouped {
                        Button("Take out of superset", systemImage: "link.badge.minus") { WorkoutEdit.split(entry, context); LiveWorkout.update(workout) }
                        if entry !== entry.block?.orderedExercises.last {
                            // Rest between this exercise and the next in the same round (none unless set).
                            Button("Rest before next exercise", systemImage: "timer") { pickingRest = true }
                        }
                    }
                    Divider()
                    Button("Delete exercise", systemImage: "trash", role: .destructive) { WorkoutEdit.delete(entry, context); LiveWorkout.update(workout) }
                } label: { Image(systemName: "ellipsis.circle").font(.title3) }
                .accessibilityLabel("Exercise options")
            }
            .buttonStyle(.borderless)
            // An exercise done several ways: what it's being done with, tap to change (James, 19 Dec).
            if let options = entry.exercise?.options, options.count > 1 {
                let current = entry.equipment ?? GymStore.pickEquipment(for: entry)
                Menu {
                    ForEach(options, id: \.self) { o in
                        Button {
                            Session.setEquipment(o, entry: entry, context); LiveWorkout.update(workout)
                            last = entry.lastTime(excluding: workout)
                        } label: {
                            if o.label == current { Label(o.label, systemImage: "checkmark") } else { Text(o.label) }
                        }
                    }
                } label: {
                    // Name only, no icon (James, 20 Dec).
                    Text(current ?? "Pick equipment").font(.subheadline)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Color.accentColor.opacity(0.12), in: .capsule)
                }
                .accessibilityLabel("Equipment: \(current ?? "not picked")")
            } else if let only = entry.exercise?.options.first, !only.equipment.isEmpty {
                // Only one way: shown, not a menu (James, 20 Dec: Tricep Pushdown showed no equipment).
                Text(only.label).font(.subheadline).foregroundStyle(.secondary)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Color.secondary.opacity(0.1), in: .capsule)
            }
            // Claude's must-do for this exercise and its setup, as it starts (Claude, 20 Dec).
            // In the compact view his setup shows only for the exercise that's up next.
            let upNext = workout.nextSet?.workoutExercise === entry
            if compact, upNext, let x = entry.exercise {
                if let s = x.setup, !s.isEmpty { Label(s, systemImage: "slider.horizontal.3").font(.footnote).foregroundStyle(.secondary) }
                SetupPhotoStrip(exercise: x)
            }
            if !compact, let x = entry.exercise {
                if let n = x.nextTime, !n.isEmpty { Label(n, systemImage: "arrow.up.forward.circle").font(.footnote).foregroundStyle(.tint) }
                if let s = x.setup, !s.isEmpty { Label(s, systemImage: "slider.horizontal.3").font(.footnote).foregroundStyle(.secondary) }
                // Its setup's photo while it's the exercise up next (Claude, 20 Dec).
                if upNext { SetupPhotoStrip(exercise: x) }
                if x.setupName != nil, upNext { EquipmentPhotos(exercise: x, setupOnly: true, height: 70) }
                // What the stack number feels like at the handle or plate (James, 20 Dec: chest fly, leg press).
                if let felt = Self.feltLine(entry) { Label(felt, systemImage: "scalemass").font(.footnote).foregroundStyle(.secondary) }
            }
            if let summary, !summary.isEmpty {
                Text(summary).font(.subheadline.monospacedDigit()).lineLimit(2)
            }
            // Not in the compact view (James, 18 Dec).
            if !compact, !last.sets.isEmpty {
                Label("\(last.date.map { $0.formatted(Date.FormatStyle.dateTime.day().month().withYear(unlessThisYear: $0)) } ?? "Last time"): "
                      + last.sets.map(\.summary).joined(separator: ", "), systemImage: "clock.arrow.circlepath")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, warmUp ? 4 : 8).padding(.horizontal, 10)
        // No grey band any more, in either view (James, 18 Dec: the headers stand out enough).
        // Press and hold, then drag: it can go anywhere, in or out of a superset (James, 14, 15 and 17 Dec).
        .gesture(HoldAndDrag(entry: entry, whole: false, workout: workout, reorder: reorder, context: context))
        .task(id: entry.exerciseName) {
            if entry.equipment == nil, entry.exercise.map({ $0.options.count > 1 }) == true {
                entry.equipment = GymStore.pickEquipment(for: entry)
            }
            last = entry.lastTime(excluding: workout)
        }
        .sheet(item: $info) { ExerciseInfoSheet(entry: entry, part: $0) }
        .sheet(isPresented: $pickingRest) {
            DurationPickerSheet(title: "Rest before next exercise", seconds: entry.orderedSets.first { $0.kind == .working }?.restS ?? 0, maxSeconds: Limits.restS) {
                Session.setRest($0, entry: entry, ramps: false, context); LiveWorkout.update(workout)
            }
        }
        .sheet(isPresented: $settingUp) { if let x = entry.exercise { SetupSheet(exercise: x) } }
        .sheet(isPresented: $swapping) {
            NavigationStack { SwapExercisePicker(entry: entry, library: library) }
                .task { library = (try? GymStore(context).library()) ?? ExerciseLibrary() }
        }
        .sheet(isPresented: $pickingSideRest) {
            DurationPickerSheet(title: "Rest between sides", seconds: entry.sideRestS ?? 60, maxSeconds: Limits.restS) {
                Session.setSideRest($0, entry: entry, context); LiveWorkout.update(workout)
            }
        }
        .quietCell(warmUp)
    }
}

/// RIR and tags once an exercise's sets are all done.
struct ExerciseFeedback: View {
    let entry: WorkoutExercise
    @Environment(\.modelContext) private var context
    /// Once picked, only the chosen notes show; tap one to see the rest again (James, 16 Dec).
    @State private var tagsOpen = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Effort only means something for working sets, not a warm-up spin or mobility drill.
            if entry.orderedSets.contains(where: { $0.status == .completed && $0.kind == .working }) {
                if entry.logsEachSide {
                    RIRPicker(label: "RIR L", entry: entry, right: false)
                    RIRPicker(label: "RIR R", entry: entry, right: true)
                } else {
                    RIRPicker(label: "RIR", entry: entry, right: false)
                }
            }
            let chosen = Session.feedbackTags.filter { entry.feedbackTags.contains($0) }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                    Button { NotePrompt.ask(entry, context) } label: { Image(systemName: "pencil") }
                        .buttonStyle(.bordered).tint(entry.notes == nil ? Color.gray : Color.accentColor).font(.caption)
                        .accessibilityLabel(entry.notes == nil ? "Write a note" : "Edit the note")
                    if chosen.isEmpty || tagsOpen {
                        // As many as apply (James, 18 Dec): the list stays open until the tick.
                        ForEach(Session.feedbackTags, id: \.self) { tag in
                            let on = entry.feedbackTags.contains(tag)
                            Button(tag) {
                                tagsOpen = true
                                Session.toggle(tag: tag, entry, context)
                            }
                            .buttonStyle(.bordered).tint(on ? Color.accentColor : Color.gray).font(.caption)
                        }
                    } else {
                        ForEach(chosen, id: \.self) { tag in
                            Button(tag) { tagsOpen = true }
                                .buttonStyle(.bordered).tint(Color.accentColor).font(.caption)
                        }
                    }
                    // In the same row, so closing the notes doesn't move what's below (James, 18 Dec: the screen jumped).
                    if tagsOpen && !chosen.isEmpty {
                        Button("Done", systemImage: "checkmark") { tagsOpen = false }.font(.footnote.weight(.semibold))
                    }
                }
            }
            if entry.feedbackTags.contains("Pain") || entry.exercise?.painTracked == true { PainScale(entry: entry, onPanel: false) }
        }
        .buttonStyle(.borderless)
    }
}

struct RIRPicker: View {
    let label: String
    let entry: WorkoutExercise
    let right: Bool
    var tint: Color = .accentColor
    @Environment(\.modelContext) private var context
    /// Once picked, only the chosen RIR shows; tap it to choose again (James, 16 Dec).
    @State private var open = false

    var body: some View {
        let stored = (right ? entry.effortRPERight : entry.effortRPE).map { Int(10 - $0) }
        HStack {
            Text(label).font(.caption).frame(minWidth: 30, alignment: .leading)
            if let stored, !open {
                Button(stored == 4 ? "4+" : "\(stored)") { open = true }
                    .buttonStyle(.bordered).tint(tint)
            } else {
                ForEach(0...4, id: \.self) { rir in
                    let chosen = stored == rir
                    Button("\(rir)\(rir == 4 ? "+" : "")") {
                        Session.setEffort(rir: chosen ? nil : rir, right: right, entry, context)
                        open = false
                    }
                    .buttonStyle(.bordered).tint(chosen ? tint : Color.gray)
                }
            }
        }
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
    /// A cardio machine's level and cadence (Claude, 20 Dec).
    @State private var level = ""
    @State private var rpm = ""
    @State private var pickingRest = false
    @State private var pickingTime = false
    @State private var editingLogged = false
    /// On screen, for the bar's tap.
    @State private var seen = false
    @State private var countdown = Countdown.shared
    /// The number box being typed in, if any.
    @State private var editing: UUID?
    /// The later sets that follow a change here, picked when the typing starts: half-typed numbers must not
    /// pick up others on the way (the 10 in 105).
    @State private var following: Set<UUID> = []

    private var isCardio: Bool { self.set.workoutExercise?.exercise?.exerciseClass.region == .cardio }

    /// Each-side exercise the person chose to log side by side.
    private var bySide: Bool { self.set.workoutExercise?.logsEachSide == true && !timed }
    private var measurement: GymCore.Measurement { self.set.workoutExercise?.measurement ?? .repsWeight }
    /// Stretches have no weight box unless one was planned or logged.
    private var showsWeight: Bool {
        (measurement == .repsWeight && self.set.kind != .mobility) || self.set.targetWeightKg != nil || self.set.weightKg != nil
    }
    private var timed: Bool { self.set.isTimed }
    /// Ramps, warm-ups and stretches sit back from the working sets (James, 24 Dec): smaller, greyer numbers on a shorter, greyer cell.
    /// What you tap reaches past what's drawn, so it stays easy to hit.
    private var quiet: Bool { self.set.kind != .working }
    private var highlighted: Bool { isNext && active }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text(self.set.marker).font(.caption.bold()).foregroundStyle(.secondary).frame(width: 14)
                switch self.set.status {
                case .completed:
                    // Tap to correct the reps, weight or time; the timer and what's next stay as they are (James, 15 Dec).
                    Button { editingLogged = true } label: {
                        Text(self.set.summary).font(quiet ? .subheadline : .title3.weight(.semibold))
                            // The colour itself: the plain style is a faint version of the button's tint, hard to read.
                            .foregroundStyle(quiet ? AnyShapeStyle(Color.secondary) : AnyShapeStyle(.primary))
                    }
                    .popover(isPresented: $editingLogged) { LoggedSetEditor(set: self.set, workout: workout) }
                    Spacer()
                    toggle("checkmark.circle.fill", .green, label: "Logged, tap to undo") { Session.undo(self.set, in: workout, context) }
                case .skipped:
                    Text(Self.target(self.set)).font(quiet ? .subheadline : .body).strikethrough().foregroundStyle(.secondary)
                    Spacer()
                    toggle("forward.end.circle.fill", .orange, label: "Skipped, tap to undo") { Session.skip(self.set, false, context) }
                case .planned:
                    // A planned workout is edited right here before it starts (James, 15 Dec).
                    if active || workout.status == .planned {
                        if timed && self.set.isStretch {
                            // No timer on a stretch at all (James, 20 Dec): just how long to hold, then tick it off.
                            Text(Self.target(self.set, rir: false)).font(quiet ? .subheadline : .body).foregroundStyle(.secondary)
                        } else if timed {
                            // A proper time picker rather than typed seconds (James, 14 Dec).
                            Button { pickingTime = true } label: {
                                // Counts down here too while it runs (James, 15 Dec).
                                // Starts at the set's own length once the 3, 2, 1 is over, not 3 s above it (James, 16 Dec).
                                TimelineView(.periodic(from: .now, by: countdown.setID == self.set.uid ? 0.25 : 3600)) { _ in
                                    let live = countdown.setID == self.set.uid ? countdown.remaining() : nil
                                    Text(Fmt.duration((live ?? Double(seconds) ?? 0).rounded(.up)))
                                        .font(quiet ? .body.monospacedDigit().weight(.medium) : .title2.monospacedDigit().weight(.bold))
                                        .foregroundStyle(live != nil ? Color.orange : quiet && !highlighted ? Color.secondary : Color.primary)
                                        .frame(minWidth: quiet ? 66 : 80, minHeight: quiet ? 32 : 40)
                                        .background(Color(.tertiarySystemFill), in: .rect(cornerRadius: 8))
                                }
                            }
                            .foregroundStyle(.primary)
                            .popover(isPresented: $pickingTime) {
                                DurationPickerSheet(title: "Time", seconds: Int(Double(seconds) ?? 0), maxSeconds: Limits.durationS) {
                                    following = laterTwins
                                    seconds = String($0)
                                    keep()
                                    shareChange()
                                }
                            }
                            // A loaded hold (isometric leg extension) shows its weight, as the Watch does.
                            if showsWeight { NumberEntry(unit: "kg", text: $weight, decimals: true, editing: $editing, label: self.set.perHand ? "kg\nper hand" : nil) }
                        } else if bySide {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text("L").font(.caption.bold()).foregroundStyle(.secondary)
                                    NumberEntry(unit: "reps", text: $reps, decimals: false, editing: $editing)
                                    if showsWeight { NumberEntry(unit: "kg", text: $weight, decimals: true, editing: $editing, label: self.set.perHand ? "kg\nper hand" : nil) }
                                }
                                HStack(spacing: 6) {
                                    Text("R").font(.caption.bold()).foregroundStyle(.secondary)
                                    NumberEntry(unit: "reps", text: $repsRight, decimals: false, editing: $editing)
                                    if showsWeight { NumberEntry(unit: "kg", text: $weightRight, decimals: true, editing: $editing) }
                                }
                            }
                        } else {
                            NumberEntry(unit: "reps", text: $reps, decimals: false, editing: $editing)
                            if showsWeight { NumberEntry(unit: "kg", text: $weight, decimals: true, editing: $editing, label: self.set.perHand ? "kg\nper hand" : nil) }
                        }
                        Spacer(minLength: 4)
                        // Timer, Skip and Log together at the right edge, evenly spaced (James, 15 Dec).
                        if active { HStack(spacing: 10) {
                            if self.set.hasCountdown, let total = Double(seconds) ?? self.set.targetDurationS, total > 0 {
                                // Counts down (after 3, 2, 1) and logs itself at zero.
                                toggle("stopwatch.fill", .orange, label: "Start countdown") {
                                    hideKeyboard()
                                    keep()
                                    Countdown.shared.start(self.set, seconds: total, in: workout, context)
                                }
                            }
                            toggle("forward.end.circle", .secondary, label: "Skip") { Session.skip(self.set, true, context) }
                            toggle("checkmark.circle", .accentColor, label: "Log") { log() }
                        } }
                    } else {
                        Text(Self.target(self.set))
                    }
                }
            }
            // Level and cadence on a bike or rower (Claude, 20 Dec), prefilled from the plan's targets: on a line of
            // their own under the time, so the row fits the card beside the timer, Skip and Log (James, 20 Dec).
            if self.set.status == .planned, active || workout.status == .planned, timed, !self.set.isStretch, isCardio {
                HStack(spacing: 8) {
                    NumberEntry(unit: "level", text: $level, decimals: true, editing: $editing)
                    if self.set.isRide {
                        // The cadence to aim for; what he rode at is noted on full screen, or on the logged section.
                        CadenceTargetMenu(set: self.set).font(.subheadline.weight(.semibold))
                    } else {
                        NumberEntry(unit: "rpm", text: $rpm, decimals: false, editing: $editing)
                    }
                }
                .padding(.leading, 22)
            }
            // Only what the boxes don't already show: a rep range, the RIR, or a target you've moved away from.
            // The rest after it sits on the same line (James, 24 Dec).
            if self.set.status == .planned {
                let extra = workout.status != .completed ? extraTarget : nil
                if extra != nil || rest > 0 {
                    HStack(spacing: 8) {
                        if let extra { Text(extra).font(.caption2).foregroundStyle(.secondary).lineLimit(2) }
                        if rest > 0 { restButton }
                    }
                    .padding(.leading, 22)
                }
            }
            // More than the equipment has (James, 18 Dec: 35 kg logged on a dumbbell exercise; they stop at 15).
            if let entry = self.set.workoutExercise, let note = entry.overloadNote(
                self.set.status == .planned ? Double(weight.replacingOccurrences(of: ",", with: ".")) ?? self.set.targetWeightKg : self.set.weightKg) {
                Label(note, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption.weight(.semibold)).foregroundStyle(.orange).padding(.leading, 22)
            }
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 6).padding(.vertical, quiet ? 2 : 6)
        .background(highlighted ? Color.accentColor.opacity(0.12) : .clear, in: .rect(cornerRadius: 8))
        .environment(\.quietNumbers, quiet ? (highlighted ? .small : .smallAndGrey) : .normal)
        .onAppear(perform: prefill)
        // Whether the set that's up next is on screen, for the bar's tap.
        .onScrollVisibilityChange(threshold: 0.6) { seen = $0; if isNext { NextRow.visible = $0 } }
        .onChange(of: isNext, initial: true) { _, now in if now { NextRow.visible = seen } }
        // A weight chosen in the "Check the plan" banner shows here too, or Log would record the old one.
        .onChange(of: self.set.targetWeightKg) { if self.set.status == .planned { prefill() } }
        // Only what's typed here is kept: writing back a number that came from another row undid that row's change.
        .onChange(of: [reps, weight, seconds, repsRight, weightRight]) { _, _ in if editing != nil { keep() } }
        .onChange(of: editing) { _, box in
            if box != nil { following = laterTwins } else { keep(); prefill(); shareChange() }
        }
        .onChange(of: self.set.statusRaw) { editing = nil }
        // Another set's change reached this one (change one, change all): show it, unless it's being typed in.
        .onChange(of: [self.set.reps.map(Double.init), self.set.weightKg, self.set.durationS, self.set.resistanceLevel]) { _, _ in
            prefill()
        }
        // Outermost: further in, the list drew the plain cell instead.
        .quietCell(quiet)
    }

    /// Rest after this set, so the plan's pacing is visible at a glance.
    /// Tap to change: every working set of the exercise together, or every ramp together (James, 14 Dec).
    private var restButton: some View {
        Button { pickingRest = true } label: {
            // Icon right beside its time (James, 15 Dec: they sat far apart as a Label).
            // A tinted capsule, easier to spot and to tap (James, 17 Dec: more prominent).
            HStack(spacing: 4) {
                Image(systemName: "timer")
                Text(Fmt.duration(Double(rest)) + " rest").monospacedDigit()
            }
            .font(quiet ? .caption : .subheadline.weight(.semibold)).foregroundStyle(quiet ? Color.secondary : Color.indigo)
            .padding(.horizontal, quiet ? 8 : 10).padding(.vertical, quiet ? 2 : 4)
            .background(quiet ? Color.secondary.opacity(0.1) : Color.indigo.opacity(0.14), in: .capsule)
        }
        // A small picker beside what it changes, not a sheet from the bottom (James, 15 Dec).
        .popover(isPresented: $pickingRest) {
            DurationPickerSheet(title: self.set.kind == .working ? "Rest after working sets" : "Rest after ramp sets", seconds: rest, maxSeconds: Limits.restS) { sec in
                if let entry = self.set.workoutExercise {
                    Session.setRest(sec, entry: entry, ramps: self.set.kind != .working, context)
                    LiveWorkout.update(workout)
                }
            }
        }
    }

    /// What's typed is kept on the planned set, so the floating bar's Log (and the Watch, and the Live
    /// Activity) log it too.
    private func keep() {
        guard self.set.status == .planned else { return }
        func number(_ s: String) -> Double? { Double(s.replacingOccurrences(of: ",", with: ".")) }
        let s = self.set
        // Change one, change all (James, 15 Dec): later sets of this exercise still set up exactly as this one was
        // follow the change.
        let later = (s.workoutExercise?.orderedSets ?? []).filter { $0.status == .planned && following.contains($0.uid) }
        // Only real changes: writing the target back on every appear would redraw the list for nothing.
        if let r = Int(reps), r != (s.reps ?? s.targetRepsTop) {
            for t in later where (t.reps ?? t.targetRepsTop) == (s.reps ?? s.targetRepsTop) { t.reps = r }
            s.reps = r
        }
        if let kg = number(weight), kg != (s.weightKg ?? s.targetWeightKg) {
            for t in later where (t.weightKg ?? t.targetWeightKg) == (s.weightKg ?? s.targetWeightKg) { t.weightKg = kg }
            s.weightKg = kg
        }
        if s.isRide {
            if let l = number(level), l != s.nowLevel { Session.changeRide(s, level: l, context) }
        } else if isCardio {
            if let l = number(level), l != s.resistanceLevel { s.resistanceLevel = l }
            if let r = number(rpm), r != s.cadenceRpm { s.cadenceRpm = r }
        }
        if let sec = number(seconds), sec != (s.durationS ?? s.targetDurationS) {
            for t in later where (t.durationS ?? t.targetDurationS) == (s.durationS ?? s.targetDurationS) { t.durationS = sec }
            s.durationS = sec
        }
        if bySide {
            if let r = Int(repsRight), r != (s.repsRight ?? s.reps ?? s.targetRepsTop) { s.repsRight = r }
            if let kg = number(weightRight), kg != (s.weightKgRight ?? s.weightKg ?? s.targetWeightKg) { s.weightKgRight = kg }
        }
    }

    /// The Watch and Lock Screen show a changed set's new numbers too.
    private func shareChange() {
        if active, self.set.status == .planned { LiveWorkout.update(workout) }
    }

    /// Planned sets after this one in its exercise, of the same kind, set up the same (reps, weight, time).
    private var laterTwins: Set<UUID> {
        let s = self.set
        guard let sets = s.workoutExercise?.orderedSets, let i = sets.firstIndex(where: { $0 === s }) else { return [] }
        return Set(sets[(i + 1)...].filter { t in
            t.status == .planned && t.kind == s.kind
                && (t.reps ?? t.targetRepsTop) == (s.reps ?? s.targetRepsTop)
                && (t.weightKg ?? t.targetWeightKg) == (s.weightKg ?? s.targetWeightKg)
                && (t.durationS ?? t.targetDurationS) == (s.durationS ?? s.targetDurationS)
        }.map(\.uid))
    }

    private func toggle(_ symbol: String, _ colour: Color, label: String, action: @escaping () -> Void) -> some View {
        Button {
            // Edits are allowed while paused, logging isn't: say so rather than ignore the tap (James, 16 Dec).
            if workout.pausedAt != nil { PauseNudge.shared.nudge() } else { action() }
        } label: {
            Image(systemName: symbol).font(.system(size: quiet ? 22 : 30)).foregroundStyle(colour)
                .frame(minWidth: 44, minHeight: quiet ? 34 : 44)
                .contentShape(.rect.inset(by: quiet ? -5 : 0))   // a ramp's row is shorter, the tap area isn't
        }
            .disabled(!active)
            .accessibilityLabel(label)
    }

    /// Starts from what was already entered, else the plan's target (lowest reps of the range).
    private func prefill() {
        guard editing == nil else { return }   // never over a number being typed
        reps = (self.set.reps ?? self.set.targetRepsTop).map(String.init) ?? ""
        weight = (self.set.weightKg ?? self.set.targetWeightKg).map { $0 == $0.rounded() ? String(Int($0)) : String($0) } ?? ""
        seconds = (self.set.durationS ?? self.set.targetDurationS).map { String(Int($0)) } ?? ""
        repsRight = (self.set.repsRight ?? self.set.reps ?? self.set.targetRepsTop).map(String.init) ?? ""
        level = (self.set.resistanceLevel ?? self.set.targetLevel).map { PlanParser.format($0) } ?? ""
        rpm = (self.set.cadenceRpm ?? self.set.targetCadenceRpm).map { String(Int($0.rounded())) } ?? ""
        weightRight = (self.set.weightKgRight ?? self.set.weightKg ?? self.set.targetWeightKg)
            .map { $0 == $0.rounded() ? String(Int($0)) : String($0) } ?? ""
    }

    private func log() {
        func number(_ s: String) -> Double? { Double(s.replacingOccurrences(of: ",", with: ".")) }
        // A box still focused and empty keeps the value it had.
        let r = Int(reps) ?? self.set.reps ?? self.set.targetRepsTop
        let kg = number(weight) ?? self.set.weightKg ?? self.set.targetWeightKg
        let sec = number(seconds) ?? self.set.durationS ?? self.set.targetDurationS
        let rRight = bySide ? Int(repsRight) ?? self.set.repsRight ?? r : nil
        let kgRight = bySide && showsWeight ? number(weightRight) ?? self.set.weightKgRight ?? kg : nil
        hideKeyboard()
        keep()   // level and rpm typed in go with it
        if workout.nextSet === self.set {
            if Session.firstSide(self.set, in: workout, context) { return }
        }
        Session.log(self.set, reps: timed ? nil : r, weightKg: !showsWeight ? nil : kg,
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
        // Which side its Start (or Log) is for, once the first is done.
        if active, s.firstSideAt != nil { parts.append("side 2") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// What a set is to be done at: the plan's numbers, or what they've been changed to (James, 24 Dec: the floating bar
    /// kept the planned reps). The bar, Watch, Lock Screen and AirPods voice all say this.
    static func target(_ s: WorkoutSet, rir: Bool = true, hand: Bool = true, cadence: Bool = true) -> String {
        var parts: [String] = []
        if let now = s.reps, now != s.targetRepsTop { parts.append("\(now) reps") }
        else if let lo = s.targetRepsMin { parts.append(lo == (s.targetRepsMax ?? lo) ? "\(lo) reps" : "\(lo)-\(s.targetRepsMax!) reps") }
        if let kg = s.weightKg ?? s.targetWeightKg { parts.append(Fmt.kg(kg) + (s.perHand && hand ? " per hand" : "")) }
        // A stretch is a hold, not a timer (James, 20 Dec): "Hold 30 s", not a clock.
        if let d = s.isTimed ? s.durationS ?? s.targetDurationS : s.targetDurationS { parts.append(s.isStretch ? "Hold \(Int(d.rounded())) s" : Fmt.duration(d)) }
        if let l = s.nowLevel { parts.append("level " + PlanParser.format(l)) }
        if cadence, let c = s.cadenceTarget { parts.append(c) }
        if rir, let r = s.targetRIR { parts.append("RIR \(r)") }
        return parts.isEmpty ? s.summary : parts.joined(separator: " · ")
    }
}

/// How a row's number boxes look: a ramp or warm-up set's are smaller, and grey until it's the set up next.
enum QuietNumbers { case normal, small, smallAndGrey }

extension EnvironmentValues {
    @Entry var quietNumbers = QuietNumbers.normal
}

/// A ramp or warm-up's cell: the card's own colour, part way to the page behind it, so it recedes in light and dark mode.
struct QuietCell: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        // Less in dark mode: the page is black there, and nearer to it the cell looked like a gap in the card.
        Color(.secondarySystemGroupedBackground).overlay(Color(.systemGroupedBackground).opacity(scheme == .dark ? 0.35 : 0.7))
    }
}

extension Color {
    /// The page behind a workout's cards. In light mode a little darker than the system's, whose grey is so close to
    /// white that the grey cells vanished into it (James, 24 Dec).
    static let workoutPage = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark ? .systemGroupedBackground : UIColor(red: 0.906, green: 0.906, blue: 0.925, alpha: 1)
    })
}

extension View {
    /// Puts a list with grey cells on the workout page's colour.
    func workoutPage() -> some View {
        scrollContentBackground(.hidden).background(Color.workoutPage.ignoresSafeArea())
    }

    /// A shorter, greyer list cell, for ramps and warm-ups. Put it last on a row: further in, the list ignores it.
    func quietCell(_ on: Bool = true) -> some View {
        listRowBackground(on ? QuietCell() : nil).listRowInsets(.vertical, on ? 4 : nil)
    }
}

/// A small number box. Tapping it starts a fresh number (the old one shows faintly until you type), so there's
/// nothing to delete first; leaving it empty keeps the old value. Number pad for whole numbers. Tapping away
/// puts the keyboard away and keeps the number (KeyboardDismisser). Capped at a sensible most (James, 16 Dec).
struct NumberEntry: View {
    let unit: String
    @Binding var text: String
    let decimals: Bool
    /// Set to this box while it's being typed in, for a row that needs to know.
    var editing: Binding<UUID?>? = nil
    /// Shown instead of the unit, e.g. "kg per hand".
    var label: String? = nil
    @State private var id = UUID()
    @FocusState private var focused: Bool
    @State private var before = ""
    @Environment(\.quietNumbers) private var quiet

    private var most: Double {
        switch unit {
        case "reps": Double(Limits.reps)
        case "kg": Limits.weightKg
        case "s": Double(Limits.durationS)
        default: 9999
        }
    }

    /// Wider for a long number: 102.5 showed as "10…".
    private var width: CGFloat {
        let long = max(text.count, before.count) > 4
        return quiet == .normal ? (long ? 84 : 66) : (long ? 66 : 56)
    }

    var body: some View {
        HStack(spacing: 2) {
            TextField(before.isEmpty ? unit : before, text: $text)
                .keyboardType(decimals ? .decimalPad : .numberPad)
                .multilineTextAlignment(.center).frame(width: width)
                // Big enough to read from a bench a couple of metres away (James, 14 Dec).
                .font(quiet == .normal ? .title2.monospacedDigit().weight(.bold) : .body.monospacedDigit().weight(.medium))
                .foregroundStyle(quiet == .smallAndGrey && !focused ? .secondary : .primary)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onChange(of: focused) { _, isFocused in
                    if isFocused { before = text; text = "" }
                    else if text.isEmpty { text = before }
                    if isFocused { editing?.wrappedValue = id }
                    else if editing?.wrappedValue == id { editing?.wrappedValue = nil }
                }
                .onChange(of: text) { _, new in
                    if let n = Double(new.replacingOccurrences(of: ",", with: ".")), n > most {
                        text = most == most.rounded() ? String(Int(most)) : String(most)
                        UINotificationFeedbackGenerator().notificationOccurred(.warning)
                    }
                }
            // Never squeezed out: a timed, weighted row lost its "kg" (James, 15 Dec).
            Text(label ?? unit).font(.caption2).foregroundStyle(.secondary).fixedSize().layoutPriority(1)
        }
    }
}

@MainActor func hideKeyboard() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
}

/// Minutes and seconds on wheels (m : ss), for rests and timed sets.
struct DurationWheels: View {
    @Binding var seconds: Int
    var step = 5
    var maxSeconds = Limits.durationS

    var body: some View {
        HStack(spacing: 0) {
            Picker("Minutes", selection: Binding(get: { seconds / 60 }, set: { seconds = min(maxSeconds, $0 * 60 + seconds % 60) })) {
                ForEach(0...(maxSeconds / 60), id: \.self) { Text("\($0)").tag($0) }
            }
            .pickerStyle(.wheel)
            Text(":").font(.title2.bold())
            Picker("Seconds", selection: Binding(get: { seconds % 60 / step * step }, set: { seconds = min(maxSeconds, seconds / 60 * 60 + $0) })) {
                ForEach(Array(stride(from: 0, to: 60, by: step)), id: \.self) { Text(String(format: "%02d", $0)).tag($0) }
            }
            .pickerStyle(.wheel)
        }
        .font(.title2.monospacedDigit())
        .frame(height: 120)
    }
}

/// Minutes and seconds on wheels, for rests and timed sets (James, 14 Dec). No Done or Cancel: whatever the
/// wheels show is kept when the popover closes, by tapping away (James, 16 Dec).
struct DurationPickerSheet: View {
    let title: String
    let done: (Int) -> Void
    let maxSeconds: Int
    private let initial: Int
    @State private var seconds: Int

    init(title: String, seconds: Int, maxSeconds: Int = Limits.durationS, done: @escaping (Int) -> Void) {
        self.title = title
        self.done = done
        self.maxSeconds = maxSeconds
        let snapped = min(maxSeconds, seconds / 5 * 5)
        initial = snapped
        _seconds = State(initialValue: snapped)
    }

    var body: some View {
        // Just the wheels: no header, little padding (James, 17 Dec).
        DurationWheels(seconds: $seconds, maxSeconds: maxSeconds)
            .accessibilityLabel(title)
        .padding(.horizontal, 8).padding(.vertical, 4)
        .frame(width: 220)
        .presentationCompactAdaptation(.popover)
        .presentationDetents([.height(220)])   // when shown as a sheet (from a menu)
        .onDisappear { if seconds != initial { done(seconds) } }
    }
}

extension WorkoutSet {
    /// What it was logged at, or will be if nothing more is changed; nil if skipped.
    var shape: SetShape? {
        guard status != .skipped else { return nil }
        let sides = workoutExercise?.logsEachSide == true || repsRight != nil || weightKgRight != nil
        return SetShape(kind: kind, reps: isTimed ? nil : nowReps(right: false), weightKg: nowKg(right: false),
                        durationS: isTimed ? nowSeconds : nil,
                        repsRight: sides && !isTimed ? nowReps(right: true) : nil, weightKgRight: sides && !isTimed ? nowKg(right: true) : nil)
    }

    /// The sets of its exercise after it that are identical to it, logged or still to do.
    var laterTwins: [WorkoutSet] {
        guard let sets = workoutExercise?.orderedSets, let i = sets.firstIndex(where: { $0 === self }), let shape else { return [] }
        return SetShape.laterTwins(of: shape, after: i, in: sets.map(\.shape)).map { sets[$0] }
    }

    /// Takes on a corrected set's reps, weight and time.
    func follow(_ s: WorkoutSet) {
        if s.isTimed { durationS = s.durationS } else { reps = s.reps }
        if let kg = s.weightKg {
            weightKg = kg
            if status == .planned { targetWeightKg = kg }   // the bar and the Lock Screen show the target
        }
        if s.repsRight != nil { repsRight = s.repsRight }
        if s.weightKgRight != nil { weightKgRight = s.weightKgRight }
    }
}

/// Corrects a logged set's reps, weight or time, and the identical sets after it: when it was logged, the rest and what's next stay.
/// Kept when the popover closes by tapping away; a timed set gets the time wheels (James, 16 Dec).
struct LoggedSetEditor: View {
    let set: WorkoutSet
    let workout: Workout
    @Environment(\.modelContext) private var context
    @State private var reps = ""
    @State private var weight = ""
    @State private var repsRight = ""
    @State private var weightRight = ""
    @State private var seconds = 0
    /// A cardio machine set's level, cadence and distance (Claude, 20 Dec).
    @State private var level = ""
    @State private var rpm = ""
    @State private var km = ""

    /// Logged left and right separately: both can be corrected (James, 17 Dec).
    private var bySide: Bool { !self.set.isTimed && (self.set.repsRight != nil || self.set.weightKgRight != nil) }
    private var showsWeight: Bool { self.set.weightKg != nil || self.set.targetWeightKg != nil || !self.set.isTimed }
    private var cardio: Bool { self.set.isTimed && self.set.workoutExercise?.exercise?.exerciseClass.region == .cardio }

    var body: some View {
        VStack(spacing: 12) {
            Text(set.workoutExercise?.exerciseName ?? "Set").font(.headline)
            if set.isTimed {
                DurationWheels(seconds: $seconds, step: 1)
            }
            if cardio {
                HStack(spacing: 8) {
                    NumberEntry(unit: "level", text: $level, decimals: true)
                    NumberEntry(unit: "rpm", text: $rpm, decimals: false)
                    NumberEntry(unit: "km", text: $km, decimals: true)
                }
            }
            HStack(spacing: 8) {
                if bySide { Text("L").font(.caption.bold()).foregroundStyle(.secondary) }
                if !set.isTimed {
                    NumberEntry(unit: "reps", text: $reps, decimals: false)
                }
                if showsWeight { NumberEntry(unit: "kg", text: $weight, decimals: true) }
            }
            if bySide {
                HStack(spacing: 8) {
                    Text("R").font(.caption.bold()).foregroundStyle(.secondary)
                    NumberEntry(unit: "reps", text: $repsRight, decimals: false)
                    if showsWeight { NumberEntry(unit: "kg", text: $weightRight, decimals: true) }
                }
            }
        }
        .padding(16)
        .frame(width: 280)
        .presentationCompactAdaptation(.popover)
        // The workout screen's own Done shows above the keyboard here too.
        .onAppear {
            reps = set.reps.map(String.init) ?? ""
            weight = Self.text(set.weightKg)
            repsRight = (set.repsRight ?? set.reps).map(String.init) ?? ""
            weightRight = Self.text(set.weightKgRight ?? set.weightKg)
            seconds = Int(set.durationS ?? 0)
            level = Self.text(set.resistanceLevel)
            rpm = set.cadenceRpm.map { String(Int($0.rounded())) } ?? ""
            km = set.distanceM.map { Self.text(($0 / 10).rounded() / 100) } ?? ""
        }
        .onDisappear(perform: save)
    }

    private static func text(_ kg: Double?) -> String { kg.map { $0 == $0.rounded() ? String(Int($0)) : String($0) } ?? "" }

    private func save() {
        var changed = false
        // The sets after it that were the same as this one, logged or not, follow it (James, 24 Dec).
        let twins = set.laterTwins
        if let r = Int(reps), r != set.reps { set.reps = r; changed = true }
        func number(_ s: String) -> Double? { Double(s.replacingOccurrences(of: ",", with: ".")) }
        // The right side first: where it was left to follow the left's weight, it keeps what it was logged at.
        if bySide {
            if let r = Int(repsRight), r != set.repsRight { set.repsRight = r; changed = true }
            if let kg = number(weightRight), kg != set.weightKgRight { set.weightKgRight = kg; changed = true }
        }
        if let kg = number(weight), kg != set.weightKg { set.weightKg = kg; changed = true }
        // A set logged at 44.6 s shows 44 on the wheels: only a real change counts.
        if set.isTimed, seconds > 0, seconds != Int(set.durationS ?? 0) { set.durationS = Double(seconds); changed = true }
        if changed { for t in twins { t.follow(set) } }
        if cardio {
            let l = number(level), r = number(rpm), d = number(km).map { $0 * 1000 }
            // Corrected by hand: the changes noted while riding no longer add up to it.
            if l != set.resistanceLevel { set.resistanceLevel = l; set.rideRaw = nil; changed = true }
            if r != set.cadenceRpm { set.cadenceRpm = r; set.rideRaw = nil; changed = true }
            if d != set.distanceM { set.distanceM = d; changed = true }
        }
        guard changed else { return }
        try? context.save()
        LiveWorkout.update(workout)
    }
}

/// Timeline order: every set in the order it's done, each run of one exercise under its header (a repeat of an
/// exercise in a superset gets just its name), so a superset reads A, B, A, B (James, 15 and 17 Dec). In the
/// compact view each run folds to its header with those sets summed up, a superset's in one card (James, 17 Dec).
struct TimelineRows: View {
    let workout: Workout
    let next: WorkoutSet?
    let active: Bool
    let rests: [UUID: Int]
    var compact = false

    struct Chunk: Identifiable {
        var id: UUID
        var entry: WorkoutExercise
        var sets: [WorkoutSet]
        var first: Bool
        var last = true
    }

    struct Card: Identifiable {
        var id: UUID
        var chunks: [Chunk]
    }

    var body: some View {
        ForEach(Self.cards(Self.chunks(workout.executionOrder), compact: compact)) { card in
            Section {
                ForEach(card.chunks) { c in
                    TimelineChunk(chunk: c, workout: workout, next: next, active: active, rests: rests, compact: compact)
                }
            } header: {
                if compact, let block = card.chunks.first?.entry.block {
                    if block.kindRaw != BlockType.single.rawValue {
                        Text(block.heading)
                    } else if card.chunks.count > 1 {
                        Text("Warm-up")
                    }
                }
            }
        }
    }

    static func chunks(_ sets: [WorkoutSet]) -> [Chunk] {
        var out: [Chunk] = []
        var seen: [ObjectIdentifier: Int] = [:]
        for s in sets {
            guard let e = s.workoutExercise else { continue }
            if let last = out.last, last.entry === e { out[out.count - 1].sets.append(s); continue }
            let before = seen.updateValue(out.count, forKey: ObjectIdentifier(e))
            if let before { out[before].last = false }
            out.append(Chunk(id: s.uid, entry: e, sets: [s], first: before == nil))
        }
        return out
    }

    /// A card for each run; in the compact view one for each block, and one for the warm-ups in a row.
    static func cards(_ chunks: [Chunk], compact: Bool) -> [Card] {
        var out: [Card] = []
        for c in chunks {
            if compact, let before = out.last?.chunks.last,
               before.entry.block === c.entry.block || WorkoutEdit.isWarmUp(before.entry) && WorkoutEdit.isWarmUp(c.entry) {
                out[out.count - 1].chunks.append(c)
            } else {
                out.append(Card(id: c.id, chunks: [c]))
            }
        }
        return out
    }
}

/// A warm-up folded in the compact view: icon, name and its sets on one short line (James, 18 Dec).
struct WarmUpLine: View {
    let entry: WorkoutExercise
    let summary: String

    var body: some View {
        HStack(spacing: 10) {
            ExerciseIcon(exercise: entry.exercise, name: entry.exerciseName, box: 22)
            Text(entry.exerciseName).font(.subheadline.weight(.semibold)).foregroundStyle(.tint).lineLimit(1)
            Spacer(minLength: 6)
            Text(summary).font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(.horizontal, 10)
        .accessibilityElement(children: .combine)
        .quietCell()
    }
}

/// One exercise's sets done in a row, in timeline order.
private struct TimelineChunk: View {
    let chunk: TimelineRows.Chunk
    let workout: Workout
    let next: WorkoutSet?
    let active: Bool
    let rests: [UUID: Int]
    let compact: Bool
    @State private var opened = false

    var body: some View {
        // As in the compact view, the one you're on stays open.
        let current = chunk.sets.contains { $0 === next } && !WorkoutEdit.isWarmUp(chunk.entry)
        if compact && !opened && !current {
            Group {
                if chunk.first && WorkoutEdit.isWarmUp(chunk.entry) {
                    WarmUpLine(entry: chunk.entry, summary: ExerciseRows.summary(chunk.sets))
                } else {
                    header(ExerciseRows.summary(chunk.sets))
                }
            }
            .contentShape(.rect)
            .onTapGesture { withAnimation(.smooth(duration: 0.25)) { opened = true } }
        } else {
            header(nil)
                .contentShape(.rect)
                .onTapGesture { if compact && !current { withAnimation(.smooth(duration: 0.25)) { opened = false } } }
            ForEach(chunk.sets) { set in
                SetRow(set: set, workout: workout, isNext: set === next, active: active, rest: rests[set.uid] ?? set.restSeconds)
                    .id(set.uid)
            }
            // RIR and quick notes, as in the plan's order.
            if chunk.last, active, chunk.entry.orderedSets.allSatisfy({ $0.status != .planned }),
               chunk.entry.orderedSets.contains(where: { $0.status == .completed }) {
                ExerciseFeedback(entry: chunk.entry).quietCell(WorkoutEdit.isWarmUp(chunk.entry))
            }
            if compact && opened {
                Button("Show less", systemImage: "chevron.up") { withAnimation(.smooth(duration: 0.25)) { opened = false } }
                    .font(.footnote).foregroundStyle(.secondary).quietCell(WorkoutEdit.isWarmUp(chunk.entry))
            }
        }
    }

    @ViewBuilder private func header(_ summary: String?) -> some View {
        if chunk.first {
            ExerciseHeader(entry: chunk.entry, workout: workout, summary: summary)
        } else {
            HStack(alignment: .firstTextBaseline) {
                Label(chunk.entry.exerciseName, systemImage: "arrow.turn.down.right").font(.headline).foregroundStyle(.tint)
                Spacer()
                // Small, as the warm-ups' times (James, 18 Dec).
                if let summary { Text(summary).font(.footnote.monospacedDigit()).foregroundStyle(.secondary) }
            }
        }
    }
}


/// Pain 0-10 for an exercise tagged Pain (Claude, 20 Dec). Over 3 is past the physio's 2-3/10 limit, so it shows orange.
struct PainScale: View {
    let entry: WorkoutExercise
    var onPanel: Bool
    var nextDay = false
    @Environment(\.modelContext) private var context

    var body: some View {
        let value = nextDay ? entry.painNextDay : entry.painScore
        VStack(alignment: .leading, spacing: 4) {
            Text(nextDay ? "Pain this morning" : "Pain now, 0-10").font(.caption.weight(.semibold))
                .foregroundStyle(onPanel ? Color.white.opacity(0.9) : Color.secondary)
            HStack(spacing: 3) {
                ForEach(0...10, id: \.self) { n in
                    let on = value == n
                    Button {
                        if nextDay { entry.painNextDay = on ? nil : n } else { entry.painScore = on ? nil : n }
                        try? context.save()
                        Exporter.shared.schedule()
                    } label: {
                        Text("\(n)").font(.caption.monospacedDigit().weight(.semibold)).frame(maxWidth: .infinity, minHeight: 28)
                            // On the green panel every digit is white (orange was hard to read there, 20 Dec); the warning below says
                            // when a score is over the limit.
                            .foregroundStyle(on ? (onPanel ? (n > PainLog.limit ? Color.orange : Color.green) : .white)
                                             : (onPanel ? .white : (n > PainLog.limit ? Color.orange : .primary)))
                            .background(on ? (onPanel ? Color.white : (n > PainLog.limit ? Color.orange : Color.accentColor))
                                        : (onPanel ? Color.white.opacity(0.2) : Color.secondary.opacity(0.12)), in: .rect(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Pain \(n) out of 10")
                }
            }
            if let value, value > PainLog.limit {
                Label("Over the physio's 2-3/10 limit", systemImage: "exclamationmark.triangle.fill").font(.caption)
                    .foregroundStyle(onPanel ? Color.white : Color.orange)
            }
        }
    }
}
