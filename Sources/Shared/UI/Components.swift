import SwiftUI
import UIKit

// Every shared building block in the app. Screens compose these; they do not
// re-implement a card, a pill or a control circle, which is how the six
// screens stay one design.

// MARK: - Liquid Glass (iOS 26)

/// The app's single Liquid Glass treatment.
///
/// `glassEffect(_:in:)` only exists on iOS 26, and neither it nor the `Glass`
/// type may appear in a declaration that has to compile for the iOS 17
/// deployment target — so the availability check lives *here*, once, and every
/// surface asks for "the app's glass" instead of restating a style and a shape.
/// Anything new that uses these gets the same material as everything else.
///
/// This is the original implementation, restored: on iOS 26 a surface is real
/// Liquid Glass; on iOS 17–25 the helpers are no-ops and the surface keeps the
/// frosted material it has always had. The tint is always laid *inside* the
/// glass, which is what keeps it warm rather than grey.
extension View {
    /// A rounded glass surface of `cornerRadius`.
    @ViewBuilder
    func appGlass(cornerRadius: CGFloat) -> some View {
        if #available(iOS 26, *) {
            self.glassEffect(.regular, in: .rect(cornerRadius: cornerRadius))
        } else {
            self
        }
    }

    /// The same, but read as a lens rather than a plate: circles for the
    /// transport controls, capsules for the pill rows.
    @ViewBuilder
    func appGlassCircle() -> some View {
        if #available(iOS 26, *) {
            self.glassEffect(.regular, in: .circle)
        } else {
            self
        }
    }

    @ViewBuilder
    func appGlassCapsule() -> some View {
        if #available(iOS 26, *) {
            self.glassEffect(.regular, in: .capsule)
        } else {
            self
        }
    }

    /// A full-bleed glass *pane*: no corners to round, because the element
    /// runs edge to edge. Kept out of the screens so the design gate's rule —
    /// a screen never names a radius, `Theme` does — still holds.
    @ViewBuilder
    func appGlassPane() -> some View {
        if #available(iOS 26, *) {
            self.glassEffect(.regular, in: Rectangle())
        } else {
            self
        }
    }
}

// MARK: - Glass card (spec §5.3)

/// Frosted glass card: 16pt radius, 16pt padding, dark warm tint over a blur.
///
/// The radius is a parameter rather than a second card type: the unified
/// control pill is the same glass, the same tint and the same hairline in a
/// larger, free-standing shape. A parallel `GlassPanel` would be a second
/// implementation of one surface, which is exactly how two glass languages
/// start.
struct GlassCard<Content: View>: View {
    var radius: CGFloat = Theme.cardRadius
    var padding: CGFloat = Theme.cardPadding
    @ViewBuilder var content: Content

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(padding)
            .background(surface)
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Theme.hairline, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }

    /// iOS 26 draws the card as actual Liquid Glass; iOS 17–25 keeps the
    /// frosted material + warm tint this card has always been, so the card
    /// does not change shape or colour between versions — only its material.
    ///
    /// The material is *replaced*, not stacked: Liquid Glass brings its own
    /// blur, and laying it over `.ultraThinMaterial` would put two blurs in the
    /// same card and read as murky instead of frosted. The warm tint stays
    /// inside the glass, which is what keeps it from reading as plain grey.
    @ViewBuilder
    private var surface: some View {
        if #available(iOS 26, *) {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(Theme.bgCard)
                .appGlass(cornerRadius: radius)
        } else {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(Theme.bgCard)
        }
    }
}

// MARK: - Inner pill button (spec §5.3)

/// Full width of its card, pill radius, translucent white. The face of a
/// pill row, with no behaviour of its own — so both a `Button` and a
/// `NavigationLink` can wear it.
///
/// Keeping the face separate from the behaviour is not decoration: wrapping a
/// `Button` inside a `NavigationLink` makes the tap target depend on which
/// view happens to win hit-testing, which is not a behaviour to ship.
struct PillLabel: View {
    let title: String
    var systemImage: String?
    var trailingText: String?
    /// Shows the chevron even with no leading icon or trailing value — the
    /// Now Playing card pills are rows that go somewhere but carry neither.
    var showsChevron: Bool = false

