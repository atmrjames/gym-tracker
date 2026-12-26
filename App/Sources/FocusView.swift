import SwiftData
import SwiftUI
import GymCore
import GymStore

/// The floating bar full screen (James, 14 and 17 Dec): the set you're on in the biggest type, the rest counting
/// down, what's after it, and the workout's time and heart rate large enough to read from the floor. It grows out
/// of the bar and shrinks back into it; swipe down or tap the handle to leave, at any point in the workout.
struct FocusView: View {
    let workout: Workout
    /// The floating bar's place on screen, its margins included.
    let bar: CGRect
    /// The bar itself, which this fades out of and back into.
    let small: AnyView
    let endReminder: String
    let close: () -> Void
    let end: () -> Void
    @Environment(\.modelContext) private var context
    @State private var countdown = Countdown.shared
    @State private var open = false
    /// What's on the full screen; the bar's own contents until then.
    @State private var shown = false
    /// The bar drawn over the start and end of the change.
    @State private var barShown = true
    @State private var landed = false
    /// Rest after each set, worked out once per set.
    @State private var rests: [UUID: Int] = [:]
    @State private var pull: CGFloat = 0
    /// The now playing page, to the left of the set: swipe right for it, left to come back (James, 26 Dec).
    @State private var music = false
    /// How far the finger has moved the pages across.
    @State private var slide: CGFloat = 0
    /// Which way this drag goes, settled as it starts: down to leave, or across to the other page.
    @State private var across: Bool?
    @State private var confirmEnd = false
    /// The RIR being asked for and the finish time, as the bar has them.
    @State private var state = BarState.shared

    /// The ⓘ sheet and Swap for the exercise on screen (James, 18 Dec).
    @State private var infoEntry: WorkoutExercise?
    @State private var swapEntry: WorkoutExercise?
    @State private var showingHeart = false
    @State private var library = ExerciseLibrary()

