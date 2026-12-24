import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct GymWidgetBundle: WidgetBundle {
    var body: some Widget {
        GymLiveActivity()
        GymCycleWidget()
        StartWorkoutControl()
    }
}

/// Control Centre, the Lock Screen and the Action button: start (or open) a workout in one tap.
struct StartWorkoutControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "GymStartWorkoutControl") {
            ControlWidgetButton(action: StartWorkoutIntent()) {
                Label("Start workout", systemImage: "figure.strengthtraining.traditional")
            }
        }
        .displayName("Start workout")
        .description("Opens the workout in progress, or starts your next planned one.")
    }
}

/// Home Screen and Lock Screen: the 3-on/1-off cycle and streak, with Start (or the workout in progress).
/// In the app's teal, with the last few days as activity icons and, on the day of a workout and the day after,
/// its summary (James, 12 Dec).
struct GymCycleWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetSnapshot.kind, provider: CycleProvider()) { entry in
            CycleWidgetView(s: entry.snapshot)
                .containerBackground(for: .widget) { GymBrand.background }
                .widgetURL(URL(string: "gymtracker://"))
        }
        .configurationDisplayName("Cycle")
        .description("Your 3-on/1-off cycle and streak, your latest workout, and what's next.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryCircular, .accessoryInline])
    }
}

struct CycleEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
}

struct CycleProvider: TimelineProvider {
    func placeholder(in context: Context) -> CycleEntry {
        var s = WidgetSnapshot(active: 2, streak: 4, summary: "2 of 3 active")
        s.daySymbols = ["figure.strengthtraining.traditional", "figure.strengthtraining.traditional", "figure.run", nil]
        return CycleEntry(date: .now, snapshot: s)
    }
    func getSnapshot(in context: Context, completion: @escaping (CycleEntry) -> Void) { completion(CycleEntry(date: .now, snapshot: .load())) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<CycleEntry>) -> Void) {
        // The app redraws it on every change; a new day can also move the cycle on, so look again after midnight.
        let tomorrow = Calendar.current.startOfDay(for: .now.addingTimeInterval(86_400)).addingTimeInterval(60)
        completion(Timeline(entries: WidgetSnapshot.timeline().map { CycleEntry(date: $0.date, snapshot: $0.snapshot) }, policy: .after(tomorrow)))
    }
}

