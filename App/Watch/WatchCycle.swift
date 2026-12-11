import Foundation
import WatchConnectivity

/// Receives the cycle snapshot from the iPhone and keeps it for the complication (and the idle screen).
final class WatchCycle: NSObject, WCSessionDelegate, @unchecked Sendable {
    static let shared = WatchCycle()

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    private func take(_ info: [String: Any]) {
        guard let data = info["cycle"] as? Data, let s = try? JSONDecoder().decode(WidgetSnapshot.self, from: data) else { return }
        s.save()   // saves to the Watch's app group and redraws the complication
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        take(session.receivedApplicationContext)
    }
    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) { take(applicationContext) }
    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) { take(userInfo) }
}