    var body: some View {
        HStack(spacing: Theme.spacingSm) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 14, weight: .medium))
            }
            Text(title)
                .font(Theme.cardTitle)
            Spacer(minLength: Theme.spacingSm)
            if let trailingText {
                Text(trailingText)
                    .font(Theme.surahMeta)
                    .foregroundStyle(Theme.textSecondary)
            }
            if systemImage != nil || trailingText != nil || showsChevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .foregroundStyle(Theme.textPrimary)
        .padding(.horizontal, Theme.pillInset)
        .frame(maxWidth: .infinity, minHeight: 44)
        .background(
            Capsule(style: .continuous)
                .fill(Theme.pillBackground)
                // The tint stays *inside* the glass, so on iOS 26 the pill
                // reads as warm frosted glass rather than plain grey; on iOS
                // 17–25 this is a no-op and the pill is unchanged.
                .appGlassCapsule()
        )
        .contentShape(Capsule(style: .continuous))
    }
}

// MARK: - Duration chip (spec §4, Home's Timed Listening picker)

/// A compact selection chip for the Timed Listening durations.
///
/// Deliberately not a pill row: that one is full-width with a chevron,
/// built for navigation. This is a self-sizing selection control that inverts
/// to the accent — still only `bg.primary` and `accent`, no fourth colour.
struct ChipButton: View {
    let title: String
    var isSelected = false
    var systemImage: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Theme.spacingXs) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 13, weight: .medium))
                }
                Text(title)
                    .font(Theme.cardTitle)
            }
            .foregroundStyle(isSelected ? Theme.bgPrimary : Theme.textPrimary)
            // 44, not 40: this is a tap target, and Apple's floor does not
            // relax because the chip sits in a three-column grid.
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(chipSurface)
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : AccessibilityTraits())
    }

    /// Selected stays a **solid** accent so the chosen duration is
    /// unmistakable over photography — glass would soften exactly the state
    /// that has to read instantly. Unselected is glass on iOS 26 and the
    /// translucent tint on iOS 17–25.
    @ViewBuilder
    private var chipSurface: some View {
        if isSelected {
            Capsule(style: .continuous).fill(Theme.accent)
        } else {
            Capsule(style: .continuous)
                .fill(Theme.pillBackground)
                .appGlassCapsule()
        }
    }
}

// MARK: - Control circles (spec §5.3)

/// A circular transport control. The centre play button is the only one that
/// passes `diameter: Theme.playDiameter`.
struct CircleControl: View {
    let systemImage: String
    var diameter: CGFloat = Theme.controlDiameter
    var emphasized: Bool = false
    /// On/off controls (repeat) invert rather than gain a second colour: the
    /// glyph becomes `bg.primary` on a filled `accent` disc. Still only the
    /// two colours from spec §5.1.
    var active: Bool = false
    /// Replaces the glyph with a spinner while the player is waiting on data.
    /// The button stays live: the same tap that asked for audio has to be able
    /// to take it back, and a disabled spinner would leave a stalled stream
    /// with no stop control. `label` is the caller's job to match.
    var isBusy: Bool = false
    /// Whether the disc itself is a glass lens. False when the control sits
    /// on another glass surface: stacking two Liquid Glass effects doubles the
    /// rim and muddies the disc, so the underlying surface owns the glass and
    /// the control keeps the translucent fill.
    var usesGlass: Bool = true
    /// Whether the control draws its disc at all. False for the pill's
    /// transport: the bar's glass is already the surface there, and a second
    /// disc inside it read as a bubble within a bubble. With no disc the
    /// button keeps its full `diameter` square as an invisible hit area, so
    /// the touch target is unchanged.
    var showsDisc: Bool = true
    /// Overrides the glyph size. A bare glyph has no disc to give it weight,
    /// so the pill draws it a little larger than a disc's glyph at the same
    /// hit-area size.
    var glyphSize: CGFloat? = nil
    /// True when the control sits inside the bottom bar's interactive glass;
    /// the bar supplies the press response, so no hand-made scale is added.
    var usesNativeInteraction = false
    var label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if isBusy {
                    ProgressView()
                        .tint(active ? Theme.bgPrimary : Theme.accent)
                } else {
                    Image(systemName: systemImage)
                        .font(.system(size: glyphSize ?? diameter * 0.4, weight: emphasized ? .semibold : .regular))
                        .foregroundStyle(active ? Theme.bgPrimary : Theme.accent)
                        // The native symbol swap (down-up replace), not a
                        // crossfade: play/pause is the one glyph in the app
                        // that changes under the finger. It only animates when
                        // the caller supplies an animation context; everywhere
                        // else the glyph changes exactly as before.
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .frame(width: diameter, height: diameter)
            .background { if showsDisc { disc } }
            // With a disc, the disc is the target, so the corners stay dead.
            // Without one, the whole `diameter` square is the invisible
            // target — a circle would shave the corners off for no reason the
            // eye can see.
            .contentShape(showsDisc ? AnyShape(Circle()) : AnyShape(Rectangle()))
        }
        .circlePressStyle(native: usesNativeInteraction)
        .accessibilityLabel(label)
        // The glyph is replaced by a spinner while waiting on data, so without
        // this VoiceOver hears "Pause" over a stream that has not started.
        .accessibilityValue(Text(isBusy ? "Buffering" : ""))
        .accessibilityAddTraits(active ? .isSelected : AccessibilityTraits())
    }

    /// The circle under the glyph.
    ///
    /// `active` stays a solid accent disc: an on/off state has to read
    /// instantly, and glass would soften precisely the thing that must stay
    /// crisp. Otherwise it is Liquid Glass on iOS 26 — which is what makes the
    /// transport row and the cards read as one material family — and the
    /// translucent white disc on iOS 17–25, unchanged.
    @ViewBuilder
    private var disc: some View {
        if active {
            Circle().fill(Theme.accent)
        } else if usesGlass {
            Circle()
                .fill(Theme.iconBackground)
                .appGlassCircle()
        } else {
            Circle().fill(Theme.iconBackground)
        }
    }
}