struct CycleWidgetView: View {
    let s: WidgetSnapshot
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        switch family {
        case .accessoryInline:
            // Beside the date on the Lock Screen (James, 14 Dec).
            Label("\(s.streak) · \(s.todayLabel ?? s.summary)", systemImage: "flame.fill")
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    BarbellLogo(height: 8)
                    Text("\(s.streak)").font(.title3.bold())
                }
            }
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    BarbellLogo(height: 11)
                    Text("\(s.streak)-day streak").font(.headline)
                }
                CycleDayIcons(s: s, size: 9)
                if let live = s.liveName { Text(live).lineLimit(1) }
                else if let last = s.recentLast { Text(lastLabel(last) + ": " + last.title).lineLimit(1) }
            }
        case .systemMedium:
            HStack(alignment: .top, spacing: 14) {
                // Spread over the full height (James, 14 Dec).
                VStack(alignment: .leading, spacing: 0) {
                    header
                    Spacer(minLength: 4)
                    CycleDayIcons(s: s, size: 12, labels: true)
                    Spacer(minLength: 4)
                    // Straight under the last four days (James, 14 Dec).
                    if let next = s.nextDays { NextDayIcons(days: next, size: 11, labels: true) }
                    else { Text(s.summary).font(.caption2).opacity(0.8).lineLimit(2) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 6) {
                    // The next workout at a glance when there's one to do (James, 18 Dec), else the latest.
                    if s.liveName == nil, let plan = s.plan { planGlance(plan) } else { status(detailed: true) }
                    Spacer(minLength: 0)
                    // No Start button on the widgets (James, 20 Dec): tapping the widget opens the app. What's next instead.
                    // Not when the plan above already names the next workout (it would say it twice).
                    if s.liveName == nil { if s.plan == nil { upNext } else { Text(s.summary).font(.caption2).opacity(0.75).lineLimit(2) } }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .foregroundStyle(.white)
        default:
            VStack(alignment: .leading, spacing: 6) {
                header
                CycleDayIcons(s: s, size: 10)
                // The next four days straight under the last four (James, 14 Dec).
                if let next = s.nextDays { NextDayIcons(days: next, size: 9) }
                Spacer(minLength: 0)
                status(detailed: false, compact: false)   // no Start button on the widgets (James, 20 Dec)
            }
            .foregroundStyle(.white)
        }
    }

    /// The dumbbell, then the streak.
    private var header: some View {
        HStack(spacing: 6) {
            BarbellLogo(height: 15)
            Spacer(minLength: 0)
            Image(systemName: "flame.fill").font(.caption).foregroundStyle(.white)   // white (James, 12 Dec)
            Text("\(s.streak)").font(.title3.bold().monospacedDigit())
        }
    }

    /// The workout in progress, else the latest one on its day and the next, else the next planned one.
    @ViewBuilder
    private func status(detailed: Bool, compact: Bool = false) -> some View {
        if let live = s.liveName {
            VStack(alignment: .leading, spacing: 1) {
                Text("In progress").font(.caption2).opacity(0.8)
                Text(live).font(.subheadline.bold()).lineLimit(detailed ? 2 : 1)
                if let start = s.liveStarted { WorkoutClock(start: start, pausedElapsed: s.livePaused).font(.caption.monospacedDigit()).opacity(0.8) }
            }
        } else if let last = s.recentLast {
            VStack(alignment: .leading, spacing: 2) {
                if !compact {
                    HStack(spacing: 4) {
                        Text(lastLabel(last)).font(.caption2).opacity(0.8)
                        if last.pr { Image(systemName: "trophy.fill").font(.caption2) }
                    }
                }
                // The type and its effort in a coloured box, then the recents row's figures (James, 12 Dec).
                HStack(spacing: 5) {
                    // Compact: the day first, then the activity (James, 15 Dec).
                    if compact {
                        Text(lastLabel(last)).font(.caption2).opacity(0.8).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    Image(systemName: last.symbol).font(.caption.bold())
                    Text(last.title).font(.subheadline.bold()).lineLimit(1)
                    if let e = last.effort { effortBox(e) }
                    if compact && last.pr { Image(systemName: "trophy.fill").font(.caption2) }
                }
                stats(last)
                if detailed, let detail = last.detail { Text(detail).font(.caption2).opacity(0.75).lineLimit(2) }
            }
        } else if let next = s.nextName {
            VStack(alignment: .leading, spacing: 1) {
                Text("Next").font(.caption2).opacity(0.8)
                Text(next).font(.subheadline.bold()).lineLimit(detailed ? 2 : 1)
            }
        }
    }

    /// The next workout: its day, name, time, exercises and sets, then the first few exercises.
    private func planGlance(_ plan: WidgetSnapshot.NextWorkout) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text((plan.fromClaude ? "From Claude · " : "Planned · ") + plan.day).font(.caption2).opacity(0.8).lineLimit(1)
            Text(plan.name).font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.8)
            Text(plan.line).font(.caption2.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.8)
            if !plan.names.isEmpty {
                let shown = plan.names.prefix(3)
                Text(shown.joined(separator: ", ") + (plan.names.count > shown.count ? " +\(plan.names.count - shown.count)" : ""))
                    .font(.caption2).opacity(0.75).lineLimit(2)
            }
        }
    }

    /// The next planned day and the cycle in a line.
    @ViewBuilder
    private var upNext: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let d = s.nextDays?.first(where: { $0.symbol != nil && $0.label != "Rest" }), let symbol = d.symbol {
                HStack(spacing: 4) {
                    Text("Next").font(.caption2).opacity(0.8)
                    Image(systemName: symbol).font(.caption.bold())
                    Text(d.label ?? "").font(.caption.bold()).lineLimit(1)
                    Text(Calendar.current.date(byAdding: .day, value: 1, to: s.today) == d.date ? "tomorrow" : d.date.formatted(.dateTime.weekday(.wide)))
                        .font(.caption).opacity(0.85).lineLimit(1)
                }
            }
            Text(s.summary).font(.caption2).opacity(0.75).lineLimit(2)
        }
    }

    private var fullColour: Bool { renderingMode == .fullColor }

    private func effortBox(_ e: Int) -> some View {
        Text("\(e)").font(.caption.bold().monospacedDigit())
            .foregroundStyle(fullColour ? AnyShapeStyle(Color.white) : AnyShapeStyle(.primary))
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(fullColour ? AnyShapeStyle(GymColours.effort(e)) : AnyShapeStyle(.primary.opacity(0.25)), in: .rect(cornerRadius: 5))
            .accessibilityLabel("Effort \(e)")
    }

    /// ♥ average and its zone, minutes, 🔥 kcal; what doesn't fit the small widget drops off from the end.
    @ViewBuilder
    private func stats(_ last: WidgetSnapshot.LastWorkout) -> some View {
        if last.minutes == nil && last.avgHR == nil && last.calories == nil {
            Text(last.line).font(.caption2).opacity(0.9).lineLimit(1)   // a snapshot from before this layout
        } else {
            ViewThatFits(in: .horizontal) {
                statsRow(last, kcal: true, minutes: true)
                statsRow(last, kcal: false, minutes: true)
                statsRow(last, kcal: false, minutes: false)
            }
        }
    }

    private func statsRow(_ last: WidgetSnapshot.LastWorkout, kcal: Bool, minutes: Bool) -> some View {
        HStack(spacing: 6) {
            if let hr = last.avgHR {
                // ♥ average, then its zone, as on the recents row (James, 12 Dec).
                HStack(spacing: 3) {
                    Image(systemName: "heart.fill").font(.system(size: 9))   // white, like the flames (James, 12 Dec)
                    Text("\(hr)").font(.caption2.monospacedDigit())
                    if let z = last.zone {
                        Text("Z\(z)").font(.caption2.weight(.heavy))
                            .foregroundStyle(fullColour ? AnyShapeStyle(GymColours.zoneText(z)) : AnyShapeStyle(.primary))
                            .padding(.horizontal, 3).padding(.vertical, 1)
                            .background(fullColour ? AnyShapeStyle(GymColours.zone(z)) : AnyShapeStyle(.primary.opacity(0.25)), in: .rect(cornerRadius: 4))
                    }
                }
            }
            if minutes, let m = last.minutes { Text("\(m) min").font(.caption2.monospacedDigit()) }
            if kcal, let c = last.calories {
                HStack(spacing: 2) {
                    Image(systemName: "flame.fill").font(.system(size: 9))
                    Text("\(c)").font(.caption2.monospacedDigit())
                }
            }
        }
        .lineLimit(1)
        .fixedSize()
    }

    private func lastLabel(_ last: WidgetSnapshot.LastWorkout) -> String {
        last.date >= s.today ? "Today" : "Yesterday"
    }

}

