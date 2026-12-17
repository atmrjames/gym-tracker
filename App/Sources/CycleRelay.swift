import Foundation
import WatchConnectivity

/// Sends the cycle snapshot to the Watch for its complication. Application context always holds the latest (the
/// Watch reads it when it next wakes); while a complication is on the watch face, a complication transfer also
/// wakes the Watch app to redraw it straight away (iOS allows a limited number a day, so only on a change).
final class CycleRelay: NSObject, WCSessionDelegate, @unchecked Sendable {
    static let shared = CycleRelay()
    private var lastSent: Data?

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    @MainActor func send(_ snapshot: WidgetSnapshot) {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated, WCSession.default.isWatchAppInstalled,
              let data = try? JSONEncoder().encode(snapshot), data != lastSent else { return }
        lastSent = data
        try? WCSession.default.updateApplicationContext(["cycle": data])
        if WCSession.default.isComplicationEnabled, WCSession.default.remainingComplicationUserInfoTransfers > 0 {
            WCSession.default.transferCurrentComplicationUserInfo(["cycle": data])
        }
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        Task { @MainActor in GymActions.syncWidget() }
    }
    /// A Watch motion recording from a workout: moved into the app's own store before this returns.
    func session(_ session: WCSession, didReceive file: WCSessionFile) {
        guard file.metadata?["kind"] as? String == "motion" else { return }
        MotionFiles.keep(file.fileURL, workout: file.metadata?["workout"] as? String,
                         start: file.metadata?["start"] as? Double ?? Date.now.timeIntervalSince1970)
    }
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { WCSession.default.activate() }
}

/// Watch motion recordings, one file per workout (or per stretch of one, after a Watch app restart), kept in
/// Application Support/Motion as "<start unix s>_<workout UUID>.bin". Collected for later analysis only
/// (James, 15 Dec). The format is in the Watch's MotionRecorder.
enum MotionFiles {
    static var folder: URL {
        let f = URL.applicationSupportDirectory.appendingPathComponent("Motion", isDirectory: true)
        try? FileManager.default.createDirectory(at: f, withIntermediateDirectories: true)
        return f
    }

    static func keep(_ url: URL, workout: String?, start: Double) {
        let name = "\(Int(start))_\(workout ?? "unknown").bin"
        let dest = folder.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: dest)
        try? FileManager.default.moveItem(at: url, to: dest)
    }

    static var files: [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? [])
            .filter { $0.pathExtension == "bin" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    static var bytes: Int {
        files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    static func deleteAll() { for f in files { try? FileManager.default.removeItem(at: f) } }
}
