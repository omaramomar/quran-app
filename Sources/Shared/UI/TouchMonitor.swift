import UIKit

/// Watches taps anywhere in the app without swallowing them. Used to bring
/// the bottom chrome back after it has auto-hidden, and to restart the idle
/// countdown. The recognizer recognises simultaneously with every control, so
/// a tap still reaches the button underneath.
@MainActor
final class TouchMonitor: NSObject, UIGestureRecognizerDelegate {
    static let shared = TouchMonitor()

    private var onTouch: (() -> Void)?
    private var installedWindow: UIWindow?

    func install(onTouch: @escaping () -> Void) {
        self.onTouch = onTouch
        guard installedWindow == nil else { return }
        guard let window = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)
        else { return }

        let tap = UITapGestureRecognizer(
            target: self, action: #selector(tapped(_:))
        )
        tap.cancelsTouchesInView = false
        tap.delaysTouchesBegan = false
        tap.delaysTouchesEnded = false
        tap.delegate = self
        window.addGestureRecognizer(tap)
        installedWindow = window
    }

    @objc private func tapped(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended else { return }
        onTouch?()
    }

    nonisolated func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        true
    }
}
