import QuranCore
import SwiftUI

/// The complete design system (spec §5).
///
/// Screens are not allowed to name a colour or a font size themselves. Every
/// value lives here, which is the only mechanism that keeps six screens from
/// drifting into six different designs — and the only way to grep for a colour
/// that should not exist.
enum Theme {

    // MARK: - Colour (spec §5.1)

    /// True OLED black. The screen is off where the app is black; there is no
    /// gradient anywhere on a list or reading screen.
    static let bgPrimary = Color.black

    /// Frosted-glass card tint, laid over `.ultraThinMaterial` so the card
    /// blurs what is behind it as well as being tinted.
    static let bgCard = Color(red: 28 / 255, green: 26 / 255, blue: 24 / 255, opacity: 0.72)

    static let textPrimary = Color.white
    static let textSecondary = Color(red: 160 / 255, green: 160 / 255, blue: 165 / 255)

    /// Translucent circular button backgrounds (spec §5.1 `icon.bg`).
    static let iconBackground = Color.white.opacity(0.14)

    /// Inner pill buttons (spec §5.3).
    static let pillBackground = Color.white.opacity(0.10)

    /// Scrubber remainder (spec §5.3: "2pt translucent grey").
    static let trackRemaining = Color.white.opacity(0.24)

    /// Hairline between a card and the black behind it, so a very dark card
    /// still has a defined edge.
    static let hairline = Color.white.opacity(0.08)

    /// The only accent colour in the app. White on `bgPrimary` is 21:1.
    /// Purple and blue-purple gradients are explicitly excluded by spec §5.1.
    static let accent = Color.white
    /// Fill for the spoken-word chip on Synced Text — white at 16% over the
    /// black background, so text on the chip (and the chip's own contrast
    /// against the row) still clears WCAG AA comfortably.
    static let accentMuted = Color.white.opacity(0.16)

    /// Now Playing's hero fades to a dark earthy brown, not pure black — this
    /// is what makes the glass cards read as tinted rather than grey.
    static let heroVignette = Color(red: 36 / 255, green: 26 / 255, blue: 18 / 255)

    // MARK: - Type (spec §5.2)

    static let nowPlayingTitle = Font.system(size: 20, weight: .bold)
    static let nowPlayingReciter = Font.system(size: 16, weight: .regular)
    static let cardTitle = Font.system(size: 15, weight: .semibold)
    static let cardSubtitle = Font.system(size: 13, weight: .regular)
    static let timestamp = Font.system(size: 11, weight: .regular)
    static let surahName = Font.system(size: 16, weight: .semibold)
    static let surahMeta = Font.system(size: 13, weight: .regular)

    /// The percentage on the Khatma card. Spec §4 fixes the card's structure
    /// but not its numeral; this is the largest size that sits inside a
    /// 16pt-padded card without competing with the Now Playing title.
    static let metric = Font.system(size: 24, weight: .bold)

    /// The name laid over a full-bleed hero. Bigger than a card title because
    /// it carries a photograph behind it, but a fixed size rather than
    /// `.largeTitle` because this app's whole scale is fixed — one Dynamic Type
    /// role would make a single screen resize while every other stays put.
    static let heroTitle = Font.system(size: 28, weight: .bold)

    /// SF Symbol size leading a glass card. Not part of the type scale — it is
    /// a glyph, not text — but it has to be one value, or every card reads as
    /// a slightly different component across screens.
    static let cardIconSize: CGFloat = 18

    /// SF Symbol size for an empty or failed state's single glyph.
    static let stateIconSize: CGFloat = 28

    /// Card 2's translation preview: spec §6 fixes it at 14pt regular white,
    /// one point above `cardSubtitle` so a block of prose reads as content
    /// rather than as metadata.
    static let translation = Font.system(size: 14, weight: .regular)

    // MARK: - Bottom bar

    /// The tab glyph and its caption. One size each rather than per-tab
    /// overrides: four destinations are one component, and the selected state
    /// is communicated by colour alone — the way the system tab bar does it.
    static let tabIcon = Font.system(size: 20, weight: .regular)
    static let tabLabel = Font.system(size: 10, weight: .semibold)

    /// Row height of the tab strip. 44 is the minimum target; 50 gives the
    /// 20pt glyph and 10pt caption room to breathe without stretching the bar
    /// that already sits above the home indicator.
    static let tabRowHeight: CGFloat = 50

