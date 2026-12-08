import SwiftData
import SwiftUI

/// PoC 5 on the Watch: its own store, synced with the iPhone through CloudKit.
struct WatchSyncView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \StoredSet.loggedAt, order: .reverse) private var sets: [StoredSet]

    var body: some View {
        List {
            Text("CloudKit sets: \(sets.count)")
            Button("Add set (Watch)") {
                context.insert(StoredSet(exercise: "Machine Fly", reps: 12, weightKg: 95, origin: "Watch"))
                try? context.save()
            }
            Button("Edit newest: reps + 1") {
                guard let newest = sets.first else { return }
                newest.reps += 1
                newest.editedAt = Date()
                newest.editedBy = "Watch"
                try? context.save()
            }
            ForEach(sets) { set in
                Text("\(set.origin) \(set.reps)x\(set.weightKg, specifier: "%.0f") · \(set.editedBy)").font(.caption2)
            }
        }
    }
}
