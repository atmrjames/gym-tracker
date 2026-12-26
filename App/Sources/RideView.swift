import SwiftData
import SwiftUI
import GymCore
import GymStore

// Indoor cycling (James, 26 Dec): an exercise done in sections, each with a time, a level and a cadence to aim for.
// A section is a set; one runs straight into the next, and the level is noted as he changes it.

extension WorkoutExercise {
    /// On a bike: its sets are sections.
    var isRide: Bool {
        guard Ride.named(exerciseName, cardio: true) else { return false }
        return (exercise?.exerciseClass ?? ExerciseClass(ExerciseRef(name: exerciseName))).region == .cardio
    }
}

extension WorkoutSet {
    var isRide: Bool { isTimed && workoutExercise?.isRide == true }
    /// The level it's on, or will start at.
    var nowLevel: Double? { resistanceLevel ?? targetLevel }
    /// "85-95 rpm"
    var cadenceTarget: String? { Ride.rpm(targetCadenceRpm, targetCadenceMaxRpm) }
    /// "level 5-7" for a section whose level was changed, else its level.
    var levelText: String? {
        RideLog(rideRaw)?.levelText(duration: durationS ?? 0) ?? resistanceLevel.map { "level " + PlanParser.format($0) }
    }
    var isLastSection: Bool { workoutExercise?.orderedSets.last === self }

    /// Back to how a section was before it was ridden: the level it began at, no cadence, no changes.
    func unride() {
        guard let log = RideLog(rideRaw) else { return }
        resistanceLevel = log.points.first?.level
        cadenceRpm = nil
        rideRaw = nil
    }
}

extension Workout {
    /// Only a bike session (warm-ups and stretches aside): Apple Fitness gets an Indoor Cycle. Apple lets only
    /// swim, bike and run share one workout, so a ride inside a gym session is part of the strength workout.
    var isWholeRide: Bool {
        Ride.isWhole(orderedBlocks.flatMap(\.orderedExercises).map { e in
            (ride: e.isRide, kinds: e.orderedSets.filter { $0.status != .skipped }.map(\.kind))
        })
    }
}

extension Session {
    /// A new level or cadence on a section: noted at this moment if it's being ridden, else what it will start at.
    static func changeRide(_ set: WorkoutSet, level: Double? = nil, rpm: Double? = nil, _ context: ModelContext) {
        if let level { set.resistanceLevel = level }
        if let rpm { set.cadenceRpm = rpm }
        if let at = Countdown.shared.elapsed(of: set) {
            var log = RideLog(set.rideRaw) ?? RideLog()
            log.change(at: at, level: set.nowLevel, rpm: set.cadenceRpm)
            set.rideRaw = log.text
        }
        try? context.save()
        if level != nil { LiveWorkout.update(set.workoutExercise?.block?.workout) }
    }

    /// The cadence to aim for; later sections that had the same one follow.
    static func aim(_ set: WorkoutSet, low: Double?, high: Double?, _ context: ModelContext) {
        let sets = set.workoutExercise?.orderedSets ?? []
        let later = sets.firstIndex { $0 === set }.map { sets[($0 + 1)...] } ?? []
        let before = (set.targetCadenceRpm, set.targetCadenceMaxRpm)
        for s in [set] + later.filter({ $0.status == .planned && ($0.targetCadenceRpm, $0.targetCadenceMaxRpm) == before }) {
            s.targetCadenceRpm = low
            s.targetCadenceMaxRpm = high
        }
        try? context.save()
        LiveWorkout.update(set.workoutExercise?.block?.workout)
    }

    /// A section is done: straight on to the next, unless the plan has a rest between them. `late` is how long ago it
    /// really ended, when the iPhone was asleep at the time: the next one began then.
    static func rideOn(after set: WorkoutSet, late: Double, in workout: Workout, _ context: ModelContext) {
        guard set.isRide else { return }
        if late > 1 { set.loggedAt = Date.now.addingTimeInterval(-late) }
        guard workout.status == .active, workout.pausedAt == nil, let next = workout.nextSet, next.isRide,
              next.workoutExercise === set.workoutExercise, workout.restAfter(set) == 0 else { return }
        // No level planned: he's still on the one he finished at.
        if next.nowLevel == nil { next.resistanceLevel = RideLog(set.rideRaw)?.points.last?.level ?? set.resistanceLevel }
        Countdown.shared.start(next, seconds: next.nowSeconds, leadIn: -late, following: true, in: workout, context)
    }
}

