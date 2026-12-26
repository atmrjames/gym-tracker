import Foundation
import os
import SwiftData
import SwiftUI
import UniformTypeIdentifiers
import GymCore
import GymStore

/// Builds the export texts off the main thread.
enum ExportBuilder {
    static func build(_ container: ModelContainer, exportedAt: Date, contextLog: (name: String, modified: Date?)?,
                      cardio: [Activity]?) async throws -> [ExportFile: String] {
        try await Background.run(container) { context in
            try texts(context, exportedAt: exportedAt, contextLog: contextLog, cardio: cardio)
        }
    }

    /// Just the context pack, for the Claude connector.
    static func context(_ container: ModelContainer, contextLog: (name: String, modified: Date?)?,
                        cardio: [Activity]?) async throws -> String {
        try await Background.run(container) { modelContext in
            let store = GymStore(modelContext)
            return ContextPack.markdown(.init(exportedAt: .now, equipment: try store.equipmentList(), library: try store.library(),
                                              workouts: try store.records(), contextLog: contextLog, cardio: cardio,
                                              planned: PlanStore.load(), dayNotes: PlanStore.loadNotes(),
                                              setTargets: WeeklySets.targets(json: UserDefaults.standard.string(forKey: "weeklySetTargets")),
                                              dayEdits: PlanStore.loadEdits(), swims: SwimStore.load()))
        }
    }

    private static func texts(_ modelContext: ModelContext, exportedAt: Date, contextLog: (name: String, modified: Date?)?,
                              cardio: [Activity]?) throws -> [ExportFile: String] {
        let store = GymStore(modelContext)
        let records = try store.records()
        let library = try store.library()
        return [
            .backup: try { var b = Backup(exportedAt: exportedAt, library: library.exercises, workouts: records)
                b.equipment = try store.equipmentList()
                b.dayEdits = PlanStore.loadEdits().mapValues(\.rawValue)
                b.dayMains = PlanStore.loadMains().mapValues(\.rawValue)
                b.swims = SwimStore.load()
                return try b.json() }(),
            .legacy: FitBod.legacyExport(records, library: library),
            .history: HistoryCSV.write(records, exportedAt: exportedAt),
            .context: ContextPack.markdown(.init(exportedAt: exportedAt, equipment: try store.equipmentList(), library: library,
                                                 workouts: records, contextLog: contextLog, cardio: cardio,
                                                 planned: PlanStore.load(), dayNotes: PlanStore.loadNotes(),
                                              setTargets: WeeklySets.targets(json: UserDefaults.standard.string(forKey: "weeklySetTargets")),
                                              dayEdits: PlanStore.loadEdits(), swims: SwimStore.load())),
        ]
    }
}

/// Keeps WorkoutExport.csv, GymApp_History_v1.csv and GymApp_Context.md up to date in files the user picked once.
/// OneDrive can't hand the app a folder, so each file is picked (or created) once and then overwritten in place.
/// A file is only overwritten if it's blank or this app's own; WorkoutExport.csv also only once the app's history
/// holds every session in it, so nothing FitBod logged is ever lost.
@MainActor @Observable
final class Exporter {
    static let shared = Exporter()

    private(set) var fileNames: [ExportFile: String] = [:]
    private(set) var contextLogName: String?
    private(set) var lastExport: Date?
    private(set) var problems: [ExportFile: String] = [:]
    private(set) var running = false
    /// Set when WorkoutExport.csv was held back for sessions the app doesn't have: "Overwrite anyway" is offered.
    private(set) var legacyBlocked = false
    private var overwriteLegacyOnce = false
    var legacyEnabled: Bool {
        didSet { UserDefaults.standard.set(legacyEnabled, forKey: "export.legacy.enabled"); schedule() }
    }

    private var container: ModelContainer?
    private var pending: Task<Void, Never>?
    /// A change came in while an export was running: export again once it's done.
    private var again = false
    private let defaults = UserDefaults.standard

    private init() {
        legacyEnabled = defaults.bool(forKey: "export.legacy.enabled")
        lastExport = defaults.object(forKey: "export.last") as? Date
        for file in ExportFile.allCases { fileNames[file] = defaults.string(forKey: "export.\(file.rawValue).name") }
        contextLogName = defaults.string(forKey: "export.contextLog.name")
    }

