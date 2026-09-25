import SwiftUI
import UIKit

/// `UIActivityViewController` has no SwiftUI wrapper, so the share sheet is
/// bridged through `UIViewControllerRepresentable` rather than pulled in from
/// a package (spec §7: share this ayah; the app takes no dependencies).
///
/// Presented from `ReadingView` with `.sheet`, which owns the presentation —
/// the bridge never has to find a window or a presenter itself.
struct ShareCard: UIViewControllerRepresentable {
    /// The payload `UIActivityViewController` takes. A line of plain text for
    /// this app — the ayah, its translation, and the attribution.
    let items: [Any]

    /// Called when the sheet finishes, so the owner can drop the payload and
    /// the dismissed state cannot be shown again by accident.
    var onComplete: () -> Void = {}

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: items,
                                                  applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in
            onComplete()
        }
        return controller
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController,
                                context: Context) {}
}
