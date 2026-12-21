import SwiftUI
import UIKit

/// A plain filled SF Symbol, matching the other tab icons. No Apple logo and
/// no decorative purple badge.
struct PodcastMark: View {
    let font: Font
    var color: Color = Theme.textPrimary

    var body: some View {
        Image(systemName: "radio.fill")
            .font(font)
            .foregroundStyle(color)
            .accessibilityHidden(true)
    }
}