    func attach(_ container: ModelContainer) { self.container = container }

    var isSetUp: Bool { fileNames.values.contains { $0 != nil } }

    // MARK: Choosing files

    /// Remembers a picked existing file, if it's blank or one this app may overwrite.
    func choose(_ file: ExportFile, url: URL, created: Bool = false) -> String? {
        // A file just made with Create new file may not need (or allow) security-scoped access; try anyway.
        // ChatGPT looks for the exact name, and OneDrive's save screen can add ".csv" or a timestamp to it.
        guard url.lastPathComponent.caseInsensitiveCompare(file.fileName) == .orderedSame else {
            return "This file is called \(url.lastPathComponent), but your AI looks for \(file.fileName). Rename it to \(file.fileName) in the OneDrive or Files app (delete any extra copies), then choose it here."
        }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let text: String
        do { text = try Self.coordinatedRead(url) } catch {
            // OneDrive doesn't let the app read a file it has only just saved through the save screen.
            if created { return "Created \(url.lastPathComponent). Now tap \(file.fileName) and use Choose existing file… to link it." }
            return "Can't read \(url.lastPathComponent): \(error.localizedDescription)"
        }
        guard file.isOwnContent(text) else {
            return "\(url.lastPathComponent) already holds other content, so it won't be overwritten. Pick a blank file or the app's own \(file.fileName)."
        }
        do { try Self.remember(url, key: file.rawValue) } catch { return "Couldn't remember that file: \(error.localizedDescription)" }
        fileNames[file] = url.lastPathComponent
        problems[file] = nil
        schedule()
        return nil
    }

    func chooseContextLog(_ url: URL) -> String? {
        guard url.startAccessingSecurityScopedResource() else { return "Can't open \(url.lastPathComponent)." }
        defer { url.stopAccessingSecurityScopedResource() }
        do { try Self.remember(url, key: "contextLog") } catch { return "Couldn't remember that file: \(error.localizedDescription)" }
        contextLogName = url.lastPathComponent
        schedule()
        return nil
    }

    func forget(_ file: ExportFile) {
        defaults.removeObject(forKey: "export.\(file.rawValue).bookmark")
        defaults.removeObject(forKey: "export.\(file.rawValue).name")
        fileNames[file] = nil
        problems[file] = nil
    }

    nonisolated private static func remember(_ url: URL, key: String) throws {
        let defaults = UserDefaults.standard
        let data = try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        defaults.set(data, forKey: "export.\(key).bookmark")
        defaults.set(url.lastPathComponent, forKey: "export.\(key).name")
    }

    /// Call off the main thread: looking up a linked file can wait for its provider (OneDrive, Google Drive) to wake,
    /// which can take seconds (James, 17 Dec: unresponsive a few seconds after opening).
    nonisolated private static func resolve(_ key: String) throws -> URL? {
        guard let data = UserDefaults.standard.data(forKey: "export.\(key).bookmark") else { return nil }
        var stale = false
        let url = try URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
        if stale, url.startAccessingSecurityScopedResource() {
            try? remember(url, key: key)
            url.stopAccessingSecurityScopedResource()
        }
        return url
    }

    // MARK: Exporting

    /// Exports a few seconds after the last change, so a burst of edits writes once.
    func schedule() {
        defaults.set(true, forKey: "export.dirty")   // so a change is still exported if the app is closed first
        CloudSync.shared.schedule()
        SearchIndex.shared.schedule()
        pending?.cancel()
        pending = Task {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            await exportNow()
        }
    }

    /// After the user confirmed: write WorkoutExport.csv once even though it holds sessions the app doesn't.
    func overwriteLegacy() async {
        overwriteLegacyOnce = true
        await exportNow()
        overwriteLegacyOnce = false
    }

