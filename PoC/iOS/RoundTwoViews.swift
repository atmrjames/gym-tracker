import ActivityKit
import SwiftData
import SwiftUI

/// PoC 4 (Live Activity) and 5 (SwiftData + CloudKit) on the iPhone.
struct RoundTwoSections: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \StoredSet.loggedAt, order: .reverse) private var sets: [StoredSet]
    @State private var message = ""

    var body: some View {
        Section("4. Live Activity Log Set") {
            Button("Start Live Activity (5 sets)") { start() }
            Button("End Live Activity", role: .destructive) { endAll() }
            Text("Lock the phone and tap Log Set on the Lock Screen; tap twice quickly to test duplicates.")
                .font(.caption)
            if !message.isEmpty { Text(message).font(.caption) }
        }
        Section("5. SwiftData + CloudKit (\(sets.count) sets)") {
            Button("Add set (iPhone)") {
                context.insert(StoredSet(exercise: "Machine Fly", reps: 12, weightKg: 95, origin: "iPhone"))
                try? context.save()
            }
            Button("Edit newest: reps + 1 (conflict test)") { editNewest() }
            Button("Delete all", role: .destructive) {
                try? context.delete(model: StoredSet.self)
                try? context.save()
            }
            ForEach(sets) { set in
                Text("\(set.origin): \(set.exercise) \(set.reps) x \(set.weightKg, specifier: "%.0f") · \(set.loggedAt.formatted(date: .omitted, time: .standard)) · edited by \(set.editedBy) \(set.editedAt.formatted(date: .omitted, time: .standard))")
                    .font(.caption)
            }
        }
    }

    private func start() {
        // Clear earlier Live Activity sets so the planned keys start fresh.
        try? context.delete(model: StoredSet.self, where: #Predicate { $0.plannedKey != "" })
        try? context.save()
        let state = GymActivityAttributes.ContentState(exercise: "Cable Row", nextSet: 1, totalSets: 5,
                                                       restEnds: nil, duplicatesIgnored: 0)
        do {
            _ = try Activity.request(attributes: GymActivityAttributes(workoutName: "PoC"),
                                     content: ActivityContent(state: state, staleDate: nil))
            message = "Started"
        } catch {
            message = "Start failed: \(error.localizedDescription)"
        }
    }

    private func endAll() {
        Task {
            for activity in Activity<GymActivityAttributes>.activities { await activity.end(nil, dismissalPolicy: .immediate) }
            message = "Ended"
        }
    }

    private func editNewest() {
        guard let newest = sets.first else { return }
        newest.reps += 1
        newest.editedAt = Date()
        newest.editedBy = "iPhone"
        try? context.save()
    }
}
