import Foundation

/// Everything needed to rebuild the app's data: the exercise library (equipment, aliases, preferences,
/// precautions) and every workout with all its sets. JSON, lossless, restorable (spec section 11).
public struct Backup: Equatable, Codable, Sendable {
    /// Marks the file as this app's backup, and its format version.
    public var gymAppBackup = 1
    public var exportedAt: Date
    public var library: [ExerciseRef]
    public var workouts: [WorkoutRecord]
    /// Every gym's equipment with its setups (19 Dec; photos stay on the phone). nil in older backups.
    public var equipment: [Equipment]? = nil
    /// Swim plans and logged swims (23 Dec). nil in older backups.
    public var swims: SwimBook? = nil
    /// Past days set by hand, by day key, as DayPlan raw values (23 Dec): kept as text so a type from a newer app
    /// doesn't make the whole backup unreadable. nil in older backups.
    public var dayEdits: [String: String]? = nil
    /// Each day's main activity where it was picked by hand, the same way (26 Dec). nil in older backups.
    public var dayMains: [String: String]? = nil

    public init(exportedAt: Date, library: [ExerciseRef], workouts: [WorkoutRecord]) {
        self.exportedAt = exportedAt; self.library = library; self.workouts = workouts
    }

    public enum Problem: Error, Equatable, LocalizedError {
        case notABackup, newerVersion(Int)
        public var errorDescription: String? {
            switch self {
            case .notABackup: "That file isn't a gym app backup."
            case .newerVersion(let v): "That backup is format \(v), newer than this app understands. Update the app first."
            }
        }
    }

    public func json() throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return String(decoding: try encoder.encode(self), as: UTF8.self)
    }

    public static func read(_ text: String) throws -> Backup {
        guard isBackup(text) else { throw Problem.notABackup }
        let backup: Backup
        do { backup = try JSONDecoder().decode(Backup.self, from: Data(text.utf8)) } catch { throw Problem.notABackup }
        guard backup.gymAppBackup <= 1 else { throw Problem.newerVersion(backup.gymAppBackup) }
        return backup
    }

    /// Cheap check on the start of a file (keys are sorted, so the marker comes near the front).
    public static func isBackup(_ text: String) -> Bool {
        let head = text.drop { $0 == "\u{FEFF}" || $0.isWhitespace }.prefix(200)
        return head.hasPrefix("{") && head.contains("\"gymAppBackup\"")
    }
}