    func exportNow() async {
        guard let container, isSetUp else { return }
        if running { again = true; return }
        // Not mid-workout: the linked files live in Google Drive, and Session.end exports straight after.
        let activeRaw = WorkoutStatus.active.rawValue
        let active = (try? container.mainContext.fetchCount(FetchDescriptor<Workout>(predicate: #Predicate { $0.statusRaw == activeRaw }))) ?? 0
        if active > 0 { return }
        running = true
        again = false
        defer {
            running = false
            if again { again = false; schedule() }
        }
        let now = Date()
        let texts: [ExportFile: String]
        do {
            texts = try await ExportBuilder.build(container, exportedAt: now, contextLog: await contextLogInfo(),
                                                                                    cardio: ActivityLog.shared.cardio)
        } catch {
            for file in ExportFile.allCases where fileNames[file] != nil { problems[file] = error.localizedDescription }
            return
        }
        if let backup = texts[.backup] { _ = try? await Self.offMain { DatedBackups.keep(backup, at: now) } }
        var wroteAny = false
        for file in ExportFile.allCases where fileNames[file] != nil {
            if file == .legacy && !legacyEnabled { continue }
            problems[file] = await write(texts[file] ?? "", to: file)
            if problems[file] == nil { wroteAny = true }
            if problems[file] == nil, let name = fileNames[file], name.caseInsensitiveCompare(file.fileName) != .orderedSame {
                // Linked before names were checked (OneDrive renamed it): still written, but your AI won't find it.
                problems[file] = "Linked to \(name). Rename it to \(file.fileName) in OneDrive, then use Choose existing file… again."
            }
        }
        if wroteAny {
            lastExport = now
            defaults.set(now, forKey: "export.last")
        }
        if problems.isEmpty && !again { defaults.set(false, forKey: "export.dirty") }
    }

    /// At launch: export only if something changed that wasn't exported yet. A full export walks every workout,
    /// which made the first seconds after opening the app sluggish.
    func catchUp() {
        if defaults.object(forKey: "export.dirty") == nil || defaults.bool(forKey: "export.dirty") { schedule() }
    }

    /// Nil on success, else what went wrong.
    private func write(_ text: String, to file: ExportFile) async -> String? {
        do {
            guard let (url, scoped) = try await Self.offMain({ try Self.resolve(file.rawValue).map { ($0, $0.startAccessingSecurityScopedResource()) } })
            else { return "Pick the file again." }
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            // A file renamed in OneDrive after linking can still resolve: show (and check) the name it has now.
            if fileNames[file] != url.lastPathComponent {
                fileNames[file] = url.lastPathComponent
                defaults.set(url.lastPathComponent, forKey: "export.\(file.rawValue).name")
            }
            guard scoped else { return "No access to \(url.lastPathComponent). Pick it again." }
            // A file that can't be read is never overwritten: it might hold FitBod sessions the app doesn't have.
            let existing = try await Self.offMain { try Self.coordinatedRead(url) }
            guard file.isOwnContent(existing) else {
                return "\(url.lastPathComponent) now holds other content, so it wasn't overwritten."
            }
            if file == .legacy {
                legacyBlocked = false
                if !overwriteLegacyOnce, !existing.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let written = Set(defaults.stringArray(forKey: "export.legacy.written") ?? [])
                    // Reading both files' rows takes a while with years of sets: off the main thread.
                    let (missing, newest) = try await Self.offMain {
                        let rows = (try? FitBod.parse(existing)) ?? []
                        let missing = FitBod.missingSessions(in: rows, from: (try? FitBod.parse(text)) ?? [], written: written)
                        return (missing, missing.first.map { FitBod.describeSession($0, in: rows) })
                    }
                    if let newest {
                        legacyBlocked = true
                        return "WorkoutExport.csv has \(missing.count) session\(missing.count == 1 ? "" : "s") the app doesn't, "
                            + "newest \(newest). If that's from FitBod, import the file under "
                            + "FitBod history first. If it's an app workout you edited or deleted, tap Overwrite anyway below."
                    }
                }
                overwriteLegacyOnce = false
            }
            if existing != text { try await Self.offMain { try Self.coordinatedWrite(text, to: url) } }
            if file == .legacy {
                // Remember the sessions the app wrote, so editing or deleting one later isn't mistaken for FitBod's.
                let dates = try await Self.offMain { Array(Set(((try? FitBod.parse(text)) ?? []).map(\.date))) }
                defaults.set(dates, forKey: "export.legacy.written")
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    func contextLogInfo() async -> (name: String, modified: Date?)? {
        let found = try? await Self.offMain { () -> (name: String, modified: Date?)? in
            guard let url = try Self.resolve("contextLog"), url.startAccessingSecurityScopedResource() else { return nil }
            defer { url.stopAccessingSecurityScopedResource() }
            return (url.lastPathComponent, try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
        }
        return found ?? nil
    }

    /// File coordination waits for the file's provider (Google Drive), which can take seconds: on the main thread
    /// that froze the app mid-workout and iOS killed it (14 Dec, watchdog 0x8BADF00D in coordinatedRead).
    /// Gives up after a minute, so a provider that never answers shows a problem instead of stopping exports.
    nonisolated static func offMain<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, Error>) in
            // Whichever comes first, the file or the minute, answers; a stuck read is left to finish on its own.
            let answered = OSAllocatedUnfairLock(initialState: false)
            let finish: @Sendable (Result<T, Error>) -> Void = { result in
                let first = answered.withLock { done in defer { done = true }; return !done }
                if first { continuation.resume(with: result) }
            }
            Task.detached(priority: .utility) { finish(Result { try work() }) }
            Task.detached {
                try? await Task.sleep(for: .seconds(60))
                finish(.failure(CocoaError(.fileReadUnknown, userInfo: [
                    NSLocalizedDescriptionKey: "The file's app (Google Drive) didn't answer within a minute."])))
            }
        }
    }

    // MARK: Files

    nonisolated static func coordinatedRead(_ url: URL) throws -> String {
        var result: Result<String, Error> = .success("")
        var coordinatorError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinatorError) { source in
            result = Result { try String(contentsOf: source, encoding: .utf8) }
        }
        if let coordinatorError { throw coordinatorError }
        return try result.get()
    }

    /// Written whole to a temporary file and swapped in, so a failed write never leaves half a file.
    nonisolated static func coordinatedWrite(_ text: String, to url: URL) throws {
        var writeError: Error?
        var coordinatorError: NSError?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &coordinatorError) { target in
            do { try Data(text.utf8).write(to: target, options: .atomic) } catch { writeError = error }
        }
        if let error = coordinatorError ?? writeError { throw error }
    }
}

/// A text file for "Create new file…" (fileExporter).
struct TextFile: FileDocument {
    static let readableContentTypes: [UTType] = [.commaSeparatedText, .plainText, .text]
    var text: String
    init(text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws {
        text = configuration.file.regularFileContents.flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: Data(text.utf8)) }
}

extension ExportFile {
    var contentType: UTType {
        switch self {
        case .legacy, .history: .commaSeparatedText
        case .context: UTType(filenameExtension: "md") ?? .plainText
        case .backup: .json
        }
    }