/// Subtle press feedback: scale down rather than flash, so the black screen
/// does not strobe.
private extension View {
    @ViewBuilder
    func circlePressStyle(native: Bool) -> some View {
        if native, #available(iOS 26, *) {
            self.buttonStyle(.plain)
        } else {
            self.buttonStyle(PressableCircleStyle())
        }
    }
}

struct PressableCircleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            // Reduce Motion keeps the opacity acknowledgement but drops the
            // scale, so the control still answers the finger without moving.
            // Read at press time, so a change in Settings takes effect without
            // relaunching the app.
            .scaleEffect(
                configuration.isPressed && !UIAccessibility.isReduceMotionEnabled ? 0.94 : 1
            )
            .opacity(configuration.isPressed ? 0.7 : 1)
            // The pill's destinations use the same spring, so the bar and its
            // transport speak one motion language; the deeper 0.94 scale is
            // what marks this as a control with its own weight. Damping 0.86
            // adds no visible bounce.
            .animation(
                UIAccessibility.isReduceMotionEnabled
                    ? .easeOut(duration: 0.12)
                    : .spring(response: 0.26, dampingFraction: 0.86),
                value: configuration.isPressed
            )
    }
}

/// Frosted disc behind a control that floats directly on photography.
///
/// `CircleControl`'s own fill is white at 14%, which only reads as a *shape*
/// when what is behind it is dark. On the Now Playing hero — a mid-grey
/// studio portrait — 14% white over 120/255 luminance is a barely visible
/// disc with a white glyph on it. One `.ultraThinMaterial` disc underneath
/// keeps the same glass language, guarantees the glyph has a dark backing
/// (the cover forces dark mode, so the material resolves dark), and costs
/// two 48pt blurs, not a full-screen one.
struct GlassDisc: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(
                Circle()
                    .fill(.ultraThinMaterial)
                    .overlay(Circle().strokeBorder(Theme.hairline, lineWidth: 1))
            )
    }
}

extension View {
    /// See `GlassDisc`.
    func glassDisc() -> some View { modifier(GlassDisc()) }
}


// MARK: - Scroll-driven chrome

/// Hides the bottom bar and top controls while the user scrolls down, and
/// brings them back on the first upward movement. One modifier is attached to
/// each vertical ScrollView; the state itself lives in `AppEnvironment`, so
/// every screen shares the same rule and a double tap can override it.
@available(iOS 18.0, *)
private struct ChromeScrollModifier: ViewModifier {
    @ObservedObject var env: AppEnvironment
    @State private var lastOffset: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentOffset.y
            } action: { _, offset in
                let delta = offset - lastOffset
                lastOffset = offset
                if offset <= 0 {
                    env.chromeHidden = false
                    env.noteInteraction()
                } else if delta > 2 {
                    env.chromeHidden = true
                    env.cancelIdleHide()
                } else if delta < -2 {
                    env.chromeHidden = false
                    env.noteInteraction()
                }
            }
    }
}

extension View {
    /// Attach to a vertical ScrollView only.
    @ViewBuilder
    func hideChromeOnScroll(env: AppEnvironment) -> some View {
        if #available(iOS 18.0, *) {
            modifier(ChromeScrollModifier(env: env))
        } else {
            self
        }
    }
}

