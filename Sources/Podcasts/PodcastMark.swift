import SwiftUI
import UIKit

/// A bundled Podcasts mark. `Image(systemName: "podcast")` rendered blank on
/// the owner's device, so the mark is shipped as a real image instead of an
/// SF Symbol.
struct PodcastMark: View {
    let size: CGFloat

    var body: some View {
        Group {
            if let path = Bundle.main.path(
                forResource: "podcast-mark", ofType: "png"
            ), let image = UIImage(contentsOfFile: path) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: "podcast")
                    .foregroundStyle(Theme.podcastPurple)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
