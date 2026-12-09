import Foundation

/// One logged set, sent between iPhone and Watch over the mirrored workout session.
struct SetLog: Codable, Identifiable, Hashable {
    var id: UUID
    var exercise: String
    var reps: Int
    var weightKg: Double
    var origin: String
    var loggedAt: Date

    static func new(origin: String, number: Int) -> SetLog {
        SetLog(id: UUID(), exercise: "Cable Row", reps: 10 + number % 3, weightKg: 115,
               origin: origin, loggedAt: Date())
    }
}

/// Live heart rate the Watch sends over the mirrored session, as a fallback to the mirrored builder's statistics.
struct HeartRateUpdate: Codable {
    var bpm: Double
}

/// Dedupes sets by ID and persists them, so an app kill or relaunch loses nothing.
@MainActor
final class SetLedger: ObservableObject {
    @Published private(set) var sets: [SetLog] = []
    @Published private(set) var received = 0
    @Published private(set) var duplicatesIgnored = 0
    private let fileURL: URL

    init(fileName: String) {
        fileURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(fileName)
        if let data = try? Data(contentsOf: fileURL),
           let saved = try? JSONDecoder().decode([SetLog].self, from: data) {
            sets = saved
        }
    }

    /// Returns true when the set was new.
    @discardableResult
    func add(_ log: SetLog, fromRemote: Bool) -> Bool {
        if fromRemote { received += 1 }
        guard !sets.contains(where: { $0.id == log.id }) else {
            duplicatesIgnored += 1
            return false
        }
        sets.append(log)
        save()
        return true
    }

    func reset() {
        sets = []
        received = 0
        duplicatesIgnored = 0
        save()
    }

    private func save() {
        try? JSONEncoder().encode(sets).write(to: fileURL, options: .atomic)
    }
}