// MARK: - Dual-weight scrubber (spec §5.3, §6)

/// Elapsed portion is 4pt pure white, remaining is 2pt translucent grey, and
/// the thumb is a 14pt white circle. Dragging anywhere on the track seeks; the
/// whole control is exposed to VoiceOver as an adjustable slider.
struct DualWeightScrubber: View {
    /// 0…1
    let progress: Double
    /// Called continuously while dragging, with 0…1.
    let onScrub: (Double) -> Void
    /// Called once when the drag ends.
    let onCommit: (Double) -> Void

    @State private var isDragging = false
    @State private var dragProgress: Double = 0

    private var shown: Double { isDragging ? dragProgress : progress }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let clamped = min(max(shown, 0), 1)
            let x = CGFloat(clamped) * width

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Theme.trackRemaining)
                    .frame(height: Theme.scrubberRemaining)

                Capsule()
                    .fill(Theme.accent)
                    .frame(width: max(x, Theme.scrubberThumb / 2), height: Theme.scrubberElapsed)

                Circle()
                    .fill(Theme.accent)
                    .frame(width: Theme.scrubberThumb, height: Theme.scrubberThumb)
                    .shadow(color: .black.opacity(0.4), radius: 2, y: 1)
                    .offset(x: min(max(x - Theme.scrubberThumb / 2, 0),
                                   width - Theme.scrubberThumb))
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        isDragging = true
                        let value01 = width > 0 ? value.location.x / width : 0
                        dragProgress = min(max(value01, 0), 1)
                        onScrub(dragProgress)
                    }
                    .onEnded { value in
                        let value01 = width > 0 ? value.location.x / width : 0
                        let final = min(max(value01, 0), 1)
                        isDragging = false
                        onCommit(final)
                    }
            )
        }
        .frame(height: max(Theme.scrubberThumb, Theme.scrubberElapsed) + 8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Playback position")
        .accessibilityValue(Text("\(Int(shown * 100)) percent"))
        .accessibilityAdjustableAction { direction in
            let step = 0.05
            switch direction {
            case .increment:
                let next = min(progress + step, 1)
                onScrub(next); onCommit(next)
            case .decrement:
                let next = max(progress - step, 0)
                onScrub(next); onCommit(next)
            @unknown default:
                break
            }
        }
    }
}

// MARK: - Hero image (spec §5.4)

/// The Now Playing hero and the reciter thumbnails.
///
/// A bundled `reciters/{id}.jpg` is used when present; otherwise a dark
/// gradient derived from the reciter id plus an eight-point geometric motif.
/// `NowPlayingBackdrop` and `NowPlayingArtwork` layer over this either way, so
/// dropping real photographs in later changes no layout — this is the
/// shipping design, not a placeholder.
struct HeroImage: View {
    let reciterID: Int

    /// Picks the 9:16 portrait (`reciters/{id}_hero.jpg`) instead of the
    /// square list avatar (`reciters/{id}.jpg`).
    ///
    /// The two assets are not interchangeable. The square file is already
    /// masked into a circle on black for a 34–64pt row thumbnail; stretching
    /// it across a 393×852 screen blows it up roughly 2.2× and slices it to
    /// the middle fifth, which is exactly what made the fullscreen portrait
    /// look zoomed and cropped. Only full-bleed contexts pass `true` — the
    /// mini-player and the list rows must keep the avatar.
    var prefersHeroAsset: Bool = false

    /// Shows the whole photograph inside its frame instead of cropping it to
    /// fill. Used by the reciter header when the source is a portrait.
    var fitInside = false

    /// Displays the source file at its exact aspect ratio, uncropped. Used
    /// when the owner supplies a specific photograph for a reciter.
    var originalAspect = false

    /// Dark, earthy, low-saturation pairs. Deliberately no purple and no
    /// blue-purple gradient (spec §5.1); these read as "brown, moss, coffee,
    /// clay" against true black rather than as a brand colour.
    private static let pairs: [(top: Color, bottom: Color)] = [
        (Color(red: 0.11, green: 0.10, blue: 0.09), Color(red: 0.18, green: 0.14, blue: 0.11)),
        (Color(red: 0.09, green: 0.10, blue: 0.09), Color(red: 0.15, green: 0.19, blue: 0.12)),
        (Color(red: 0.10, green: 0.08, blue: 0.07), Color(red: 0.20, green: 0.14, blue: 0.10)),
        (Color(red: 0.09, green: 0.08, blue: 0.06), Color(red: 0.17, green: 0.17, blue: 0.11)),
        (Color(red: 0.11, green: 0.08, blue: 0.07), Color(red: 0.23, green: 0.13, blue: 0.09)),
        (Color(red: 0.08, green: 0.09, blue: 0.09), Color(red: 0.14, green: 0.15, blue: 0.13)),
    ]