struct GymLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: GymActivityAttributes.self) { context in
            LockScreenView(state: context.state, attributes: context.attributes)
                .padding()
                .activityBackgroundTint(Color.black.opacity(0.6))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let s = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.exercise).font(.headline).lineLimit(1)
                        Text(s.setLabel + (s.target.isEmpty ? "" : " · " + s.target)).font(.caption).lineLimit(1)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) { SetTimer(state: s).font(.title2) }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        if let then = s.then { Text(then).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                        Spacer()
                        LogButton(setID: s.setID)
                    }
                }
            } compactLeading: {
                BarbellLogo(height: 12).foregroundStyle(.tint)
            } compactTrailing: {
                if s.countdownRunning, let end = s.countdownEnds {
                    Text(timerInterval: (s.countdownStarts ?? .now)...end, countsDown: true, showsHours: false)
                        .font(.system(size: 15, weight: .semibold, design: .rounded).monospacedDigit()).foregroundStyle(.orange)
                        .multilineTextAlignment(.trailing).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50)
                } else if let end = s.restEnds, end > .now {
                    // A fixed width the longest rest fits in, so "1:59" isn't cut to "1:5…" (James, 18 Dec).
                    Text(timerInterval: Date.now...end, countsDown: true, showsHours: false)
                        .font(.system(size: 15, weight: .semibold, design: .rounded).monospacedDigit())
                        .multilineTextAlignment(.trailing).lineLimit(1).minimumScaleFactor(0.8).frame(width: 50)
                } else {
                    Text("\(s.done)/\(s.total)").monospacedDigit()
                }
            } minimal: {
                if let end = s.restEnds, end > .now {
                    // Too small for the time beside another app's activity: a ring that empties instead.
                    ProgressView(timerInterval: Date.now...end, countsDown: true) { EmptyView() } currentValueLabel: { EmptyView() }
                        .progressViewStyle(.circular).tint(.indigo)
                } else {
                    BarbellLogo(height: 11)
                }
            }
        }
    }
}

