import UIKit

/// Tapping anywhere outside a text field puts the keyboard away and keeps what was typed (James, 16 Dec).
/// One tap recogniser per window that never cancels the tap, so buttons and rows still get it; a tap on
/// another text field is left alone so focus just moves.
@MainActor
final class KeyboardDismisser: NSObject, UIGestureRecognizerDelegate {
    static let shared = KeyboardDismisser()
    private var observing = false

    /// Called once at launch; windows (sheets, popovers' hosts) are picked up each time the keyboard shows.
    func install() {
        guard !observing else { return }
        observing = true
        NotificationCenter.default.addObserver(forName: UIResponder.keyboardWillShowNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { KeyboardDismisser.shared.attach() }
        }
    }

    private func attach() {
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for window in scene.windows where !(window.gestureRecognizers ?? []).contains(where: { $0.delegate === self }) {
                let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
                tap.cancelsTouchesInView = false
                tap.delegate = self
                window.addGestureRecognizer(tap)
            }
        }
    }

    @objc private func tapped(_ gesture: UITapGestureRecognizer) {
        gesture.view?.endEditing(true)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        // An alert moves as the keyboard goes, so its Save missed the first tap (18 Dec).
        var responder: UIResponder? = touch.view
        while let r = responder {
            if r is UIAlertController { return false }
            responder = r.next
        }
        var view = touch.view
        while let v = view {
            if v is UITextField || v is UITextView { return false }
            view = v.superview
        }
        return true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}