    private var pair: (top: Color, bottom: Color) {
        let index = abs(reciterID) % Self.pairs.count
        return Self.pairs[index]
    }

    var body: some View {
        if let photo {
            Group {
                if originalAspect {
                    // Full-bleed detail hero: keep the photo's exact aspect
                    // ratio while expanding to fill the available width, with
                    // zero crop and no fixed height that could squeeze it.
                    Image(uiImage: photo)
                        .resizable()
                        .aspectRatio(photo.size, contentMode: .fit)
                } else if fitInside {
                    Image(uiImage: photo)
                        .resizable()
                        .scaledToFit()
                } else {
                    Image(uiImage: photo)
                        .resizable()
                        .scaledToFill()
                }
            }
        } else {
            LinearGradient(
                colors: [pair.top, pair.bottom],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .overlay(motif)
        }
    }

    /// `reciters/{id}_hero.jpg` in full-bleed contexts, otherwise the square
    /// `reciters/{id}.jpg`. When a `_hero` portrait is missing the hero falls
    /// through to the gradient, *not* to the avatar: a 1:1 avatar blown up to
    /// fill a 9:19.5 screen is a zoomed slice of a circle, which is the defect
    /// this split exists to prevent. Thumbnails never look for `_hero`, so the
    /// mini-player and the list rows keep the exact asset they always had.
    /// The bitmap this view draws, resolved from the shared decode cache.
    ///
    /// Exposed because the lock screen needs the same image: one asset policy
    /// and one cache, so the pill, the hero and the media card cannot disagree
    /// about which portrait belongs to a reciter.
    static func portrait(reciterID: Int, prefersHeroAsset: Bool) -> UIImage? {
        let name = prefersHeroAsset ? "\(reciterID)_hero" : "\(reciterID)"
        if let cached = Self.cache.object(forKey: name as NSString) {
            return cached
        }
        guard let path = Bundle.main.path(forResource: name,
                                          ofType: "jpg",
                                          inDirectory: "reciters"),
              let image = UIImage(contentsOfFile: path)
        else { return nil }
        Self.cache.setObject(image, forKey: name as NSString)
        return image
    }

    private var photo: UIImage? {
        Self.portrait(reciterID: reciterID, prefersHeroAsset: prefersHeroAsset)
    }

    /// Square artwork for the lock-screen media card.
    ///
    /// Priority is the artwork the app already owns: the 9:16 hero portrait
    /// when the reciter has one, the square avatar otherwise. When neither
    /// exists — two reciters ship that way on purpose — this draws the same
    /// seeded gradient and star motif the in-app fallback uses, so the card is
    /// never blank and never borrows an unrelated image.
    ///
    /// Portrait files are centre-cropped: the card is square, and a 9:16
    /// portrait drawn into it would otherwise be letterboxed.
    static func lockScreenArtwork(reciterID: Int) -> UIImage {
        if let portrait = portrait(reciterID: reciterID, prefersHeroAsset: true)
            ?? portrait(reciterID: reciterID, prefersHeroAsset: false) {
            return square(portrait)
        }
        return gradientArtwork(reciterID: reciterID)
    }

    private static func square(_ image: UIImage) -> UIImage {
        let width = image.size.width
        let height = image.size.height
        let side = min(width, height)
        guard abs(width - height) > 1 else { return image }
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = image.scale
        format.opaque = true
        return UIGraphicsImageRenderer(
            size: CGSize(width: side, height: side),
            format: format
        ).image { _ in
            image.draw(in: CGRect(
                x: (side - width) / 2,
                y: (side - height) / 2,
                width: width,
                height: height
            ))
        }
    }

    /// The no-photo fallback, drawn rather than bundled: it uses the same
    /// seeded pair and motif as `body`, so a reciter without a portrait looks
    /// the same on the lock screen as in the app.
    private static func gradientArtwork(reciterID: Int) -> UIImage {
        let side: CGFloat = 1024
        let index = abs(reciterID) % pairs.count
        let pair = pairs[index]
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(
            size: CGSize(width: side, height: side),
            format: format
        ).image { context in
            let cg = context.cgContext
            if let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: [
                    UIColor(pair.top).cgColor,
                    UIColor(pair.bottom).cgColor,
                ] as CFArray,
                locations: [0, 1]
            ) {
                cg.drawLinearGradient(
                    gradient,
                    start: .zero,
                    end: CGPoint(x: side, y: side),
                    options: []
                )
            }
            // The same eight-point star as `motif`, scaled to the bitmap.
            let lineWidth = side * 0.0025
            let motifSide = side * 0.62
            let rect = CGRect(
                x: (side - motifSide) / 2,
                y: (side - motifSide) / 2,
                width: motifSide,
                height: motifSide
            )
            cg.setLineWidth(lineWidth)
            cg.setStrokeColor(UIColor(Theme.pillBackground).cgColor)
            for turn in 0..<2 {
                cg.saveGState()
                cg.translateBy(x: side / 2, y: side / 2)
                cg.rotate(by: .pi / 4 * CGFloat(turn))
                cg.stroke(rect.offsetBy(dx: -side / 2, dy: -side / 2))
                cg.restoreGState()
            }
            let circle = side * 0.62 * 1.35
            cg.setStrokeColor(UIColor(Theme.hairline).cgColor)
            cg.strokeEllipse(in: CGRect(
                x: (side - circle) / 2,
                y: (side - circle) / 2,
                width: circle,
                height: circle
            ))
        }
    }

