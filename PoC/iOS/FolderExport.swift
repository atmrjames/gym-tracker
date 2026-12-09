import Foundation

/// PoC 1: write to a user-chosen Files-provider folder (OneDrive) via a persisted bookmark.
@MainActor
final class FolderExport: ObservableObject {
    @Published private(set) var folderName: String?
    @Published private(set) var log: [String]

    private let bookmarkKey = "exportFolderBookmark"
    private let logKey = "exportLog"

    init() {
        log = UserDefaults.standard.stringArray(forKey: logKey) ?? []
        folderName = UserDefaults.standard.string(forKey: "exportFolderName")
    }

    func choose(_ url: URL) {
        guard url.startAccessingSecurityScopedResource() else { append("Could not access \(url.lastPathComponent)"); return }
        defer { url.stopAccessingSecurityScopedResource() }
        do {
            try saveBookmark(for: url)
            append("Bookmarked \(url.lastPathComponent)\(url.hasDirectoryPath ? " (folder)" : " (file)")")
            write(reason: "chosen")
        } catch {
            append("Bookmark failed: \(error.localizedDescription)")
        }
    }

    func write(reason: String) {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return }
        var stale = false
        let folder: URL
        do {
            folder = try URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
        } catch {
            append("Resolve failed (\(reason)): \(error.localizedDescription)")
            return
        }
        guard folder.startAccessingSecurityScopedResource() else { append("Access denied (\(reason))"); return }
        defer { folder.stopAccessingSecurityScopedResource() }
        if stale {
            do { try saveBookmark(for: folder); append("Bookmark was stale; refreshed") }
            catch { append("Stale bookmark refresh failed: \(error.localizedDescription)") }
        }

        let now = Date().formatted(.iso8601)
        let row = "\(now),\(reason)\n"
        // Fallback when the provider can't hand over a folder: a single picked file, overwritten in place.
        if !folder.hasDirectoryPath {
            do {
                let raw = coordinatedRead(folder) ?? ""
                // Blank files made by other apps may hold a BOM or a newline.
                let current = raw.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}")))
                // Never overwrite a real file (e.g. WorkoutExport.csv): only a blank file or one this PoC wrote.
                // A small RTF file is the blank test file TextEdit made; replace it.
                let blankRTF = current.hasPrefix("{\\rtf") && raw.utf8.count < 1024
                guard current.isEmpty || blankRTF || current.hasPrefix("WrittenAt") else {
                    append("Refused: \(folder.lastPathComponent) isn't a PoC test file (\(raw.utf8.count) bytes, starts \(String(raw.prefix(40)).debugDescription))")
                    return
                }
                let existing = current.hasPrefix("WrittenAt") ? current + "\n" : "WrittenAt,Reason\n"
                try coordinatedWrite(existing + row, to: folder)
                append("Wrote \(now) to file (\(reason))")
            } catch {
                append("File write failed (\(reason)): \(error.localizedDescription)")
            }
            return
        }
        do {
            // Snapshot file, replaced each time.
            try coordinatedWrite("WrittenAt,Reason\n" + row, to: folder.appendingPathComponent("GymApp_PoC_latest.csv"))
            // Running history, so ChatGPT can say which write it sees and how stale it is.
            let historyURL = folder.appendingPathComponent("GymApp_PoC_history.csv")
            let existing = coordinatedRead(historyURL) ?? "WrittenAt,Reason\n"
            try coordinatedWrite(existing + row, to: historyURL)
            append("Wrote \(now) (\(reason))")
        } catch {
            append("Write failed (\(reason)): \(error.localizedDescription)")
        }
    }

    private func saveBookmark(for url: URL) throws {
        let data = try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        UserDefaults.standard.set(data, forKey: bookmarkKey)
        UserDefaults.standard.set(url.lastPathComponent, forKey: "exportFolderName")
        folderName = url.lastPathComponent
    }

    private func coordinatedWrite(_ text: String, to url: URL) throws {
        var coordinatorError: NSError?
        var writeError: Error?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &coordinatorError) { target in
            do { try Data(text.utf8).write(to: target, options: .atomic) } catch { writeError = error }
        }
        if let error = coordinatorError ?? writeError { throw error }
    }

    private func coordinatedRead(_ url: URL) -> String? {
        var result: String?
        var coordinatorError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinatorError) { source in
            result = try? String(contentsOf: source, encoding: .utf8)
        }
        return result
    }

    private func append(_ text: String) {
        log.insert("\(Date().formatted(date: .abbreviated, time: .shortened)) \(text)", at: 0)
        log = Array(log.prefix(50))
        UserDefaults.standard.set(log, forKey: logKey)
    }
}
