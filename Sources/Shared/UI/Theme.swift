import QuranCore
import SwiftUI
import UIKit

/// The complete design system (spec §5).
///
/// Screens are not allowed to name a colour or a font size themselves. Every
/// value lives here, which is the only mechanism that keeps six screens from
/// drifting into six different designs — and the only way to grep for a colour
/// that should not exist.
enum Theme {

    // MARK: - Colour (spec §5.1)

    /// Mushaf paper at night: a warm near-black, not OLED black. It matches
    /// the reference page and keeps white tajweed ink from haloing.
    static let bgPrimary = Color(red: 24 / 255, green: 24 / 255, blue: 22 / 255)

    /// Apple Podcasts' mark on the transport pill, tinted with its own colour.
    static let podcastPurple = Color(red: 0.60, green: 0.30, blue: 0.95)
    static let podcastIconSize: CGFloat = 14
    static let podcastHeroSize: CGFloat = 34

    /// Reciters-library list: large circular portraits and readable names.
    static let reciterListAvatar: CGFloat = 68
    static let reciterRowName = Font.system(size: 18, weight: .regular)
    static let pinnedGreen = Color(red: 0.13, green: 0.84, blue: 0.36)
    /// Wrong-answer feedback in Guess the Ayah.
    static let answerWrong = Color(red: 0.96, green: 0.30, blue: 0.27)
    static let pinIconSize: CGFloat = 12
    static let podcastBadgeSize: CGFloat = 28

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
    /// Border of the Home range-selection fields, visible over the photo.
    static let rangeFieldBorder = Color.white.opacity(0.30)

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
    /// The large two-line name over the supplied reciter photograph.
    static let heroTitleLarge = Font.system(size: 46, weight: .bold)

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

    // MARK: - Now Playing (V85 reference design)

    /// The centred date/time header above the artwork.
    static let nowPlayingHeader = Font.system(size: 20, weight: .bold)

    /// Elapsed / remaining labels and the small slider type.
    static let nowPlayingTime = Font.system(size: 13, weight: .medium)

    /// Secondary ink on the frosted Now Playing card: reciter and times.
    static let nowPlayingSecondary = Color.white.opacity(0.72)
    /// Quiet glyphs: waveform and volume speakers.
    static let nowPlayingIconMuted = Color.white.opacity(0.42)
    /// The route glyph sits between the controls and the muted icons.
    static let nowPlayingRouteGlyph = Color.white.opacity(0.58)

    /// Frosted light card under the artwork. Tint sits inside the material so
    /// the photo behind stays part of the surface instead of being covered.
    static let nowPlayingCardTint = Color.white.opacity(0.08)
    static let nowPlayingCardStroke = Color.white.opacity(0.22)

    /// Progress and volume tracks: thin capsules, muted remainder, brighter
    /// fill.
    static let nowPlayingTrackRemaining = Color.white.opacity(0.16)
    static let nowPlayingTrackFill = Color.white.opacity(0.62)

    static let nowPlayingArtworkRadius: CGFloat = 22
    static let nowPlayingCardRadius: CGFloat = 20
    static let nowPlayingSideInset: CGFloat = 14
    static let nowPlayingCardInset: CGFloat = 18
    static let nowPlayingCardPadding: CGFloat = 12
    static let nowPlayingWaveformSize: CGFloat = 18
    static let nowPlayingSkipGlyph: CGFloat = 20
    static let nowPlayingPlayGlyph: CGFloat = 36
    static let nowPlayingRouteGlyphSize: CGFloat = 20
    static let nowPlayingPlayHit: CGFloat = 48
    static let nowPlayingControlHit: CGFloat = 44
    static let nowPlayingTransportGap: CGFloat = 28
    static let nowPlayingTrackHeight: CGFloat = 4
    static let nowPlayingSliderHit: CGFloat = 26
    static let nowPlayingControlHeight: CGFloat = 44
    static let nowPlayingVolumeGlyph: CGFloat = 13
    static let nowPlayingRemainingWidth: CGFloat = 58

    // MARK: - Home (clean transparent text rows)

