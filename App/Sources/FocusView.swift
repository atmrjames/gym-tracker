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
    /// The exercise whose RIR is being asked for, until its notes are done too (as in the bar).
    @State private var heldID: PersistentIdentifier?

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
                    .clipShape(.rect(cornerRadius: open ? 44 : 24))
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
        .onChange(of: workout.nextSet?.uid) { if Session.awaitingRIR(workout) == nil { heldID = nil } }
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
                if let next { set(next, size: 64) }
            } else if let timing {
                timed(timing)
            } else if let entry = Session.awaitingRIR(workout) ?? held {
                if rest(now) > 0 { resting(now, size: 76) }
                RIRPanel(entry: entry, workout: workout) { heldID = nil }
            } else if let next {
                if rest(now) > 0 { resting(now, size: 92) }
                set(next, size: rest(now) > 0 ? 64 : 84)
            } else {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 72))
                Text("All sets done").font(.largeTitle.bold())
            }
            Spacer(minLength: 0)
            if let after = after(timing ?? next) { upNext(after) }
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

    private func name(_ s: WorkoutSet) -> some View {
        VStack(spacing: 8) {
            ExerciseIcon(exercise: s.workoutExercise?.exercise, name: s.workoutExercise?.exerciseName ?? "", size: .largeTitle, tint: .white)
            Text(s.workoutExercise?.exerciseName ?? "").font(.system(size: 36, weight: .bold)).multilineTextAlignment(.center)
                .lineLimit(2).minimumScaleFactor(0.6)
        }
    }

    private func set(_ s: WorkoutSet, size: CGFloat) -> some View {
        VStack(spacing: 6) {
            name(s)
            Text(SetRow.target(s, rir: false)).font(.system(size: size, weight: .heavy, design: .rounded).monospacedDigit())
                .lineLimit(1).minimumScaleFactor(0.35)
            Text([s.setLabel, s.targetRIR.map { "RIR \($0)" }].compactMap { $0 }.joined(separator: " · ")).font(.title2.bold()).opacity(0.85)
        }
    }

    private func timed(_ s: WorkoutSet) -> some View {
        // Read against the clock now, as in the bar.
        TimelineView(.periodic(from: .now, by: 0.25)) { _ in
            let leadIn = (countdown.started ?? .distantPast).timeIntervalSince(.now)
            VStack(spacing: 6) {
                name(s)
                if leadIn > 0 {
                    Text("\(Int(leadIn.rounded(.up)))").font(.system(size: 130, weight: .heavy, design: .rounded).monospacedDigit())
                        .contentShape(.rect).onTapGesture { countdown.startNow() }
                } else {
                    Text(Fmt.duration((countdown.remaining(at: .now) ?? 0).rounded(.up)))
                        .font(.system(size: 110, weight: .heavy, design: .rounded).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.5)
                }
            }
        }
    }

    /// The next exercise after this one (its superset partner, or the one that follows), not its own later sets.
    private func after(_ s: WorkoutSet?) -> WorkoutSet? {
        guard let s else { return nil }
        let order = workout.executionOrder
        let from = (order.firstIndex { $0 === s } ?? -1) + 1
        return order[from...].first { $0.status == .planned && $0.workoutExercise !== s.workoutExercise }
    }

    private func upNext(_ s: WorkoutSet) -> some View {
        HStack(spacing: 10) {
            Text("NEXT").font(.caption.bold()).opacity(0.75)
            ExerciseIcon(exercise: s.workoutExercise?.exercise, name: s.workoutExercise?.exerciseName ?? "", size: .headline, tint: .white)
            Text(s.workoutExercise?.exerciseName ?? "").font(.headline).lineLimit(1)
            Spacer(minLength: 4)
            Text(SetRow.target(s, rir: false)).font(.headline.monospacedDigit()).lineLimit(1).fixedSize()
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
                side("Discard") { countdown.cancel(); LiveWorkout.update(workout) }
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
            if Session.awaitingRIR(workout) != nil || held != nil {
                EmptyView()   // the RIR buttons are the controls
            } else if let next {
                main(next.isTimed ? "Start" : "Log", next.isTimed ? "stopwatch.fill" : "checkmark", tint) { Session.logNext(workout, context) }
            } else {
                main("End workout", "flag.checkered", .green) { confirmEnd = true }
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