    var purpose: String {
        switch self {
        case .legacy: "FitBod format, read by ChatGPT today"
        case .history: "Full history, FormatVersion 1"
        case .context: "Context pack for planning"
        case .backup: "Everything, for Restore from backup"
        }
    }
}

/// A dated copy of the backup each week, kept on the phone (Files › On My iPhone › Gym › Backups), so one bad
/// overwrite of the linked backup file can't lose history. The last eight are kept. OneDrive can't take new
/// files from the app (it only lets a picked file be overwritten), so these live on the phone and in its backups.
enum DatedBackups {
    static let keepCount = 8
    static var folder: URL { URL.documentsDirectory.appending(path: "Backups") }

    static func keep(_ json: String, at date: Date) {
        let fm = FileManager.default
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let existing = list()
        if let latest = existing.first?.date, date.timeIntervalSince(latest) < 7 * 86_400 { return }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        let url = folder.appending(path: "GymApp_Backup_\(f.string(from: date)).json")
        guard (try? json.write(to: url, atomically: true, encoding: .utf8)) != nil else { return }
        for old in list().dropFirst(keepCount) { try? fm.removeItem(at: old.url) }
    }

    /// Newest first.
    static func list() -> [(url: URL, date: Date)] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])) ?? []
        return urls.filter { $0.lastPathComponent.hasPrefix("GymApp_Backup_") }
            .map { ($0, (try? $0.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast) }
            .sorted { $0.date > $1.date }
    }
}
