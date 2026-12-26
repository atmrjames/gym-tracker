import Foundation
import SwiftData
import GymCore
import GymStore

/// Loads FitBod history off the main thread, saving in batches so progress can be shown.
enum HistoryImporter {
    static func importFitBod(_ container: ModelContainer, text: String,
                             progress: @escaping @Sendable (Double) -> Void) async throws -> GymStore.LoadResult {
        try await Background.run(container) { context in
            try GymStore(context).importFitBod(try FitBod.parse(text), progress: progress)
        }
    }

    static func restore(_ container: ModelContainer, _ backup: Backup,
                        progress: @escaping @Sendable (Double) -> Void) async throws -> GymStore.LoadResult {
        try await Background.write(container) { context in try GymStore(context).restore(backup, progress: progress) }
    }
}

@MainActor @Observable
final class ImportModel {
    var progress: Double?
    var status: String?
    var issues: [String] = []

    func importFitBod(from url: URL, container: ModelContainer) async {
        progress = 0
        status = "Reading the file…"
        issues = []
        do {
            let text = try Self.read(url)
            let kind = CSVKind.detect(text)
            guard kind == .fitbodExport else {
                status = "That file is \(kind.fileDescription), not a FitBod export."
                    + (kind == .library ? " Use Import exercise library for it." : "")
                progress = nil
                return
            }
            status = "Importing your history…"
            let result = try await HistoryImporter.importFitBod(container, text: text) { [weak self] p in
                Task { @MainActor in self?.progress = p }
            }
            status = "FitBod history: \(result.workoutsAdded) workouts and \(result.setsAdded) sets added, "
                + "\(result.setsUpdated) sets corrected, \(result.setsUnchanged) already here."
        } catch {
            status = "Import failed: \(error.localizedDescription)"
        }
        progress = nil
    }

    /// Reads a backup for the confirmation step; nil (with the reason in status) if it isn't one.
    func readBackup(from url: URL) -> Backup? {
        issues = []
        do {
            let backup = try Backup.read(try Self.read(url))
            status = nil
            return backup
        } catch {
            status = "Can't restore: \(error.localizedDescription)"
            return nil
        }
    }

    func restore(_ backup: Backup, container: ModelContainer) async {
        progress = 0
        status = "Restoring…"
        do {
            let result = try await HistoryImporter.restore(container, backup) { [weak self] p in
                Task { @MainActor in self?.progress = p }
            }
            PlanStore.shared.restoreEdits(backup.dayEdits ?? [:])
            PlanStore.shared.restoreMains(backup.dayMains ?? [:])
            if let swims = backup.swims { SwimStore.shared.restore(swims) }
            status = "Restored: \(result.workoutsAdded) workouts and \(result.setsAdded) sets added, "
                + "\(result.setsUpdated) sets updated, \(result.setsUnchanged) already here."
        } catch {
            status = "Restore failed: \(error.localizedDescription)"
        }
        progress = nil
    }

    func importLibrary(from url: URL, context: ModelContext) {
        issues = []
        do {
            let text = try Self.read(url)
            let kind = CSVKind.detect(text)
            guard kind == .library else {
                status = "That file is \(kind.fileDescription), not an exercise library."
                    + (kind == .fitbodExport ? " Use Import FitBod history for it." : "")
                return
            }
            let store = GymStore(context)
            let result = LibraryCSV.parse(text, into: try store.library())
            try store.upsert(library: result.library)
            status = "Exercise library: \(result.added.count) added, \(result.updated.count) updated, \(result.merged.count) merged."
            issues = result.merged.map { "Merged \($0)" } + result.issues.map(\.description)
        } catch {
            status = "Import failed: \(error.localizedDescription)"
        }
    }

    /// Reads a picked file, downloading it first if it lives in a file provider such as OneDrive.
    static func read(_ url: URL) throws -> String {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var result: Result<String, Error> = .failure(CocoaError(.fileReadUnknown))
        var coordinationError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { readURL in
            result = Result { try String(contentsOf: readURL, encoding: .utf8) }
        }
        if let coordinationError { throw coordinationError }
        return try result.get()
    }
}
