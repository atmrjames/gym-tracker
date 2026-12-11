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
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { WCSession.default.activate() }
}
