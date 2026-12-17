import SwiftData
import SwiftUI
import GymCore
import GymStore

/// The floating bar full screen (James, 14 and 17 Dec): the set you're on in the biggest type, the rest counting
/// down, what's after it, and the workout's time and heart rate large enough to read from the floor. It grows out
/// of the bar and shrinks back into it; swipe down or tap the chevron to leave, at any point in the workout.
struct FocusView: View {
    let workout: Workout
    /// The floating bar's place on screen.
    let bar: CGRect
    let endReminder: String
    let close: () -> Void
    let end: () -> Void
    @Environment(\.modelContext) private var context
    @State private var countdown = Countdown.shared
    @State private var open = false
    @State private var pull: CGFloat = 0
    @State private var confirmEnd = false
    @State private var finish: Date?
    /// The exercise whose RIR is being asked for, until its notes are done too (as in the bar).
    @State private var heldID: PersistentIdentifier?

    /// Exercises whose RIR was passed over here.
    @State private var passed: Set<PersistentIdentifier> = []

    private var asking: WorkoutExercise? {
        (Session.awaitingRIR(workout) ?? held).flatMap { passed.contains($0.persistentModelID) ? nil : $0 }
    }

    private var held: WorkoutExercise? {
        heldID.flatMap { id in workout.orderedBlocks.flatMap(\.orderedExercises).first { $0.persistentModelID == id } }
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { t in
            GeometryReader { geo in
                let screen = geo.frame(in: .global)
                let full = CGRect(x: 0, y: 0, width: screen.width, height: screen.height)
                let from = bar.width > 0 ? bar.offsetBy(dx: -screen.minX, dy: -screen.minY)
                    : CGRect(x: 16, y: full.height - 140, width: full.width - 32, height: 110)
                // Pulled down, it follows the finger a little way back towards the bar.
                let p = min(1, max(0, pull / 600))
                let rect = open ? CGRect(x: 16 * p, y: pull, width: full.width - 32 * p, height: full.height - pull) : from
                content(now: t.date)
                    .padding(.top, 62).padding(.bottom, 34).padding(.horizontal, 22)
                    .frame(width: full.width, height: full.height)
                    .opacity(open ? 1 : 0)
                    .frame(width: rect.width, height: rect.height, alignment: .top)
                    .background(colour(t.date).gradient)
                    .clipShape(.rect(cornerRadius: open ? min(44, pull) : 24))
                    .offset(x: rect.minX, y: rect.minY)
            }
            .ignoresSafeArea()
        }
        .foregroundStyle(.white)
        .statusBarHidden(open)
        .gesture(DragGesture(minimumDistance: 20).onChanged { v in pull = max(0, v.translation.height) }.onEnded { v in
            if v.translation.height > 120 || v.predictedEndTranslation.height > 350 { shrink() }
            else { withAnimation(.smooth(duration: 0.3)) { pull = 0 } }
        })
        .onAppear { withAnimation(.smooth(duration: 0.42)) { open = true } }
        // Ended from the Watch or elsewhere.
        .onChange(of: workout.statusRaw) { if workout.status != .active { close() } }
        .onChange(of: Session.awaitingRIR(workout)?.persistentModelID, initial: true) { _, id in if id != nil { heldID = id } }
        .onChange(of: workout.nextSet?.uid, initial: true) {
            if Session.awaitingRIR(workout) == nil { heldID = nil }
            finish = Estimates.shared.minutesLeft(workout).map { Date.now.addingTimeInterval(Double($0) * 60) }
        }
    }

