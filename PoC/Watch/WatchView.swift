import SwiftUI

struct WatchView: View {
    @EnvironmentObject var workout: WatchWorkout

    var body: some View {
        List {
            Text(workout.status).font(.footnote)
            Text("HR \(Int(workout.heartRate)) · state \(workout.state.rawValue)")
            Text("Sets \(workout.ledger.sets.count) · recv \(workout.ledger.received) · dupes \(workout.ledger.duplicatesIgnored)")
                .font(.footnote)
            Button("Log set") { workout.logSet() }
            Button("Resend last") { workout.resendLast() }
            Button("End workout", role: .destructive) { workout.end() }
            Button("Start here (no iPhone)") { Task { await workout.startStandalone() } }
            Section("Sets") {
                ForEach(workout.ledger.sets.reversed()) { set in
                    Text("\(set.origin): \(set.reps) x \(set.weightKg, specifier: "%.0f")").font(.footnote)
                }
            }
            Section("Events") {
                ForEach(workout.events, id: \.self) { Text($0).font(.caption2) }
            }
        }
    }
}