    private var asking: WorkoutExercise? { state.asking(workout) }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { t in
            GeometryReader { geo in
                let screen = geo.frame(in: .global)
                let full = CGRect(x: 0, y: 0, width: screen.width, height: screen.height)
                let from = bar.width > 0 ? bar.insetBy(dx: 16, dy: 2).offsetBy(dx: -screen.minX, dy: -screen.minY)
                    : CGRect(x: 16, y: full.height - 140, width: full.width - 32, height: 110)
                // Pulled down, it follows the finger a little way back towards the bar.
                let p = min(1, max(0, pull / 600))
                let rect = open ? CGRect(x: 16 * p, y: pull, width: full.width - 32 * p, height: full.height - pull) : from
                let x = min(full.width, max(0, (music ? full.width : 0) + slide))
                ZStack(alignment: .top) {
                    ZStack {
                        page(full) { content(now: t.date) }.offset(x: x).accessibilityHidden(music)
                        if x > 0 {
                            page(full) { musicPage(now: t.date) }.offset(x: x - full.width).transition(.move(edge: .leading))
                        }
                    }
                        .overlay(alignment: .bottom) { pageDots.padding(.bottom, 12) }
                        .scaleEffect(shown ? 1 : 0.94, anchor: .top)
                        .opacity(shown ? 1 - p : 0)
                        .frame(width: rect.width, height: rect.height, alignment: .top)
                        .background(colour(t.date).gradient)
                        .clipShape(.rect(cornerRadius: open ? (pull > 0 ? 44 : 0) : 24))
                        // Solid all the way, until the bar (which lets a little through) has landed on it.
                        .opacity(landed ? 0 : 1)
                    // The bar's own contents, so it doesn't blink from one to the other (James, 18 Dec).
                    small.allowsHitTesting(false).accessibilityHidden(true)
                        .frame(width: from.width + 32, height: from.height + 4)
                        .offset(y: -2)
                        .frame(width: rect.width, height: from.height, alignment: .top)
                        .opacity(barShown ? 1 : 0)
                }
                .offset(x: rect.minX, y: rect.minY)
            }
            .ignoresSafeArea()
        }
        .foregroundStyle(.white)
        .statusBarHidden(open)
        .gesture(DragGesture(minimumDistance: 20).onChanged { v in
            if across == nil { across = abs(v.translation.width) > abs(v.translation.height) }
            if across == true { slide = v.translation.width } else { pull = max(0, v.translation.height) }
        }.onEnded { v in
            let sideways = across == true
            across = nil
            if sideways {
                let w = v.translation.width, going = v.predictedEndTranslation.width
                turn(to: music ? !(w < -100 || going < -250) : w > 100 || going > 250)
            } else if v.translation.height > 120 || v.predictedEndTranslation.height > 350 { shrink() }
            else { withAnimation(.smooth(duration: 0.3)) { pull = 0 } }
        })
        .onAppear(perform: grow)
        .sheet(item: $infoEntry) { ExerciseInfoSheet(entry: $0, part: .all) }
        .sheet(isPresented: $showingHeart) { LiveHeartSheet(workout: workout) }
        .sheet(item: $swapEntry) { entry in
            NavigationStack { SwapExercisePicker(entry: entry, library: library) }
                .task { library = (try? GymStore(context).library()) ?? ExerciseLibrary() }
        }
        // Ended from the Watch or elsewhere.
        .onChange(of: workout.statusRaw) { if workout.status != .active && workout.status != .planned { close() } }
        .onChange(of: workout.nextSet?.uid, initial: true) { rests = workout.restsAfter() }
        .followsBar(workout)
    }

    /// The bar's contents fade as it springs up to fill the screen, and the full screen's fade in on the way.
    private func grow() {
        withAnimation(.spring(duration: 0.5, bounce: 0.14)) { open = true }
        withAnimation(.easeOut(duration: 0.16)) { barShown = false }
        withAnimation(.easeOut(duration: 0.28).delay(0.14)) { shown = true }
    }

    /// The same in reverse: it lands as the bar, exactly where that is.
    private func shrink() {
        withAnimation(.easeOut(duration: 0.14)) { shown = false }
        withAnimation(.spring(duration: 0.38, bounce: 0.1)) { open = false; pull = 0 }
        withAnimation(.easeIn(duration: 0.16).delay(0.2)) { barShown = true } completion: {
            // Then the real bar takes over.
            withAnimation(.easeInOut(duration: 0.12)) { landed = true } completion: { close() }
        }
    }

    private func turn(to music: Bool) { withAnimation(.smooth(duration: 0.3)) { self.music = music; slide = 0 } }

    private func page(_ full: CGRect, @ViewBuilder _ content: () -> some View) -> some View {
        content()
            .padding(.top, 62).padding(.bottom, 34).padding(.horizontal, 16)
            .frame(width: full.width, height: full.height)
    }

    /// Which page is up; tap to change it without the swipe.
    private var pageDots: some View {
        Button { turn(to: !music) } label: {
            HStack(spacing: 7) {
                ForEach([true, false], id: \.self) { m in Circle().fill(.white.opacity(m == music ? 0.95 : 0.4)).frame(width: 6, height: 6) }
            }
            .frame(width: 80, height: 20).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(music ? "Back to the set" : "Now playing")
    }

    /// The Music app's track and its controls, with the workout's time, heart rate and what's under way still in view.
    private func musicPage(now: Date) -> some View {
        VStack(spacing: 12) {
            handle
            stats
            Spacer(minLength: 0)
            NowPlayingPanel()
            Spacer(minLength: 0)
            if let line = underWay(now) {
                Button { turn(to: false) } label: {
                    Text(line).font(.title3.bold().monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, minHeight: 56).background(.white.opacity(0.14), in: .rect(cornerRadius: 22))
                }
                .buttonStyle(.plain)
                .accessibilityHint("Goes back to the set")
            }
        }
    }

    /// "Rest 0:45", a timed set's time left, or the set that's next.
    private func underWay(_ now: Date) -> String? {
        if workout.pausedAt != nil { return "Paused" }
        if let set = countdown.running(in: workout) {
            return (set.workoutExercise?.exerciseName ?? "Set") + " " + Fmt.duration((countdown.remaining(at: now) ?? 0).rounded(.up))
        }
        if rest(now) > 0 { return "Rest " + Fmt.duration(rest(now).rounded(.up)) }
        return workout.nextSet.map { ($0.workoutExercise?.exerciseName ?? "Next") + " · " + $0.setLabel }
    }

    /// Centred at the top, as on a sheet (James, 18 Dec). The bar's own handle, not a bright chevron (James, 24 Dec).
    private var handle: some View {
        Button(action: shrink) {
            Capsule().fill(.white.opacity(0.5)).frame(width: 36, height: 5).frame(width: 80, height: 30).contentShape(.rect)
        }
        .accessibilityLabel("Leave full screen")
        .padding(.top, -14)
    }

    private func rest(_ now: Date) -> Double { (workout.restEndsAt ?? .distantPast).timeIntervalSince(now) }

    private func colour(_ now: Date) -> Color {
        if workout.pausedAt != nil { return .gray }
        if countdown.running(in: workout) != nil { return .orange }
        return rest(now) > 0 ? .indigo : .green
    }

    @ViewBuilder private func content(now: Date) -> some View {
        let next = workout.nextSet
        let timing = countdown.running(in: workout)
        let resting = rest(now) > 0
        // Each piece of information in a card of its own (James, 18 Dec).
        VStack(spacing: 12) {
            handle
            stats
            Spacer(minLength: 0)
            if let since = workout.pausedAt {
                // The rest stays on screen, held where it was (James, 18 Dec).
                if let ends = workout.restEndsAt, ends > since {
                    card {
                        // Just the time left (James, 18 Dec).
                        Text("REST").font(.title3.bold()).opacity(0.8)
                        Text(Fmt.duration(ends.timeIntervalSince(since).rounded(.up)))
                            .font(.system(size: 64, weight: .heavy, design: .rounded).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.5)
                    }
                }
                card {
                    Text("PAUSED").font(.title.bold()).opacity(0.85)
                    // A timed set held part way keeps its time left on screen.
                    if let timing { timed(timing) } else if let next { set(next, small: true) }
                }
                .layoutPriority(1)
            } else if let timing {
                // No box round a timed set's countdown; the rest keeps its box (James, 18 Dec).
                timed(timing).frame(maxWidth: .infinity)
            } else if let entry = asking {
                if resting { card { self.resting(now, size: 72) } }
                card { RIRPanel(entry: entry, workout: workout) { state.release() } }
            } else if let next {
                if resting { card { self.resting(now, size: 76) } }
                // Ahead of the space above and below it, which squeezed its numbers. No box round it (James, 18 Dec).
                VStack(spacing: 10) {
                    if resting { Text("UP NEXT").font(.subheadline.bold()).opacity(0.75) }
                    set(next, small: resting)
                }
                .frame(maxWidth: .infinity)
                .layoutPriority(1)
            } else {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 72))
                Text("All sets done").font(.largeTitle.bold())
            }
            // The exercise just finished isn't repeated under this one (James, 18 Dec).
            Spacer(minLength: 0)
            // While RIR is asked, the next set isn't on screen yet, so it's what comes next; any rest before it is
            // already counting down.
            if asking != nil && timing == nil && workout.pausedAt == nil {
                if let next { upNext(next, rest: nil) }
            } else if let current = timing ?? next, let after = after(current) {
                upNext(after, rest: rests[current.uid] ?? 0)
            }
            controls(next: next, timing: timing)
        }
    }

    private func card(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(spacing: 10, content: content)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 14).padding(.vertical, 14)
            .background(.white.opacity(0.14), in: .rect(cornerRadius: 22))
    }

    /// Time, when it should finish (James, 18 Dec: beside the clock) and heart rate, big: tap the time to pause.
    private var stats: some View {
        HStack(alignment: .center, spacing: 10) {
            Button {
                if workout.pausedAt == nil { Session.pause(workout, context) } else { Session.resume(workout, context) }
            } label: {
                VStack(alignment: .leading, spacing: -2) {
                    HStack(spacing: 8) {
                        Image(systemName: workout.pausedAt == nil ? "stopwatch" : "pause.fill").font(.title3.bold())
                        Text(Fmt.duration(workout.elapsed())).font(.system(size: 36, weight: .bold, design: .rounded).monospacedDigit())
                    }
                    if let finish = state.finish, workout.nextSet != nil {
                        Text("Done ~" + finish.formatted(date: .omitted, time: .shortened)).font(.headline).opacity(0.85)
                    }
                }
            }
            .accessibilityHint(workout.pausedAt == nil ? "Tap to pause" : "Tap to resume")
            Spacer(minLength: 4)
            if let hr = WatchLink.shared.heartRate {
                let zone = HeartZones.mine.zone(for: hr)
                let kcal = WatchLink.shared.calories.map { Int($0.rounded()) }
                Button { showingHeart = true } label: { VStack(alignment: .trailing, spacing: -2) {
                    HStack(spacing: 8) {
                        Image(systemName: "heart.fill").font(.title3)
                        Text("\(Int(hr))").font(.system(size: 36, weight: .bold, design: .rounded).monospacedDigit())
                        Text("Z\(zone)").font(.title3.bold()).foregroundStyle(.black).padding(.horizontal, 8).padding(.vertical, 2)
                            .background(HeartZones.colour(zone), in: .rect(cornerRadius: 7))
                    }
                    // Under it, as the finish is under the time (James, 24 Dec).
                    if let kcal { Label("\(kcal) kcal", systemImage: "flame.fill").font(.headline.monospacedDigit()).opacity(0.85) }
                } }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Heart rate \(Int(hr)), zone \(zone)" + (kcal.map { ", \($0) active calories" } ?? ""))
                .accessibilityAddTraits(.isButton)
            }
        }
        .lineLimit(1).minimumScaleFactor(0.7)
    }

    private func resting(_ now: Date, size: CGFloat) -> some View {
        VStack(spacing: 0) {
            Text("REST").font(.title3.bold()).opacity(0.8)
            Text(Fmt.duration(max(0, rest(now)).rounded(.up))).font(.system(size: size, weight: .heavy, design: .rounded).monospacedDigit())
                .lineLimit(1).minimumScaleFactor(0.5)
        }
    }

    /// The icon over the name; beside it in a rest, which needs the height.
    private func name(_ s: WorkoutSet, beside: Bool = false) -> some View {
        let layout = beside ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 8))
        return layout {
            ExerciseIcon(exercise: s.workoutExercise?.exercise, name: s.workoutExercise?.exerciseName ?? "", size: beside ? .title : .largeTitle, tint: .white)
            Text(s.workoutExercise?.exerciseName ?? "").font(.system(size: beside ? 30 : 36, weight: .bold)).multilineTextAlignment(.center)
                .lineLimit(beside ? 1 : 2).minimumScaleFactor(0.6)
        }
    }

    private func which(_ s: WorkoutSet) -> some View {
        let superset = s.workoutExercise?.block.map { $0.kindRaw != BlockType.single.rawValue } ?? false
        return Text([superset ? "Superset" : nil, s.setLabel, s.targetRIR.map { "RIR \($0)" }, s.firstSideAt != nil ? "Side 2" : nil]
                .compactMap { $0 }.joined(separator: " · "))
            .font(.title3.bold()).opacity(0.85).lineLimit(1).minimumScaleFactor(0.7)
    }

    /// The set to do, its numbers changed with − and + (later sets that match follow, as in the list).
    private func set(_ s: WorkoutSet, small: Bool) -> some View {
        let entry = s.workoutExercise
        let sides = entry?.logsEachSide == true && !s.isTimed
        return VStack(spacing: 10) {
            VStack(spacing: 4) {
                name(s, beside: small)
                // Which set and the RIR to aim for, under the name (James, 18 Dec).
                HStack(spacing: 10) {
                    which(s)
                    if let entry {
                        // Small buttons for a note, the exercise's details, and a swap (James, 18 Dec).
                        chip("pencil", on: entry.notes != nil, label: entry.notes == nil ? "Add a note" : "Edit the note") { NotePrompt.ask(entry, context) }
                        chip("info.circle", on: false, label: "About this exercise") { infoEntry = entry }
                    }
                    if let entry, !s.isTimed, (entry.sideModeRaw ?? entry.exercise?.sideModeRaw) == SideMode.eachSide.rawValue {
                        Button { Session.toggleEachSide(entry, context) } label: {
                            Text("L | R").font(.headline).padding(.horizontal, 10).padding(.vertical, 5)
                                .foregroundStyle(sides ? Color.black : .white)
                                .background(sides ? Color.white : .white.opacity(0.2), in: .capsule)
                        }
                        .accessibilityLabel(sides ? "Logging each side separately" : "Log each side separately")
                    }
                }
            }
            if sides {
                HStack { Text("L").font(.title2.bold()).frame(width: 22); numbers(s, right: false, size: 40, stacked: false) }
                HStack { Text("R").font(.title2.bold()).frame(width: 22); numbers(s, right: true, size: 40, stacked: false) }
            } else {
                // Reps over weight, in a rest as in the set (James, 17 Dec).
                numbers(s, right: false, size: small ? 50 : 72)
            }
        }
    }

    @ViewBuilder private func numbers(_ s: WorkoutSet, right: Bool, size: CGFloat, stacked: Bool = true) -> some View {
        let layout = stacked ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 10))
        layout {
            if s.isRide {
                RideSetup(set: s, small: size < 60)
            } else if s.isTimed {
                stepper(Fmt.duration(s.nowSeconds), "", size) { Session.change(s, seconds: max(5, s.nowSeconds + 5 * Double($0)), context) }
            } else {
                let reps = s.nowReps(right: right)
                stepper(reps.map(String.init) ?? "–", s.repsLabel, size) { Session.change(s, right: right, reps: max(0, (reps ?? 0) + $0), context) }
            }
            if let kg = s.nowKg(right: right) {
                stepper(kg.formatted(.number.precision(.fractionLength(0...2)).grouping(.never)), s.perHand ? "kg per hand" : "kg", size) { Session.change(s, right: right, kg: s.load(from: kg, by: $0), context) }
            }
        }
    }

    private func stepper(_ value: String, _ unit: String, _ size: CGFloat, change: @escaping (Int) -> Void) -> some View {
        let name = unit.hasSuffix("reps") ? "reps" : unit
        return HStack(spacing: 6) {
            round("minus", "Less \(name)") { change(-1) }
            VStack(spacing: -4) {
                Text(value).font(.system(size: size, weight: .heavy, design: .rounded).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.5)
                    .contentTransition(.numericText())
                if !unit.isEmpty { Text(unit).font(.subheadline.bold()).opacity(0.8) }
            }
            .frame(maxWidth: .infinity)
            round("plus", "More \(name)") { change(1) }
        }
    }

    private func round(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.title3.bold()).frame(width: 44, height: 44).background(.white.opacity(0.2), in: .circle).contentShape(.circle)
        }
        .buttonStyle(.plain).accessibilityLabel(label).buttonRepeatBehavior(.enabled)
    }

    private func timed(_ s: WorkoutSet) -> some View {
        // Read against the clock now, as in the bar.
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            let leadIn = (countdown.started ?? .distantPast).timeIntervalSince(countdown.heldAt ?? .now)
            VStack(spacing: 6) {
                name(s, beside: s.isRide)   // a ride needs the height
                which(s)
                if s.isRide, leadIn <= 0 {
                    RidePanel(set: s, workout: workout)
                } else if leadIn > 0 {
                    Text("\(Int(leadIn.rounded(.up)))").font(.system(size: 130, weight: .heavy, design: .rounded).monospacedDigit())
                        .contentShape(.rect).onTapGesture { if workout.pausedAt == nil { countdown.startNow() } }
                } else {
                    Text(Fmt.duration((countdown.remaining(at: .now) ?? 0).rounded(.up)))
                        .font(.system(size: 110, weight: .heavy, design: .rounded).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.5)
                }
            }
        }
    }

    /// The set after this one: the same exercise's next, its superset partner's, or the next exercise's first (James, 17 Dec).
    private func after(_ s: WorkoutSet?) -> WorkoutSet? {
        guard let s else { return nil }
        let order = workout.executionOrder
        let from = (order.firstIndex { $0 === s } ?? -1) + 1
        return order[from...].first { $0.status == .planned }
    }

    /// What follows, under whether there's a rest first (James, 18 Dec).
    private func upNext(_ s: WorkoutSet, rest: Int?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 6) {
            if let rest, rest > 0 {
                Image(systemName: "timer")
                Text("Rest \(Fmt.duration(Double(rest))), then").monospacedDigit()
            } else {
                Text(rest == nil ? "Next" : "No rest, then")
            }
        }
        .font(.subheadline.bold()).opacity(0.85)
        HStack(spacing: 10) {
            ExerciseIcon(exercise: s.workoutExercise?.exercise, name: s.workoutExercise?.exerciseName ?? "", size: .headline, tint: .white)
            VStack(alignment: .leading, spacing: 0) {
                Text(s.workoutExercise?.exerciseName ?? "").font(.headline).lineLimit(2).minimumScaleFactor(0.8)
                Text(s.setLabel).font(.caption.bold()).opacity(0.75)
            }
            Spacer(minLength: 4)
            Text(s.nowText).font(.headline.monospacedDigit()).lineLimit(1).fixedSize()
        }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(.white.opacity(0.14), in: .rect(cornerRadius: 22))
    }

    @ViewBuilder private func controls(next: WorkoutSet?, timing: WorkoutSet?) -> some View {
        let tint = colour(.now)
        if workout.status == .planned {
            // Opened before starting (James, 18 Dec): the first set, and Start.
            main("Start workout", "play.fill", .green) { Session.start(workout, context) }
        } else if workout.pausedAt != nil {
            main("Resume", "play.fill", tint) { Session.resume(workout, context) }
        } else if timing != nil {
            HStack(spacing: 12) {
                side("Discard") { countdown.discard(); LiveWorkout.update(workout) }.frame(width: 110)
                main(timing.map { $0.isRide && !$0.isLastSection } ?? false ? "Next section" : "Log", "checkmark", tint) { countdown.finish() }
            }
        } else {
            if rest(.now) > 0 {
                HStack(spacing: 12) {
                    side("−10 s") { Session.addRest(-10, workout, context) }
                    side("+10 s") { Session.addRest(10, workout, context) }
                    side("Skip rest") { Session.skipRest(workout, context) }
                }
            }
            if asking != nil {
                // The panel's own Skip/Done button, which keeps its place as RIR is picked (James, 18 Dec).
            } else if rest(.now) > 0, next != nil {
                // Only the rest's own buttons until it's over or skipped (James, 18 Dec).
            } else if let next {
                HStack(spacing: 12) {
                    side("Skip set") { Session.skip(next, true, context) }.frame(width: 110)
                    main(Session.sideLabel(next) ?? (next.hasCountdown ? "Start" : "Log"), next.hasCountdown ? "stopwatch.fill" : "checkmark", tint) { Session.logNext(workout, context) }
                }
            } else {
                main("End workout", "flag.checkered", .green) { confirmEnd = false; Task { confirmEnd = true } }
                    .confirmationDialog("End workout?", isPresented: $confirmEnd, titleVisibility: .visible) {
                        Button("End workout", role: .destructive, action: end)
                        Button("Go back and fill in", role: .cancel) {}
                    } message: { Text(endReminder) }
            }
        }
    }

    private func chip(_ icon: String, on: Bool, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.headline).frame(width: 36, height: 32)
                .foregroundStyle(on ? Color.black : .white)
                .background(on ? Color.white : .white.opacity(0.2), in: .capsule)
        }
        .accessibilityLabel(label)
    }

    private func main(_ title: String, _ icon: String, _ tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) { Label(title, systemImage: icon).font(.title.bold()).frame(maxWidth: .infinity, minHeight: 68) }
            .buttonStyle(BarButtonStyle(colour: tint))
    }

    private func side(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.title3.bold()).lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity, minHeight: 56)
                .background(.white.opacity(0.2), in: .capsule)
        }
        .buttonStyle(.plain)
    }
}