    // MARK: - Mushaf

    /// The bundled Amiri Quran face. `Font.custom` falls back to the system
    /// face if registration ever fails, so a missing font degrades to plain
    /// but readable text instead of an empty page.
    static let mushafFontName = "AmiriQuran-Regular"

    /// Reading size in points. Unlike Synced Text there is no word chip to
    /// wrap, so one value drives the whole page.
    static func mushafTextSize(_ textSize: Double) -> Font {
        .custom(Theme.mushafFontName, size: textSize)
    }

    /// Uthmani script stacks marks three deep; 0.72× the point size keeps a
    /// 56pt page from collapsing into overlapping diacritics while still
    /// reading tighter than prose line height.
    static func mushafLineSpacing(_ textSize: Double) -> CGFloat {
        CGFloat(textSize * 0.72)
    }

    /// The surah name over the page. Amiri Quran at display size is the one
    /// place the app lets the script carry the hierarchy.
    static let mushafHeaderArabic = Font.custom(Theme.mushafFontName, size: 34)

    /// The surah name in a list row: the same face, sized to sit beside a
    /// 15pt Latin title rather than above it.
    static let mushafListArabic = Font.custom(Theme.mushafFontName, size: 22)

    /// Diameter of a legend swatch.
    static let tajweedDot: CGFloat = 10

    /// Tajweed ink. These are the only saturated colours in the app, and they
    /// exist to teach pronunciation — each one clears 7:1 against true black,
    /// so coloured Arabic is never less legible than white Arabic.
    ///
    /// Seven groups, not seventeen rules: every idgham variant shares teal and
    /// every madd variant shares gold, because a page with seventeen hues is
    /// decoration rather than a key.
    static func tajweed(_ group: TajweedGroup) -> Color {
        switch group {
        case .madd:
            return Color(red: 0.95, green: 0.76, blue: 0.42)
        case .ghunnah:
            return Color(red: 0.56, green: 0.84, blue: 0.60)
        case .idgham:
            return Color(red: 0.46, green: 0.80, blue: 0.78)
        case .ikhfa:
            return Color(red: 0.95, green: 0.68, blue: 0.47)
        case .iqlab:
            return Color(red: 0.92, green: 0.58, blue: 0.62)
        case .qalqalah:
            return Color(red: 0.58, green: 0.72, blue: 0.96)
        case .silent:
            return Theme.textSecondary
        }
    }

    // MARK: - Geometry (spec §5.3)

    static let cardRadius: CGFloat = 16
    static let cardPadding: CGFloat = 16

    /// Horizontal inset of a capsule's face — the pill rows, and the inline
    /// pill buttons. One value rather than five, because a capsule that has
    /// been nudged to 15 in one place and left at 14 in the other four stops
    /// reading as the same component. Deliberately not on the spacing scale:
    /// this is a component's internal padding, like `cardPadding`, not a gap.
    static let pillInset: CGFloat = 14

    /// Outer four controls.
    static let controlDiameter: CGFloat = 48

    /// Centre play/pause — deliberately the largest thing on the screen.
    static let playDiameter: CGFloat = 64

    static let scrubberElapsed: CGFloat = 4
    static let scrubberRemaining: CGFloat = 2
    static let scrubberThumb: CGFloat = 14

    // MARK: - Spacing

    static let spacingXs: CGFloat = 4
    static let spacingSm: CGFloat = 8
    static let spacingMd: CGFloat = 12
    static let spacingScreen: CGFloat = 16
    static let spacingSection: CGFloat = 24

    // MARK: - Synced text (spec §7)

    /// Reading size, in points. `textSize` is the persisted value (§7 `AA`),
    /// clamped 18...44 by `SettingsStore.sanitized`.
    static func syncedTextSize(_ textSize: Double) -> Font {
        .system(size: textSize, weight: .regular)
    }

    /// §7: "generous line height so diacritics never overlap". 1.9× at the
    /// smallest size still clears the tall alef-lam-hamza stack; it grows with
    /// the text so a 44pt ayah is not cramped. This is the first token in the
    /// app that is *user* mutable, so it cannot be a stored constant.
    static func syncedLineSpacing(_ textSize: Double) -> CGFloat {
        CGFloat(textSize * 0.9)
    }
}
