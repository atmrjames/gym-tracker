import Foundation
import WatchConnectivity
import SwiftData
import GymCore
import GymStore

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
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(5))   // let the workout finish saving first
            await analyse()
        }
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

extension MotionFiles {
    @MainActor static var container: ModelContainer?

    /// Finds each recording's sets in its workout and stores when they were actually done (RestDetector).
    /// A recording is done once its workout is finished; one older than a week is given up on.
    @MainActor static func analyse() async {
        guard let container else { return }
        // v2: the second detector (18 Dec) looks again at recordings the first one did.
        var done = Set(UserDefaults.standard.stringArray(forKey: "motion.analysed.v2") ?? [])
        for f in files where !done.contains(f.lastPathComponent) {
            let parts = f.deletingPathExtension().lastPathComponent.split(separator: "_")
            let started = Double(parts.first ?? "") ?? 0
            guard parts.count == 2, let id = UUID(uuidString: String(parts[1])) else { done.insert(f.lastPathComponent); continue }
            let url = f
            let finished = (try? await Background.write(container) { ctx -> Bool in
                let completed = WorkoutStatus.completed.rawValue
                var d = FetchDescriptor<Workout>(predicate: #Predicate { $0.uid == id })
                d.fetchLimit = 1
                guard let w = try ctx.fetch(d).first, w.statusRaw == completed else { return false }
                guard let data = try? Data(contentsOf: url), let rec = RestDetector.read(data) else { return true }
                let sets = w.orderedBlocks.flatMap(\.orderedExercises).flatMap(\.orderedSets)
                    .filter { $0.statusRaw == SetStatus.completed.rawValue && $0.loggedAt != nil }
                let spans = RestDetector.detect(rec, logged: sets.map { (id: $0.uid, at: $0.loggedAt!) })
                for s in sets { s.motionStart = spans[s.uid]?.start; s.motionEnd = spans[s.uid]?.end }
                try ctx.save()
                return true
            }) ?? false
            if finished || Date.now.timeIntervalSince1970 - started > 14 * 86400 { done.insert(f.lastPathComponent) }
        }
        UserDefaults.standard.set(Array(done), forKey: "motion.analysed.v2")
    }
}