    /// Decoded portraits, kept across body passes.
    ///
    /// Now Playing observes the engine, whose position tick republishes four
    /// times a second — so this lookup runs at 4 Hz while audio plays. Without
    /// a cache that is four `Bundle.main.path` calls and four JPEG decodes of
    /// a 784×1360 image per second, on the main thread, at exactly the moment
    /// the user is dragging the scrubber. `NSCache` also drops the images
    /// under memory pressure on its own.
    private static let cache = NSCache<NSString, UIImage>()

    /// Two overlapping squares rotated 44° apart — an eight-point star, the
    /// geometric motif of the reference artwork, drawn rather than imported.
    private var motif: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height) * 0.62
            let center = CGPoint(x: proxy.size.width / 2, y: proxy.size.height / 2)
            ZStack {
                ForEach(0..<2, id: \.self) { turn in
                    Rectangle()
                        .strokeBorder(Theme.pillBackground, lineWidth: 1)
                        .frame(width: side, height: side)
                        .rotationEffect(.degrees(turn == 0 ? 0 : 45))
                }
                Circle()
                    .strokeBorder(Theme.hairline, lineWidth: 1)
                    .frame(width: side * 1.35, height: side * 1.35)
            }
            .position(center)
        }
    }
}

// MARK: - Hero dissolve

/// Fades a hero photo out on all four edges so it melts into the screen
/// background instead of stopping at a hard rectangle.
///
/// A single `LinearGradient` can only fade two edges, and stacking four
/// gradient overlays paints *colour* rather than alpha — over a black
/// background that is indistinguishable from a fade, but over any other
/// surface it draws four opaque bars. This is a real alpha mask instead:
/// horizontal and vertical fades multiplied together, so the corners
/// (where both are near zero) clear out fastest and the centre stays solid.
/// It reads as a portrait dissolving into the dark rather than a crop.
struct HeroDissolve: ViewModifier {
    /// Fraction of each axis spent fading. Kept small so the subject is
    /// never eaten into — the fade is an edge treatment, not a vignette.
    var horizontal: CGFloat = 0.14
    var vertical: CGFloat = 0.16

    func body(content: Content) -> some View {
        // Two masks applied in sequence multiply into each other: the first
        // fades top and bottom, the second fades leading and trailing on the
        // already-faded result. Where both are near zero — the corners — the
        // alpha clears fastest, and the centre stays fully solid. Stacking
        // two gradients in a `ZStack` instead would *composite* them (paint
        // one over the other), which is not a fade at all.
        content
            .mask(
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .white, location: vertical),
                        .init(color: .white, location: 1 - vertical),
                        .init(color: .clear, location: 1),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .mask(
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .white, location: horizontal),
                        .init(color: .white, location: 1 - horizontal),
                        .init(color: .clear, location: 1),
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
    }
}

extension View {
    /// See `HeroDissolve`.
    func heroDissolve(horizontal: CGFloat = 0.14, vertical: CGFloat = 0.16) -> some View {
        modifier(HeroDissolve(horizontal: horizontal, vertical: vertical))
    }
}

// MARK: - Now Playing surfaces (V85 reference design)