    private func shrink() {
        withAnimation(.smooth(duration: 0.36)) { open = false; pull = 0 } completion: { close() }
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
        VStack(spacing: 14) {
            stats
            Spacer(minLength: 0)
            if workout.pausedAt != nil {
                Text("PAUSED").font(.title.bold()).opacity(0.85)
                // A timed set held part way keeps its time left on screen.
                if let timing { timed(timing) } else if let next { set(next, small: true) }
            } else if let timing {
                timed(timing)
            } else if let entry = asking {
                if rest(now) > 0 { resting(now, size: 76) }
                RIRPanel(entry: entry, workout: workout) { heldID = nil }
            } else if let next {
                if rest(now) > 0 { resting(now, size: 80) }
                // Ahead of the space above and below it, which squeezed its numbers.
                set(next, small: rest(now) > 0).layoutPriority(1)
            } else {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 72))
                Text("All sets done").font(.largeTitle.bold())
            }
            Spacer(minLength: 0)
            if timing == nil, workout.pausedAt == nil, asking == nil, let done = Session.justRated(workout) {
                FeedbackLine(entry: done) { passed.remove(done.persistentModelID); heldID = done.persistentModelID }
            }
            // While RIR is asked, the next set isn't on screen yet, so it's what comes next.
            if let after = asking != nil && timing == nil && workout.pausedAt == nil ? next : after(timing ?? next) { upNext(after) }
            controls(next: next, timing: timing)
        }
    }

    /// Time and heart rate, big: tap the time to pause.
    private var stats: some View {
        VStack(spacing: 4) {
            HStack {
                Button(action: shrink) { Image(systemName: "chevron.down").font(.title2.bold()).frame(width: 44, height: 44).contentShape(.rect) }
                    .accessibilityLabel("Leave full screen")
                Spacer()
                if let finish, workout.nextSet != nil {
                    Text("Done ~" + finish.formatted(date: .omitted, time: .shortened)).font(.headline).opacity(0.85)
                }
            }
            HStack(alignment: .center) {
                Button {
                    if workout.pausedAt == nil { Session.pause(workout, context) } else { Session.resume(workout, context) }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: workout.pausedAt == nil ? "stopwatch" : "pause.fill").font(.title3.bold())
                        Text(Fmt.duration(workout.elapsed())).font(.system(size: 38, weight: .bold, design: .rounded).monospacedDigit())
                    }
                }
                .accessibilityLabel(workout.pausedAt == nil ? "Workout time, tap to pause" : "Paused, tap to resume")
                Spacer()
                if let hr = WatchLink.shared.heartRate {
                    let zone = HeartZones.mine.zone(for: hr)
                    HStack(spacing: 8) {
                        Image(systemName: "heart.fill").font(.title3)
                        Text("\(Int(hr))").font(.system(size: 38, weight: .bold, design: .rounded).monospacedDigit())
                        Text("Z\(zone)").font(.title3.bold()).foregroundStyle(.black).padding(.horizontal, 8).padding(.vertical, 2)
                            .background(HeartZones.colour(zone), in: .rect(cornerRadius: 7))
                    }
                    .accessibilityElement(children: .ignore).accessibilityLabel("Heart rate \(Int(hr)), zone \(zone)")
                }
            }
            .lineLimit(1)
        }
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

    /// The set to do, its numbers changed with − and + (later sets that match follow, as in the list).
    private func set(_ s: WorkoutSet, small: Bool) -> some View {
        let entry = s.workoutExercise
        let sides = entry?.logsEachSide == true && !s.isTimed
        let superset = entry?.block.map { $0.kindRaw != BlockType.single.rawValue } ?? false
        return VStack(spacing: 10) {
            name(s, beside: small)
            if sides {
                HStack { Text("L").font(.title2.bold()).frame(width: 22); numbers(s, right: false, size: 40, stacked: false) }
                HStack { Text("R").font(.title2.bold()).frame(width: 22); numbers(s, right: true, size: 40, stacked: false) }
            } else {
                // Reps over weight, in a rest as in the set (James, 17 Dec).
                numbers(s, right: false, size: small ? 50 : 72)
            }
            HStack(spacing: 10) {
                Text([superset ? "Superset" : nil, s.setLabel, s.targetRIR.map { "RIR \($0)" }].compactMap { $0 }.joined(separator: " · "))
                    .font(.title3.bold()).opacity(0.85)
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
    }

    @ViewBuilder private func numbers(_ s: WorkoutSet, right: Bool, size: CGFloat, stacked: Bool = true) -> some View {
        let layout = stacked ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 10))
        layout {
            if s.isTimed {
                stepper(Fmt.duration(s.nowSeconds), "", size) { Session.change(s, seconds: max(5, s.nowSeconds + 5 * Double($0)), context) }
            } else {
                let reps = s.nowReps(right: right)
                stepper(reps.map(String.init) ?? "–", "reps", size) { Session.change(s, right: right, reps: max(0, (reps ?? 0) + $0), context) }
            }
            if let kg = s.nowKg(right: right) {
                stepper(kg.formatted(.number.precision(.fractionLength(0...2)).grouping(.never)), "kg", size) { Session.change(s, right: right, kg: s.load(from: kg, by: $0), context) }
            }
        }
    }

    private func stepper(_ value: String, _ unit: String, _ size: CGFloat, change: @escaping (Int) -> Void) -> some View {
        HStack(spacing: 6) {
            round("minus", "Less \(unit)") { change(-1) }
            VStack(spacing: -4) {
                Text(value).font(.system(size: size, weight: .heavy, design: .rounded).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.5)
                    .contentTransition(.numericText())
                if !unit.isEmpty { Text(unit).font(.subheadline.bold()).opacity(0.8) }
            }
            .frame(maxWidth: .infinity)
            round("plus", "More \(unit)") { change(1) }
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
                name(s)
                if leadIn > 0 {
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

    private func upNext(_ s: WorkoutSet) -> some View {
        HStack(spacing: 10) {
            Text("NEXT").font(.caption.bold()).opacity(0.75)
            ExerciseIcon(exercise: s.workoutExercise?.exercise, name: s.workoutExercise?.exerciseName ?? "", size: .headline, tint: .white)
            VStack(alignment: .leading, spacing: 0) {
                Text(s.workoutExercise?.exerciseName ?? "").font(.headline).lineLimit(2).minimumScaleFactor(0.8)
                Text(s.setLabel).font(.caption.bold()).opacity(0.75)
            }
            Spacer(minLength: 4)
            Text(s.nowText).font(.headline.monospacedDigit()).lineLimit(1).fixedSize()
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(.white.opacity(0.16), in: .rect(cornerRadius: 16))
    }

    @ViewBuilder private func controls(next: WorkoutSet?, timing: WorkoutSet?) -> some View {
        let tint = colour(.now)
        if workout.pausedAt != nil {
            main("Resume", "play.fill", tint) { Session.resume(workout, context) }
        } else if timing != nil {
            HStack(spacing: 12) {
                side("Discard") { countdown.cancel(); LiveWorkout.update(workout) }.frame(width: 110)
                main("Log", "checkmark", tint) { countdown.finish() }
            }
        } else {
            if rest(.now) > 0 {
                HStack(spacing: 12) {
                    side("−10 s") { Session.addRest(-10, workout, context) }
                    side("+10 s") { Session.addRest(10, workout, context) }
                    side("Skip rest") { Session.skipRest(workout, context) }
                }
            }
            if let entry = asking {
                // The RIR buttons are the controls; it can still be picked in the list later.
                if Session.awaitingRIR(workout) != nil { side("Not now") { passed.insert(entry.persistentModelID); heldID = nil } }
            } else if let next {
                HStack(spacing: 12) {
                    side("Skip set") { Session.skip(next, true, context) }.frame(width: 110)
                    main(next.isTimed ? "Start" : "Log", next.isTimed ? "stopwatch.fill" : "checkmark", tint) { Session.logNext(workout, context) }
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
        [isTimed ? Fmt.duration(nowSeconds) : nowReps(right: false).map { "\($0) reps" }, nowKg(right: false).map { Fmt.kg($0) }]
            .compactMap { $0 }.joined(separator: " · ")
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
