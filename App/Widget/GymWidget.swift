import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct GymWidgetBundle: WidgetBundle {
    var body: some Widget { GymLiveActivity() }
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