struct LockScreenView: View {
    let state: GymActivityAttributes.ContentState
    let attributes: GymActivityAttributes

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                // Its type first, then the name as far as it fits (James, 20 Dec).
                (Text((state.kind ?? "Gym") + " · ").bold() + Text(attributes.workoutName))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                WorkoutClock(start: state.clockStart ?? attributes.startedAt, pausedElapsed: state.pausedElapsed)
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing).frame(maxWidth: 90, alignment: .trailing)
            }
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(state.exercise).font(.headline).lineLimit(1)
                    Text(state.setLabel + (state.target.isEmpty ? "" : " · " + state.target)).font(.subheadline)
                    if let then = state.then { Text(then).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 6) {
                    SetTimer(state: state).font(.title2)
                    LogButton(setID: state.setID)
                }
            }
        }
        .foregroundStyle(.white)
    }
}

/// The workout's time: ticking, or standing still with a pause sign while it's paused (James, 17 Dec).
struct WorkoutClock: View {
    let start: Date
    let pausedElapsed: Double?
    var body: some View {
        if let t = pausedElapsed {
            let s = Int(t)
            let clock = s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
            HStack(spacing: 3) { Image(systemName: "pause.fill"); Text(clock) }
                .accessibilityElement(children: .ignore).accessibilityLabel("Paused at \(clock)")
        } else {
            Text(start, style: .timer)
        }
    }
}

/// A timed set's countdown in orange while it runs (James, 20 Dec), else the rest.
struct SetTimer: View {
    let state: GymActivityAttributes.ContentState
    var body: some View {
        if state.countdownRunning, let ends = state.countdownEnds {
            let starts = min(state.countdownStarts ?? .now, ends)
            Text(timerInterval: starts...ends, countsDown: true, showsHours: false)
                .monospacedDigit().multilineTextAlignment(.trailing).frame(width: 80).foregroundStyle(.orange)
        } else {
            RestTimer(ends: state.restEnds)
        }
    }
}

/// Counts down in the system, so it keeps ticking while the phone is locked.
struct RestTimer: View {
    let ends: Date?
    var body: some View {
        if let ends, ends > .now {
            Text(timerInterval: Date.now...ends, countsDown: true, showsHours: false)
                .monospacedDigit().multilineTextAlignment(.trailing).frame(width: 80)
        }
    }
}

struct LogButton: View {
    let setID: String?
    var body: some View {
        if let setID {
            Button(intent: LogSetIntent(setID: setID)) {
                Label("Log set", systemImage: "checkmark").font(.subheadline.bold())
            }
            .tint(.green)
        } else {
            Text("All sets done").font(.caption)
        }
    }
}