/// Warm, blurred photograph behind the full-screen player.
///
/// Built from the same portrait the artwork uses, heavily blurred and
/// darkened top-to-bottom. `Equatable` so the playback ticks that re-evaluate
/// the player do not ask SwiftUI to rebuild the blur for the same reciter.
struct NowPlayingBackdrop: View, Equatable {
    let reciterID: Int

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.reciterID == rhs.reciterID
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                HeroImage(reciterID: reciterID, prefersHeroAsset: true)
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .clipped()
                    .saturation(0.72)
                    .scaleEffect(1.25)
                    .blur(radius: 42, opaque: true)
                LinearGradient(
                    stops: [
                        .init(color: Color.black.opacity(0.36), location: 0),
                        .init(color: Color.black.opacity(0.46), location: 0.40),
                        .init(color: Color.black.opacity(0.62), location: 0.74),
                        .init(color: Color.black.opacity(0.70), location: 1),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
        }
        .background(Theme.bgPrimary)
    }
}

/// The large rounded-square artwork on Now Playing.
///
/// Same asset policy as the hero and the lock-screen card: the reciter's
/// portrait centre-cropped to a square, never a stretched thumbnail.
struct NowPlayingArtwork: View {
    let reciterID: Int

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                HeroImage(reciterID: reciterID, prefersHeroAsset: true)
            }
            .clipShape(
                RoundedRectangle(cornerRadius: Theme.nowPlayingArtworkRadius, style: .continuous)
            )
            .accessibilityHidden(true)
    }
}

/// The frosted light control card below the artwork.
struct NowPlayingCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .frame(maxWidth: .infinity)
            .padding(.horizontal, Theme.nowPlayingCardInset)
            .padding(.vertical, Theme.nowPlayingCardPadding)
            .background { surface }
            .overlay(
                RoundedRectangle(cornerRadius: Theme.nowPlayingCardRadius, style: .continuous)
                    .strokeBorder(Theme.nowPlayingCardStroke, lineWidth: 1)
            )
            .clipShape(
                RoundedRectangle(cornerRadius: Theme.nowPlayingCardRadius, style: .continuous)
            )
    }

    /// iOS 26 uses real Liquid Glass; iOS 17–25 keeps the frosted material
    /// with the same light tint, so the card reads the same either way.
    @ViewBuilder
    private var surface: some View {
        if #available(iOS 26, *) {
            RoundedRectangle(cornerRadius: Theme.nowPlayingCardRadius, style: .continuous)
                .fill(Theme.nowPlayingCardTint)
                .appGlass(cornerRadius: Theme.nowPlayingCardRadius)
        } else {
            RoundedRectangle(cornerRadius: Theme.nowPlayingCardRadius, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(Theme.nowPlayingCardTint)
        }
    }
}

/// Thin, capsule-ended track used by the seek bar and the system volume row.
///
/// Dragging updates the local thumb at display rate and reports every value
/// through `onChange`; `onCommit` fires once at the end. The two differ on
/// purpose: seeking waits for the commit while volume follows the finger.
struct ThinSlider: View {
    let value: Double
    var isEnabled = true
    let label: String
    var onChange: ((Double) -> Void)?
    var onCommit: ((Double) -> Void)?

    @State private var isDragging = false
    @State private var dragValue: Double = 0

    private var shown: Double {
        min(max(isDragging ? dragValue : value, 0), 1)
    }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let fill = width * CGFloat(shown)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Theme.nowPlayingTrackRemaining)
                    .frame(height: Theme.nowPlayingTrackHeight)
                Capsule()
                    .fill(Theme.nowPlayingTrackFill)
                    .frame(
                        width: shown > 0 ? max(fill, Theme.nowPlayingTrackHeight) : 0,
                        height: Theme.nowPlayingTrackHeight
                    )
            }
            .frame(width: width, height: proxy.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        guard isEnabled, width > 0 else { return }
                        isDragging = true
                        let next = min(max(gesture.location.x / width, 0), 1)
                        dragValue = next
                        onChange?(next)
                    }
                    .onEnded { gesture in
                        guard isEnabled, width > 0 else { return }
                        let final = min(max(gesture.location.x / width, 0), 1)
                        isDragging = false
                        dragValue = final
                        if let onCommit {
                            onCommit(final)
                        } else {
                            onChange?(final)
                        }
                    }
            )
        }
        .frame(height: Theme.nowPlayingSliderHit)
        .allowsHitTesting(isEnabled)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(Text("\(Int(shown * 100)) percent"))
        .accessibilityAdjustableAction { direction in
            guard isEnabled else { return }
            let step = 0.05
            let next: Double
            switch direction {
            case .increment: next = min(shown + step, 1)
            case .decrement: next = max(shown - step, 0)
            @unknown default: return
            }
            onChange?(next)
            onCommit?(next)
        }
    }
}

