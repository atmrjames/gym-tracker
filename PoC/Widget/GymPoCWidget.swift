import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct GymPoCWidgetBundle: WidgetBundle {
    var body: some Widget { GymLiveActivity() }
}

struct GymLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: GymActivityAttributes.self) { context in
            LockScreenView(state: context.state)
                .padding()
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.center) { LockScreenView(state: context.state) }
            } compactLeading: {
                Text("\(context.state.nextSet)/\(context.state.totalSets)")
            } compactTrailing: {
                if let end = context.state.restEnds, end > .now {
                    Text(timerInterval: Date.now...end, countsDown: true).monospacedDigit().frame(width: 44)
                }
            } minimal: {
                Text("\(context.state.nextSet)")
            }
        }
    }
}

struct LockScreenView: View {
    let state: GymActivityAttributes.ContentState

    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                Text(state.exercise).font(.headline)
                Text("Set \(min(state.nextSet, state.totalSets)) of \(state.totalSets) · dupes \(state.duplicatesIgnored)")
                    .font(.caption)
                if let end = state.restEnds, end > .now {
                    Text(timerInterval: Date.now...end, countsDown: true).monospacedDigit()
                }
            }
            Spacer()
            if state.nextSet <= state.totalSets {
                Button(intent: LogSetIntent(setNumber: state.nextSet)) { Text("Log Set") }
            }
        }
    }
}
