import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject var export: FolderExport
    @EnvironmentObject var workout: PhoneWorkout
    @State private var pickingFolder = false
    @State private var pickingFile = false
    @State private var effort = 7.0

    var body: some View {
        NavigationStack {
            Form {
                Section("1. Export folder (OneDrive)") {
                    Text(export.folderName.map { "Folder: \($0)" } ?? "No folder chosen")
                    Button("Choose folder") { pickingFolder = true }
                    Button("Choose existing file instead") { pickingFile = true }
                    Button("Write now") { export.write(reason: "manual") }
                    ForEach(export.log.prefix(10), id: \.self) { Text($0).font(.caption) }
                }
                Section("2. Watch launch and mirroring") {
                    Text(workout.status).font(.footnote)
                    Text("State \(workout.state.rawValue) · HR \(Int(workout.heartRate))")
                    Text("Sets \(workout.ledger.sets.count) · received \(workout.ledger.received) · dupes ignored \(workout.ledger.duplicatesIgnored)")
                    Button("Start on Watch") { Task { await workout.startOnWatch() } }
                    Button("Log set") { workout.logSet() }
                    Button("Resend last set (duplicate test)") { workout.resendLast() }
                    Button("End workout", role: .destructive) { workout.end() }
                    ForEach(workout.ledger.sets.reversed()) { set in
                        Text("\(set.origin): \(set.exercise) \(set.reps) x \(set.weightKg, specifier: "%.0f") at \(set.loggedAt.formatted(date: .omitted, time: .standard))")
                            .font(.caption)
                    }
                }
                Section("3. Effort score (latest workout)") {
                    Stepper("Effort \(Int(effort))", value: $effort, in: 1...10)
                    Button("Relate effort to latest workout") { Task { await workout.relateEffort(effort) } }
                }
                Section("6. HR density (latest workout)") {
                    Button("Analyse heart rate") { Task { await workout.analyseHeartRate() } }
                }
                RoundTwoSections()
                Section("Events") {
                    ForEach(workout.events, id: \.self) { Text($0).font(.caption) }
                }
            }
            .navigationTitle("Gym PoC")
            .fileImporter(isPresented: $pickingFolder, allowedContentTypes: [.folder]) { result in
                if case .success(let url) = result { export.choose(url) }
            }
            .background(EmptyView().fileImporter(isPresented: $pickingFile, allowedContentTypes: [.item]) { result in
                if case .success(let url) = result { export.choose(url) }
            })
        }
    }
}
