import Foundation
import SwiftData

/// PoC 4 and 5: a set row stored in SwiftData, synced through the CloudKit private database.
/// CloudKit rules: every property defaulted, no unique constraints.
@Model
final class StoredSet {
    var id: UUID = UUID()
    /// Planned-set key used to make logging idempotent (e.g. "set-3"); blank for ad-hoc sets.
    var plannedKey: String = ""
    var exercise: String = ""
    var reps: Int = 0
    var weightKg: Double = 0
    var origin: String = ""
    var loggedAt: Date = Date()
    var editedAt: Date = Date()
    var editedBy: String = ""

    init(plannedKey: String = "", exercise: String, reps: Int, weightKg: Double, origin: String) {
        self.plannedKey = plannedKey
        self.exercise = exercise
        self.reps = reps
        self.weightKg = weightKg
        self.origin = origin
        self.editedBy = origin
    }
}

enum SyncStore {
    static let appGroup = "group.com.atmrjames.gympoc"
    static let cloudContainer = "iCloud.com.atmrjames.gympoc"

    /// One container per process. The iPhone app and its Live Activity intent share the app-group store;
    /// the Watch has its own store and meets the iPhone through CloudKit.
    static let container: ModelContainer = {
        let schema = Schema([StoredSet.self])
        #if os(watchOS)
        let configuration = ModelConfiguration(schema: schema, cloudKitDatabase: .private(cloudContainer))
        #else
        let configuration = ModelConfiguration(schema: schema, groupContainer: .identifier(appGroup),
                                               cloudKitDatabase: .private(cloudContainer))
        #endif
        do { return try ModelContainer(for: schema, configurations: configuration) }
        catch { fatalError("SwiftData container failed: \(error)") }
    }()
}