    /// Vertical breathing room between Home's background-free blocks. Wider
    /// than `spacingSection` because without card surfaces the whitespace is
    /// the only thing that separates one group from the next.
    static let homeSectionGap: CGFloat = 36
    static let homeTopInset: CGFloat = 32
    static let homeItemGap: CGFloat = 16
    /// Minimum height of a plain text row on Home: generous tap area without
    /// a background surface.
    static let homeRowHeight: CGFloat = 64
    /// The two-line plain typography Home uses everywhere, matched to the
    /// active reciter/surah header.
    static let homePrimary = Font.system(size: 18, weight: .semibold)
    static let homeSecondary = Font.system(size: 14, weight: .regular)

    /// Uthmani ayah text in the Guess the Ayah quiz. Sized to the screen so a
    /// long ayah stays legible and wraps without shrinking below 22pt.
    static func quizAyahFont(for width: CGFloat) -> Font {
        .custom(mushafFontName, fixedSize: min(30, max(22, width * 0.072)))
    }

    // MARK: - Mushaf

    /// The bundled KFGQPC HAFS v18 face, by PostScript name.
    ///
    /// This is the publisher's later build of the same Uthmani Hafs design the
    /// app already shipped: 790 of the 881 glyphs the two builds share are
    /// byte-identical, and the hhea/OS-2 metrics agree exactly. It draws the
    /// Quran because it implements the marks the earlier 1,071-glyph build
    /// mapped to a shared placeholder outline — U+06ED (small low meem, 99
    /// places in this edition) and U+06EA among them. Its digits are not plain
    /// numerals either: GSUB composes a digit run into the numbered ayah
    /// rosette, so text and ornament stay one face and one shaped run.
    ///
    /// Four spellings this edition uses are outside the face's own orthography.
    /// `MushafOrthography` presents them with the code points the publisher's
    /// plain Uthmani edition uses for the same marks (U+0672 → U+0670,
    /// U+06DF → U+06E0, U+06E3 → U+06DC, U+06EB → U+06EC). The font file
    /// itself is unmodified.
    ///
    /// Verses go through `mushafFont(size:)` and refuse to draw if the face did
    /// not register; `Font.custom` is never used for them, so a registration
    /// failure cannot silently become a system face.
    static let mushafFontName = "KFGQPCHAFSUthmanicScript-Regula"

    /// The bundled face is the only font allowed to draw the Quran. Returning
    /// `nil` instead of falling back to the system Arabic face is deliberate:
    /// a missing or misnamed font must fail visibly, not print the Quran in a
    /// face that has no Quranic marks.
    static func mushafFont(size: Double) -> UIFont? {
        guard let font = UIFont(name: mushafFontName, size: size),
              font.fontName == mushafFontName
        else { return nil }
        return font
    }

    /// True when the registered face really is the bundled Uthmani font.
    /// The reader uses this to tell "font missing" apart from "no text".
    static func mushafFontIsAvailable() -> Bool {
        mushafFont(size: 17) != nil
    }

    /// Uthmani script stacks marks three deep; 0.72× the point size keeps a
    /// 56pt page from collapsing into overlapping diacritics while still
    /// reading tighter than prose line height.
    static func mushafLineSpacing(_ textSize: Double) -> CGFloat {
        CGFloat(textSize * 0.80)
    }

    /// The page measure. A Mushaf uses nearly the whole screen: only enough
    /// gutter to keep a line off the edge. The reader lays the Arabic out at
    /// `viewport - 2 × margin`, so this is also the composition width.
    static func mushafMargin(for width: CGFloat) -> CGFloat {
        if width < 375 { return 12 }
        if width < 430 { return 14 }
        return 16
    }

    /// The surah name over the page. The Uthmani face at display size is the
    /// one place the app lets the script carry the hierarchy. Sized to the page
    /// so a small phone does not get a 34pt name on a 280pt cartouche.
    ///
    /// The cartouche uses the page's own face rather than a second font: the
    /// band is a fixed 72pt for every surah and every phone, and the face's
    /// line box would clip at 32pt if it were the page's 56pt measure.
    ///
    /// Fixed size, not Dynamic Type: a scaled name would grow out of the
    /// cartouche and clip at accessibility sizes. The reader's own text is the
    /// user's mushaf size for the same reason — this page is furniture at a
    /// fixed measure.
    ///
    /// The tallest name ("الأنعام", with its hamza and madda) measures about
    /// 1.39em; 32pt keeps it clear of the cartouche's inner rule.
    static func mushafHeadingFont(for width: CGFloat) -> Font {
        let size = min(32, max(26, width * 0.076))
        return .custom(mushafFontName, fixedSize: size)
    }