extension WorkoutSet {
    /// What this set will be logged as if nothing more is changed.
    func nowReps(right: Bool) -> Int? { (right ? repsRight : nil) ?? reps ?? targetRepsTop }
    func nowKg(right: Bool) -> Double? { (right ? weightKgRight : nil) ?? weightKg ?? targetWeightKg }
    var nowText: String {
        // The plan's range until the reps are changed from it (James, 24 Dec).
        let range = reps == nil || reps == targetRepsTop ? repRange : nil
        return [isTimed ? Fmt.duration(nowSeconds) : range.map { "\($0) reps" } ?? nowReps(right: false).map { "\($0) reps" }, nowKg(right: false).map { Fmt.kg($0) },
                isRide ? nowLevel.map { "level " + PlanParser.format($0) } : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }
    /// "10-12", for a planned range.
    var repRange: String? {
        guard let lo = targetRepsMin, let hi = targetRepsMax, hi != lo else { return nil }
        return "\(lo)-\(hi)"
    }
    /// Under the reps on full screen: "target 10-12 reps" (James, 24 Dec), or "reps" when the number says it all.
    var repsLabel: String {
        if let repRange { return "target \(repRange) reps" }
        if let lo = targetRepsMin, let now = reps, now != lo { return "target \(lo) reps" }
        return "reps"
    }
    var nowSeconds: Double { durationS ?? targetDurationS ?? 60 }

    /// The next weight the exercise's equipment has, up or down; 2.5 kg steps where that isn't known.
    func load(from kg: Double, by step: Int) -> Double {
        let loads = Set((workoutExercise?.exercise?.equipment ?? []).flatMap(\.availableKg)).sorted()
        guard !loads.isEmpty else { return max(0, kg + 2.5 * Double(step)) }
        return (step > 0 ? loads.first { $0 > kg + 0.001 } : loads.last { $0 < kg - 0.001 }) ?? kg
    }
}

extension Session {
    /// Changes a planned set from full screen. Later sets of the exercise that were set up the same follow, as they
    /// do in the list (change one, change all: James, 15 Dec); a right side changes on its own.
    static func change(_ s: WorkoutSet, right: Bool = false, reps: Int? = nil, kg: Double? = nil, seconds: Double? = nil, _ context: ModelContext) {
        guard s.status == .planned else { return }
        if right {
            if let reps { s.repsRight = reps }
            if let kg { s.weightKgRight = kg }
        } else {
            let sets = s.workoutExercise?.orderedSets ?? []
            let twins = (sets.firstIndex { $0 === s }.map { sets[($0 + 1)...] } ?? []).filter { t in
                t.status == .planned && t.kind == s.kind && t.nowReps(right: false) == s.nowReps(right: false)
                    && t.nowKg(right: false) == s.nowKg(right: false) && t.isTimed == s.isTimed && (!s.isTimed || t.nowSeconds == s.nowSeconds)
            }
            for t in [s] + twins {
                if let reps { t.reps = reps }
                if let kg { t.weightKg = kg }
                if let seconds { t.durationS = seconds }
            }
        }
        try? context.save()
        LiveWorkout.update(s.workoutExercise?.block?.workout)
    }
}
