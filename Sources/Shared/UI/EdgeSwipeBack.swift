import SwiftUI
import UIKit

/// Restores the system's left-edge swipe-back gesture inside a SwiftUI
/// `NavigationStack`, including pages that hide the navigation bar.
///
/// UIKit disables `interactivePopGestureRecognizer` whenever the bar is
/// hidden — `ReciterDetailView` hides it for the full-bleed hero — because
/// the recognizer's internal delegate refuses to begin without a visible bar.
/// Adopting the recognizer with a delegate that only asks "is there a page
/// underneath?" lets the native interactive pop run on every page. The
/// controller is mounted in the stack root and behind every pushed
/// destination so each appearance re-adopts the recognizer after UIKit
/// resets it.
struct EdgeSwipeBackEnabler: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller {
        Controller()
    }

    func updateUIViewController(_ controller: Controller, context: Context) {}

    final class Controller: UIViewController, UIGestureRecognizerDelegate {
        override func loadView() {
            let view = UIView()
            view.backgroundColor = .clear
            view.isUserInteractionEnabled = false
            self.view = view
        }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            attach()
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            attach()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            attach()
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            attach()
        }

        private var enclosingNavigation: UINavigationController? {
            var current: UIViewController? = self
            while let controller = current {
                if let nav = controller as? UINavigationController { return nav }
                if let nav = controller.navigationController { return nav }
                current = controller.parent
            }
            // SwiftUI can host a representable behind portal controllers;
            // the responder chain still reaches the stack.
            var responder: UIResponder? = view
            while let current = responder {
                if let nav = current as? UINavigationController { return nav }
                if let controller = current as? UIViewController,
                   let nav = controller.navigationController {
                    return nav
                }
                responder = current.next
            }
            return nil
        }

        private func attach() {
            guard let nav = enclosingNavigation,
                  let gesture = nav.interactivePopGestureRecognizer
            else { return }
            if gesture.delegate !== self {
                gesture.delegate = self
            }
            if !gesture.isEnabled {
                gesture.isEnabled = true
            }
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            // On a tab root there is nothing to pop; a single tap at the
            // edge must not displace the page.
            guard let nav = enclosingNavigation else { return false }
            return nav.viewControllers.count > 1
        }
    }
}

/// Zero-size `.background` host for `EdgeSwipeBackEnabler`.
struct EdgeSwipeBackAnchor: View {
    var body: some View {
        EdgeSwipeBackEnabler()
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Gives a page that is not pushed inside a navigation stack (Now Playing,
/// synced text) the same back gesture from the left screen edge, alongside
/// whatever drag the page already owns.
struct EdgeSwipeBackModifier: ViewModifier {
    let action: () -> Void

    func body(content: Content) -> some View {
        content.simultaneousGesture(
            DragGesture(minimumDistance: Theme.edgeSwipeZone, coordinateSpace: .local)
                .onEnded { value in
                    let dx = value.translation.width
                    let dy = value.translation.height
                    guard value.startLocation.x <= Theme.edgeSwipeZone,
                          dx > Theme.edgeSwipeTravel,
                          dx > abs(dy) * 1.4
                    else { return }
                    action()
                }
        )
    }
}

extension View {
    /// Closes this page on a swipe that starts at the left screen edge.
    func edgeSwipeBack(action: @escaping () -> Void) -> some View {
        modifier(EdgeSwipeBackModifier(action: action))
    }
}