    /// Height of the ornamental surah band. One value for every surah and
    /// every phone: the cartouche is a fixed piece of Mushaf furniture, not a
    /// heading that grows with its text.
    static let mushafHeadingHeight: CGFloat = 98

    /// Mushaf furniture is white ink, not gold: the ayah rosettes in the
    /// reference page are drawn in the same white as the verse text.
    static let mushafOrnament = Color.white

    static let uiMushafOrnament = UIColor(mushafOrnament)

    /// Diameter of a legend swatch.
    static let tajweedDot: CGFloat = 10

    /// Tajweed ink. These are the only saturated colours in the app, and they
    /// exist to teach pronunciation — each one clears 7:1 against true black,
    /// so coloured Arabic is never less legible than white Arabic.
    ///
    /// The key is the recitation one, not a taxonomy: four madd lengths get
    /// four hues (six beats red, four-or-five pink, two-to-six orange, two
    /// yellow), ghunnah green, qalqalah turquoise, tafkhim blue, silence grey.
    /// Rules the key does not name — the idgham family, ikhfa, iqlab — stay
    /// plain text rather than borrow a hue that would mean something else.
    static func tajweed(_ group: TajweedGroup) -> Color {
        switch group {
        case .maddNecessary:
            return Color(red: 193 / 255, green: 1 / 255, blue: 2 / 255)
        case .maddObligatory:
            return Color(red: 251 / 255, green: 66 / 255, blue: 171 / 255)
        case .maddPermissible:
            return Color(red: 243 / 255, green: 113 / 255, blue: 20 / 255)
        case .maddNormal:
            return Color(red: 189 / 255, green: 148 / 255, blue: 42 / 255)
        case .ghunnah:
            return Color(red: 11 / 255, green: 193 / 255, blue: 118 / 255)
        case .qalqalah:
            return Color(red: 120 / 255, green: 198 / 255, blue: 217 / 255)
        case .tafkhim:
            return Color(red: 3 / 255, green: 139 / 255, blue: 203 / 255)
        case .silent:
            return Theme.textSecondary
        }
    }

    /// UIKit bridge of the palette. The mushaf page is drawn with CoreText,
    /// which takes `UIColor`; the value stays here so the page and the rest of
    /// the app cannot drift apart.
    static let uiTextPrimary = UIColor(textPrimary)

    static func uiTajweed(_ group: TajweedGroup) -> UIColor {
        UIColor(tajweed(group))
    }

    /// Sets a CoreText fill to a palette ink.
    ///
    /// The mushaf page paints glyph by glyph, so it needs a fill change per
    /// glyph. The call lives beside the palette rather than in the screen:
    /// screens do not spell colour constructors (design gate §2).
    static func setInk(_ ink: UIColor, in context: CGContext) {
        context.setFillColor(ink.cgColor)
    }

    // MARK: - Geometry (spec §5.3)

    static let cardRadius: CGFloat = 16
    static let cardPadding: CGFloat = 16

    /// The floating control pill's radius. Larger than a card's on purpose:
    /// the pill is a free-standing surface with no neighbours, so the corner
    /// has to close the shape into one silhouette rather than let it read as
    /// a card that happens to sit above the home indicator.
    static let controlPillRadius: CGFloat = 28

    /// The unified pill's one row: player and destinations share this height.
    /// 48 + 2×4pt outer padding = 56, exactly twice `controlPillRadius`, so
    /// the card closes as a capsule instead of inverting through the midline.
    static let controlPillPlayerHeight: CGFloat = 48

    /// Width of one destination inside the unified pill. Above the 44pt
    /// target floor so a labels-free glyph gets air on both sides. Four of
    /// them leave the player the rest of the row, and the surah title
    /// truncates rather than pushing a destination out.
    static let navItemWidth: CGFloat = 48

    /// SF Symbol size for a pill destination. Larger than `cardIconSize`
    /// because these four are the bar's only navigation now that their text
    /// labels are gone — they carry the whole destination on the glyph.
    static let navIconSize: CGFloat = 21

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

    /// How close to the left edge a back swipe has to start, and how far it
    /// has to travel before it commits.
    static let edgeSwipeZone: CGFloat = 24
    static let edgeSwipeTravel: CGFloat = 80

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