// MARK: - Section label

/// Small tracked label above a group of rows inside a screen. Uses the
/// existing secondary text colour and card title size so it introduces no new
/// visual language.
struct SectionLabel: View {
    let text: String

    var body: some View {
        Text(text)
            .font(Theme.surahMeta)
            .foregroundStyle(Theme.textSecondary)
            .tracking(0.6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Empty state (spec §10)

/// One empty-state treatment for the whole app: a symbol, a title, one line of
/// guidance. No illustration, no second colour.
struct EmptyStateView: View {
    let systemImage: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: Theme.spacingMd) {
            Image(systemName: systemImage)
                .font(.system(size: Theme.stateIconSize, weight: .light))
                .foregroundStyle(Theme.textSecondary)
            Text(title)
                .font(Theme.cardTitle)
                .foregroundStyle(Theme.textPrimary)
            Text(message)
                .font(Theme.cardSubtitle)
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 40)
        .frame(maxWidth: .infinity)
    }
}

/// The single "your search found nothing" state.
///
/// Reciters and All Surahs search the same way, so they must fail the same
/// way. `noun` is the thing the message promised to look through — the only
/// part that legitimately differs between them.
struct SearchEmptyState: View {
    let query: String
    let noun: String

    var body: some View {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        EmptyStateView(
            systemImage: "magnifyingglass",
            title: "No matches",
            message: "No \(noun) name matches \u{201C}\(trimmed)\u{201D}."
        )
    }
}

// MARK: - Pin interaction

private struct ReciterLongPress: ViewModifier {
    let action: () -> Void

    func body(content: Content) -> some View {
        content
            .onLongPressGesture(minimumDuration: 0.5, perform: action)
    }
}

extension View {
    func reciterLongPress(_ action: @escaping () -> Void) -> some View {
        modifier(ReciterLongPress(action: action))
    }
}

// MARK: - Screen background

/// Applies the OLED black background once, so no screen forgets it.
struct ScreenBackground: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(Theme.bgPrimary.ignoresSafeArea())
            .scrollContentBackground(.hidden)
    }
}

extension View {
    func screenBackground() -> some View { modifier(ScreenBackground()) }
}

// MARK: - Circular icon button (spec §7, Synced Text's four corners)

/// The translucent circle the spec's top navigation is built from: back
/// chevron, share, `AA`, and the A−/A+ size stepper all wear the same face
/// so the four corners read as one set of controls.
///
/// A glyph *or* a short text label, never both — `A−` and `A+` are text,
/// the rest are SF Symbols. The glyph is sized here, against
/// `controlDiameter`, so no screen picks its own.
struct CircleIconButton: View {
    var systemImage: String?
    var text: String?
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: Theme.controlDiameter * 0.4, weight: .semibold))
                } else if let text {
                    Text(text)
                        .font(Theme.cardTitle)
                }
            }
            .frame(width: Theme.controlDiameter, height: Theme.controlDiameter)
            .foregroundStyle(Theme.textPrimary)
            .background(
                Circle().fill(Theme.iconBackground)
            )
            .contentShape(Circle())
        }
        .buttonStyle(PressableCircleStyle())
        .accessibilityLabel(label)
    }
}

// MARK: - Ayah medallion (spec §7)

/// The small verse-number disc that closes each recited ayah.
///
/// Carried as the last item of the ayah's word flow (`AyahFlow` in
/// `ReadingView`), so it lands where the Arabic stops — the RTL end of
/// the ayah — rather than occupying a column of its own.
///
/// Deliberately quiet (`textSecondary`, hairline stroke): the Arabic is the
/// content and the number is a position marker. It brightens when the row is
/// the ayah being recited, which is the only state it has.
struct AyahMedallion: View {
    /// Disc diameter. One value, because two sizes would make the numbers
    /// look like a different component between rows.
    static let diameter: CGFloat = 28

    let number: Int
    var isCurrent = false

    var body: some View {
        Text("\(number)")
            .font(Theme.surahMeta)
            .monospacedDigit()
            .foregroundStyle(isCurrent ? Theme.textPrimary : Theme.textSecondary)
            .frame(width: Self.diameter, height: Self.diameter)
            .background(
                Circle().stroke(
                    isCurrent ? Theme.textSecondary : Theme.hairline,
                    lineWidth: 1
                )
            )
            .accessibilityHidden(true)
    }
}