/// − value + as full screen's other numbers are, in a card.
private struct RideStepper: View {
    let title: String
    let value: String
    var under: String?
    var size: CGFloat = 52
    let change: (Int) -> Void

    var body: some View {
        HStack(spacing: 6) {
            button("minus", "Less \(title)", -1)
            VStack(spacing: -2) {
                Text(title.uppercased()).font(.caption.bold()).opacity(0.8)
                Text(value).font(.system(size: size, weight: .heavy, design: .rounded).monospacedDigit()).contentTransition(.numericText())
                if let under { Text(under).font(.subheadline.bold()).opacity(0.85) }
            }
            .lineLimit(1).minimumScaleFactor(0.5).frame(maxWidth: .infinity)
            button("plus", "More \(title)", 1)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(.white.opacity(0.14), in: .rect(cornerRadius: 22))
        .sensoryFeedback(.selection, trigger: value)
    }

    private func button(_ icon: String, _ label: String, _ step: Int) -> some View {
        Button { change(step) } label: {
            Image(systemName: icon).font(.title2.bold()).frame(width: 60, height: 60).background(.white.opacity(0.2), in: .circle).contentShape(.circle)
        }
        .buttonStyle(.plain).accessibilityLabel(label)
    }
}

/// The section being ridden, on full screen: its time, the level and the cadence.
struct RidePanel: View {
    let set: WorkoutSet
    let workout: Workout
    @Environment(\.modelContext) private var context
    @State private var countdown = Countdown.shared
    /// Which is in the big type: the time left, or the time ridden. Tap to swap them.
    @AppStorage("ride.showElapsed") private var showElapsed = false

    var body: some View {
        VStack(spacing: 10) {
            Button { showElapsed.toggle() } label: {
                // Its own clock: nothing else here changes from one second to the next, so this view isn't redrawn.
                TimelineView(.periodic(from: .now, by: 0.25)) { _ in clock }
            }
            .buttonStyle(.plain).accessibilityHint("Swaps time left and time elapsed")
            HStack(spacing: 10) {
                time("−30 s", -30)
                time("+30 s", 30)
            }
            RideStepper(title: "Level", value: set.nowLevel.map { PlanParser.format($0) } ?? "–",
                        under: set.targetLevel.flatMap { $0 == set.nowLevel ? nil : "target " + PlanParser.format($0) }) {
                Session.changeRide(set, level: Ride.stepLevel(set.nowLevel, by: $0), context)
            }
            RideStepper(title: "RPM", value: set.cadenceRpm.map { "\(Int($0.rounded()))" } ?? "–",
                        under: set.cadenceTarget.map { "target " + $0.replacingOccurrences(of: " rpm", with: "") }) {
                Session.changeRide(set, rpm: Ride.stepRpm(set.cadenceRpm, by: $0, low: set.targetCadenceRpm, high: set.targetCadenceMaxRpm), context)
            }
        }
    }

    private var clock: some View {
        let left = (countdown.remaining() ?? 0).rounded(.up)
        let gone = max(0, countdown.seconds - left)
        let before = (self.set.workoutExercise?.orderedSets ?? []).filter { $0.status == .completed }.compactMap(\.durationS).reduce(0, +)
        let under = (showElapsed ? Fmt.duration(left) + " left" : Fmt.duration(gone) + " elapsed")
            + (before > 0 ? " · " + Fmt.duration(before + gone) + " in all" : "")
        return VStack(spacing: -4) {
            Text(Fmt.duration(showElapsed ? gone : left))
                .font(.system(size: 92, weight: .heavy, design: .rounded).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.5)
            Text(under).font(.headline.monospacedDigit()).opacity(0.85)
        }
    }

    private func time(_ title: String, _ seconds: Double) -> some View {
        Button { countdown.extend(by: seconds); LiveWorkout.update(workout) } label: {
            Text(title).font(.headline).padding(.horizontal, 16).padding(.vertical, 8).background(.white.opacity(0.2), in: .capsule).contentShape(.capsule)
        }
        .buttonStyle(.plain)
    }
}

/// A section before it starts, on full screen: how long, the level, and the cadence to aim for.
struct RideSetup: View {
    let set: WorkoutSet
    var small = false
    @Environment(\.modelContext) private var context

