# Quran

An offline-capable Quran player for iOS. SwiftUI, CoreText, **zero third-party
dependencies**, and no paid account anywhere in the toolchain.

- **Mushaf** — Uthmani script, canonical 604-page numbering, tajweed colouring,
  adjustable text size, optional translation
- **Audio** — full-surah streaming by default, downloads for airplane mode,
  word-level synced text, auto-scroll, sleep timer
- **Library** — surah browser, reciters, bookmarks/history, share sheet
- **Widgets** — home and lock screen, with "Back to play" deep links

## Repository layout

```
Quran/
├── App/
│   ├── QuranApp.swift              # @main entry point
│   └── ContentView.swift           # root tab shell
├── Sources/
│   ├── Mushaf/                     # pages, glyph layout, tajweed legend
│   ├── Audio/                      # playback, downloads, now playing
│   ├── Bookmarks/                  # listening history
│   ├── Search/                     # surah browser
│   ├── Settings/                   # preferences and local storage
│   ├── Reciters/                   # reciter catalogue
│   └── Shared/                     # QuranCore data layer + shared UI
├── Resources/
│   ├── Assets.xcassets/            # app icon, artwork, reciter photos
│   ├── Fonts/                      # KFGQPC Uthmani Hafs v18
│   └── QuranData/                  # ayahs, tajweed, timings, page map
├── Widget/                         # WidgetKit extension
├── Tests/                          # XCTest suites
├── Scripts/                        # fetch, package, and verify tooling
├── README.md
├── CHANGELOG.md
├── LICENSE
└── .gitignore
```

`Sources/Shared/*.swift` is the pure Swift data layer (`QuranCore`); the UI in
`Sources/Shared/UI/` and the domain folders builds into the app target. That
keeps the test suite Apple-framework-free and the widget small.

## Building

The build runs on Linux against an extracted iOS SDK — no Mac and no CI. The
output is **unsigned**; Sideloadly or AltServer re-signs it with an Apple ID at
install time (a free certificate lasts 7 days, so re-sideload weekly).

One-time setup: an Xcode `.xip` on disk and the Swift 6.4 `-ios` toolchain.
Use the plain toolchain and the SDK's `os`/`dispatch` stub headers break the
iOS build.

```bash
python3 Scripts/extract_sdk.py /path/to/Xcode.xip .ios-sdk
python3 Scripts/patch_sdk.py  .ios-sdk/Xcode.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS.sdk
python3 Scripts/recover_stubs.py
python3 Scripts/extract_clangrt.py /path/to/Xcode.xip

export SWIFT_TOOLCHAIN=~/.local/share/swift-6.4.0/swift-6.4.0-RELEASE-ubuntu26.04-ios
bash Scripts/build_ipa.sh \
  "$PWD/.ios-sdk/Xcode.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS.sdk"
```

Install the resulting `QuranPlayer.ipa` with Sideloadly. Release IPAs are named
`Quran App V<number>.ipa` and are deliberately not committed.

## Tests

```bash
bash Scripts/linux-test.sh                    # full suite
bash Scripts/linux-test.sh --filter MushafTests
bash Scripts/parse-check.sh $(find App Sources -name '*.swift')
bash Scripts/design-gate.sh                   # design-token and a11y checks
```

Nine legacy audio-timing tests fail until timing data is fetched for the two
reciters that are still 404 upstream; the Mushaf and data-loader suites pass.

## Data and attribution

Ayah text, canonical page numbers and reciter metadata come from the
[AlQuran Cloud API](https://alquran.cloud/api); tajweed segments from
[quran.com](https://quran.com). The bundled face is KFGQPC Uthmanic Script
Hafs v18, redistributed unmodified with its notice in `Resources/Fonts/`.

No credentials, API keys or signing material are stored in this repository.

## Downloads

Publishing a new build is one step after the IPA exists in Downloads:

```bash
python3 Scripts/release.py 34
```

Signed-ready IPAs live in [`Releases/`](Releases/README.md). They are unsigned
by design and are re-signed by Sideloadly or AltServer at install time.
