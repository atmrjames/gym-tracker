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
        .description("Your 3-on/1-off cycle and streak, your latest workout, and a button to start the next one.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryCircular])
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
        completion(Timeline(entries: [CycleEntry(date: .now, snapshot: .load())], policy: .after(tomorrow)))
    }
}

struct CycleWidgetView: View {
    let s: WidgetSnapshot
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var renderingMode

    var body: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Image(systemName: "dumbbell.fill").font(.system(size: 9))
                    Text("\(s.streak)").font(.title3.bold())
                }
            }
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Image(systemName: "dumbbell.fill")
                    Text("\(s.streak)-day streak").font(.headline)
                }
                CycleDayIcons(s: s, size: 9)
                if let live = s.liveName { Text(live).lineLimit(1) }
                else if let last = s.recentLast { Text(lastLabel(last) + ": " + last.title).lineLimit(1) }
            }
        case .systemMedium:
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    header
                    CycleDayIcons(s: s, size: 12, labels: true)
                    Spacer(minLength: 0)
                    Text(s.summary).font(.caption2).opacity(0.8).lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 6) {
                    status(detailed: true)
                    Spacer(minLength: 0)
                    startButton
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .foregroundStyle(.white)
        default:
            VStack(alignment: .leading, spacing: 6) {
                header
                CycleDayIcons(s: s, size: 10)
                Spacer(minLength: 0)
                status(detailed: false)
                startButton
            }
            .foregroundStyle(.white)
        }
    }

    /// The dumbbell, then the streak.
    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: "dumbbell.fill").font(.subheadline.weight(.bold))
            Spacer(minLength: 0)
            Image(systemName: "flame.fill").font(.caption).foregroundStyle(renderingMode == .fullColor ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.white))
            Text("\(s.streak)").font(.title3.bold().monospacedDigit())
        }
    }

    /// The workout in progress, else the latest one on its day and the next, else the next planned one.
    @ViewBuilder
    private func status(detailed: Bool) -> some View {
        if let live = s.liveName {
            VStack(alignment: .leading, spacing: 1) {
                Text("In progress").font(.caption2).opacity(0.8)
                Text(live).font(.subheadline.bold()).lineLimit(detailed ? 2 : 1)
                if let start = s.liveStarted { Text(start, style: .timer).font(.caption.monospacedDigit()).opacity(0.8) }
            }
        } else if let last = s.recentLast {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(lastLabel(last)).font(.caption2).opacity(0.8)
                    if last.pr { Image(systemName: "trophy.fill").font(.caption2) }
                    if let e = last.effort { Text("· effort \(e)").font(.caption2).opacity(0.8) }
                }
                HStack(spacing: 4) {
                    Image(systemName: last.symbol).font(.caption.bold())
                    Text(last.title).font(.subheadline.bold()).lineLimit(1)
                }
                Text(last.line).font(.caption2).opacity(0.9).lineLimit(1)
                if detailed, let detail = last.detail { Text(detail).font(.caption2).opacity(0.75).lineLimit(2) }
            }
        } else if let next = s.nextName {
            VStack(alignment: .leading, spacing: 1) {
                Text("Next").font(.caption2).opacity(0.8)
                Text(next).font(.subheadline.bold()).lineLimit(detailed ? 2 : 1)
            }
        }
    }

    private func lastLabel(_ last: WidgetSnapshot.LastWorkout) -> String {
        Calendar.current.isDateInToday(last.date) ? "Today" : "Yesterday"
    }

    private var startButton: some View {
        Button(intent: StartWorkoutIntent()) {
            Label(s.liveName == nil ? "Start workout" : "Open workout", systemImage: s.liveName == nil ? "play.fill" : "arrow.up.forward.app")
                .font(.caption.bold())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
                .foregroundStyle(renderingMode == .fullColor ? AnyShapeStyle(GymBrand.teal) : AnyShapeStyle(.primary))
        }
        .buttonStyle(.borderedProminent)
        .tint(.white)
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
                DynamicIslandExpandedRegion(.trailing) { RestTimer(ends: s.restEnds).font(.title2) }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        if let then = s.then { Text(then).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                        Spacer()
                        LogButton(setID: s.setID)
                    }
                }
            } compactLeading: {
                Image(systemName: "dumbbell.fill").foregroundStyle(.tint)
            } compactTrailing: {
                if let end = s.restEnds, end > .now {
                    Text(timerInterval: Date.now...end, countsDown: true, showsHours: false).monospacedDigit()
                        .multilineTextAlignment(.trailing).frame(width: 46)
                } else {
                    Text("\(s.done)/\(s.total)").monospacedDigit()
                }
            } minimal: {
                if let end = s.restEnds, end > .now {
                    Text(timerInterval: Date.now...end, countsDown: true, showsHours: false).monospacedDigit()
                        .multilineTextAlignment(.center).frame(width: 40)
                } else {
                    Image(systemName: "dumbbell.fill")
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
                Text(attributes.workoutName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Text(attributes.startedAt, style: .timer).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing).frame(maxWidth: 70)
            }
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(state.exercise).font(.headline).lineLimit(1)
                    Text(state.setLabel + (state.target.isEmpty ? "" : " · " + state.target)).font(.subheadline)
                    if let then = state.then { Text(then).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 6) {
                    RestTimer(ends: state.restEnds).font(.title2)
                    LogButton(setID: state.setID)
                }
            }
        }
        .foregroundStyle(.white)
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