    var body: some View {
        VStack(spacing: 10) {
            RideStepper(title: "Time", value: Fmt.duration(set.nowSeconds), size: small ? 40 : 60) {
                set.durationS = min(Double(Limits.durationS), max(30, set.nowSeconds + 30 * Double($0)))
                try? context.save()
                LiveWorkout.update(set.workoutExercise?.block?.workout)
            }
            RideStepper(title: "Level", value: set.nowLevel.map { PlanParser.format($0) } ?? "–", size: small ? 40 : 60) {
                Session.changeRide(set, level: Ride.stepLevel(set.nowLevel, by: $0), context)
            }
            CadenceTargetMenu(set: set)
                .font(.title3.bold()).padding(.horizontal, 16).padding(.vertical, 8).background(.white.opacity(0.2), in: .capsule)
        }
    }
}

/// The cadence to aim for, picked from ranges.
struct CadenceTargetMenu: View {
    let set: WorkoutSet
    @Environment(\.modelContext) private var context

    var body: some View {
        Menu {
            ForEach([60, 65, 70, 75, 80, 85, 90, 95, 100], id: \.self) { low in
                Button("\(low)-\(low + 10) rpm") { Session.aim(set, low: Double(low), high: Double(low + 10), context) }
            }
            Divider()
            Button("No target") { Session.aim(set, low: nil, high: nil, context) }
        } label: {
            Label(set.cadenceTarget ?? "RPM target", systemImage: "metronome").monospacedDigit()
        }
        .accessibilityLabel(set.cadenceTarget.map { "Cadence target, \($0)" } ?? "Set a cadence target")
    }
}

/// The level, in the floating bar while a section runs.
struct RideBarLevel: View {
    let set: WorkoutSet
    @Environment(\.modelContext) private var context

    var body: some View {
        HStack(spacing: 10) {
            button("minus", "Lower level", -1)
            Text("Level " + (set.nowLevel.map { PlanParser.format($0) } ?? "–")).font(.title3.bold().monospacedDigit())
            button("plus", "Higher level", 1)
            Spacer(minLength: 4)
            if let t = set.cadenceTarget { Text(t).font(.headline.monospacedDigit()).opacity(0.9) }
        }
    }

    private func button(_ icon: String, _ label: String, _ step: Int) -> some View {
        Button { Session.changeRide(set, level: Ride.stepLevel(set.nowLevel, by: step), context) } label: {
            Image(systemName: icon).font(.headline).frame(width: 44, height: 44).background(.white.opacity(0.25), in: .circle).contentShape(.circle)
        }
        .buttonStyle(.plain).accessibilityLabel(label)
    }
}

/// A stretch of a ride at one level and cadence, for the heart rate chart.
struct RideStep: Identifiable {
    var id: Int
    var section: Int
    var start: Date
    var end: Date
    var level: Double?
    var rpm: Double?
    /// The cadence aimed for.
    var low: Double?
    var high: Double?

    static let levelColour = Color.purple, rpmColour = Color.teal

    /// "Level 6 · 90 rpm", or the target when no cadence was logged.
    var text: String {
        [level.map { "Level " + PlanParser.format($0) }, rpm.map { "\(Int($0.rounded())) rpm" } ?? Ride.rpm(low, high).map { "target " + $0 }]
            .compactMap { $0 }.joined(separator: " · ")
    }

    @MainActor static func steps(_ workout: Workout) -> [RideStep] {
        var out: [RideStep] = []
        let pauses = workout.pauses
        for entry in workout.orderedBlocks.flatMap(\.orderedExercises) where entry.isRide {
            for (n, s) in entry.orderedSets.enumerated() {
                guard s.status == .completed, s.isRide, let d = s.durationS, d > 0, let end = s.loggedAt else { continue }
                let log = RideLog(s.rideRaw) ?? RideLog([.init(at: 0, level: s.resistanceLevel, rpm: s.cadenceRpm)])
                for p in log.stretches(duration: d) {
                    out.append(RideStep(id: out.count, section: n + 1, start: RideLog.date(p.from, duration: d, end: end, pauses: pauses),
                                        end: RideLog.date(p.to, duration: d, end: end, pauses: pauses), level: p.level, rpm: p.rpm,
                                        low: s.targetCadenceRpm, high: s.targetCadenceMaxRpm ?? s.targetCadenceRpm))
                }
            }
        }
        return out
    }
}
