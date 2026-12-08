import SwiftUI

/// A surah heading drawn as Mushaf furniture, not as an app title.
///
/// The reference page has a white floral cartouche spanning almost the whole
/// measure and a large, flowing bismillah beneath it. The cartouche is kept as
/// artwork — it is tooling, not type — and the bismillah is the same phrase on
/// every surah. The surah's own name is always live text, so no surah can
/// accidentally inherit another surah's title.
struct MushafSurahHeading: View {
    let nameArabic: String
    let nameSimple: String
    let verseCount: Int
    let isFirst: Bool
    let bismillah: MushafTextSlice?

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            // The artwork was taken from a 740px page: the cartouche is
            // 670px of it and the bismillah 572px. Both scale with the measure.
            let frameWidth = width * 0.957
            let bismillahWidth = width * 0.843

            VStack(spacing: 0) {
                ZStack {
                    if let frame = bundledImage("mushaf-header-frame") {
                        frame
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: frameWidth)
                    }

                    Text("سُورَةُ \(nameArabic)")
                        .font(Theme.mushafHeadingFont(for: width))
                        .foregroundStyle(Theme.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .frame(width: frameWidth * 0.42)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("سورة \(nameArabic)")
                .accessibilityAddTraits(.isHeader)

                if bismillah != nil, let bismillahImage = bundledImage("mushaf-bismillah") {
                    bismillahImage
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: bismillahWidth)
                        .padding(.top, Theme.spacingSm)
                        .accessibilityLabel("بسم الله الرحمن الرحيم")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(height: Theme.mushafHeadingHeight)
        // The floating reading controls occupy the top bar. Give the
        // banner enough clearance that the capsule never covers it.
        .padding(.top, (isFirst ? Theme.spacingSm : Theme.spacingSection) + 48)
        .padding(.bottom, Theme.spacingSm)
    }

    /// `Image(name)` does not reliably find loose PNGs in the main bundle on
    /// a sideloaded build. Load the file explicitly so the artwork can never
    /// silently collapse into the blank gap it left in V32.
    private func bundledImage(_ name: String) -> Image? {
        guard let path = Bundle.main.path(forResource: name, ofType: "png"),
              let uiImage = UIImage(contentsOfFile: path)
        else { return nil }
        return Image(uiImage: uiImage)
    }
}
