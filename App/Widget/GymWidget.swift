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
struct GymCycleWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetSnapshot.kind, provider: CycleProvider()) { entry in
            CycleWidgetView(s: entry.snapshot)
                .containerBackground(.fill.tertiary, for: .widget)
                .widgetURL(URL(string: "gymtracker://"))
        }
        .configurationDisplayName("Cycle")
        .description("Your 3-on/1-off cycle and streak, and a button to start your next workout.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryCircular])
    }
}

struct CycleEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
}

struct CycleProvider: TimelineProvider {
    func placeholder(in context: Context) -> CycleEntry { CycleEntry(date: .now, snapshot: WidgetSnapshot(active: 2, streak: 4, summary: "2 of 3 active")) }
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

    var body: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Text("\(s.streak)").font(.title3.bold())
                    dots.font(.system(size: 6))
                }
            }
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                HStack { dots; Text("Streak \(s.streak)").font(.headline) }
                if let live = s.liveName { Text(live).lineLimit(1) } else { Text(s.summary).lineLimit(2) }
            }
        case .systemMedium:
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    cycle
                    Text(s.summary).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    Spacer(minLength: 0)
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 6) {
                    if let live = s.liveName {
                        Text(live).font(.headline).lineLimit(2).multilineTextAlignment(.trailing)
                        if let start = s.liveStarted { Text(start, style: .timer).monospacedDigit().foregroundStyle(.secondary) }
                    } else if let next = s.nextName {
                        Text("Next").font(.caption).foregroundStyle(.secondary)
                        Text(next).font(.headline).lineLimit(2).multilineTextAlignment(.trailing)
                    }
                    Spacer(minLength: 0)
                    startButton
                }
            }
        default:
            VStack(alignment: .leading, spacing: 6) {
                cycle
                Spacer(minLength: 0)
                if let live = s.liveName {
                    Text(live).font(.caption).lineLimit(1)
                } else if let next = s.nextName {
                    Text(next).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                startButton
            }
        }
    }

    private var dots: some View {
        HStack(spacing: 2) {
            ForEach(0..<3, id: \.self) { i in Image(systemName: i < s.active ? "circle.fill" : "circle") }
            Image(systemName: s.restDue ? "moon.zzz.fill" : "moon.zzz")
        }
    }

    private var cycle: some View {
        VStack(alignment: .leading, spacing: 4) {
            dots.font(.caption).foregroundStyle(.tint)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("\(s.streak)").font(.title.bold().monospacedDigit())
                Text(s.streak == 1 ? "cycle" : "cycles").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var startButton: some View {
        Button(intent: StartWorkoutIntent()) {
            Label(s.liveName == nil ? "Start" : "Open", systemImage: s.liveName == nil ? "play.fill" : "arrow.up.forward.app")
                .font(.caption.bold())
        }
        .buttonStyle(.borderedProminent)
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
