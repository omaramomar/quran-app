# Stage 2 — Player UI

Spec: `docs/superpowers/specs/2026-09-25-quran-audio-player-design.md`
Predecessor: `docs/superpowers/plans/2026-09-25-stage-1-foundation.md` (delivered, 79/79 green)

Delivers per spec §13: **Home, Reciters, Reciter detail, All Surahs, Settings shell,
Now Playing, mini-player** — plus the playback engine that makes them real.

## 0. The verification constraint

This machine has no Xcode. SwiftUI/UIKit/AVFoundation cannot be type-checked here, so the
stage is split by *how much each piece can be verified locally*:

| Layer | Verified by |
|---|---|
| `Sources/QuranCore/**` | `Scripts/linux-test.sh` — compiles and runs real tests |
| `App/**/*.swift` | `Scripts/parse-check.sh` — `swift-frontend -frontend -parse` (syntax only), plus review, plus CI |
| Project wiring | YAML schema + CI `xcodegen` run |

**Rule: no business logic in `App/`.** Every decision that can be made in `QuranCore` is made
there, so the untypecheckable layer stays a thin projection. This is the only honest response
to not being able to compile the UI before the user plugs in a phone.

`ImportGuardTests` (Stage 1) keeps `Core` free of UIKit/AVFoundation/SwiftUI/Combine, which is
what makes the left column runnable at all.

## 1. Core additions

All new files are Foundation-only and covered by tests in the same commit.

### 1.1 `QuranBundleLoader`

Owns the bundled `QuranData/` directory.

```swift
public final class QuranBundleLoader: @unchecked Sendable {
    public init(directory: URL) throws            // throws LoadError
    public static func locate(in resourceURL: URL) -> URL?

    public var chapters: [Surah]                  // 114, ordered
    public var reciters: [Reciter]                // 11

    public func verses(chapter: Int) -> [String]              // 0-based, len == versesCount
    public func translation(chapter: Int) -> [String]         // 0-based
    public func ayahText(chapter: Int, ayah: Int) -> String   // 1-based ayah

    public func timings(reciter: Int, chapter: Int) -> SurahTimings?   // lazy + cached
    public func audioURL(reciter: Int, chapter: Int) -> URL?
    public func durationsByChapter(reciter: Int) -> [Int: Int]         // cached
    public func totalDurationMs(reciter: Int) -> Int
}
```

Decisions:

- **`locate(in:)` probes two layouts** — `resourceURL/QuranData/chapters.json`, then
  `resourceURL/chapters.json`. XcodeGen may emit a folder reference *or* flatten the JSON into
  the bundle root; either way the app must find it. This is deliberate belt-and-braces for a
  build path that cannot be run locally.
- **Timings load lazily per reciter** behind an `NSLock` (marked `@unchecked Sendable` because
  the only mutable state is that cache). Eager would cost ~10 MB resident for data that is only
  needed for the selected reciter.
- Every chapter lookup clamps to a valid `1...114` and returns `[]`/`nil` rather than trapping —
  a bad id must degrade, not crash the sideloaded build.

### 1.2 `SettingsStore`

File-backed JSON (`settings.json`) rather than `UserDefaults`, so it round-trips in tests on
Linux with no suite-name surprises.

```swift
public struct Settings: Codable, Equatable, Sendable {
    public var reciterID: Int
    public var rate: Double              // one of PlaybackRules.rates
    public var repeatMode: RepeatMode    // off | chapter
    public var textSize: Double          // Stage 3 uses it
    public var sleepMinutes: Int?        // nil = off; Stage 4 adds "until time"
    public var sleepDeadline: Date?      // survives relaunch
    public var resumeChapter: Int        // §10: restore, never autoplay
    public var resumeMs: Int
}

public enum SettingsStore {
    public static let `default`: Settings
    public static func load(from url: URL) -> Settings   // missing/corrupt → .default
    public static func save(_ s: Settings, to url: URL) throws
}

public enum PlaybackRules {
    public static let rates: [Double] = [0.75, 1.0, 1.25, 1.5]
    public static func nextChapter(after: Int) -> Int    // 114 wraps to 1
    public static func sanitized(rate: Double) -> Double // unknown → 1.0
}
```

`repeatMode` ships as `off | chapter` only — `ayahRange` needs the Synced Text selection UI
(Stage 3), and a mode with no way to set it is a dead control.

### 1.3 `DownloadManifest`

The persistent half of spec §3.5 and §10's corrupt-file rule.

```swift
public struct DownloadManifest: Codable, Equatable, Sendable {
    public mutating func record(reciter: Int, chapter: Int, bytes: Int)
    public mutating func remove(reciter: Int, chapter: Int)
    public func state(reciter: Int, chapter: Int) -> DownloadState?  // .downloaded(bytes:)
    public func totalBytes(reciter: Int) -> Int
    public var totalBytes: Int
    public func integrityProblem(reciter: Int, chapter: Int, actualBytes: Int) -> String?
}
```

`integrityProblem` returns `nil` when the file on disk matches the recorded byte length and a
human-readable reason otherwise — the caller deletes the file and re-queues (§10). Storage
totals come from here, never from walking the directory.

### 1.4 `History.Entry` gains `reciter`

Spec §3.6 defines the tuple as `(chapter, reciter, seconds, localDate)`; Stage 1 omitted
`reciter`. Home's Recently-listened grid needs a reciter thumb, so the field is added now with
`reciter: Int = 0` in the memberwise init — every existing test call site keeps compiling, and
a new test asserts it round-trips.

### 1.5 `History.recent(_:limit:)`

```swift
public struct RecentItem: Equatable, Sendable {
    public let chapter: Int
    public let reciter: Int
    public let seconds: Int   // total for that chapter
    public let last: Date     // most recent listen
}
public static func recent(_ log: [Entry], limit: Int) -> [RecentItem]
```

Distinct chapters, most recently heard first. Home renders this as the 2×2 grid.

## 2. Project wiring

### 2.1 `project.yml` (XcodeGen)

- One app target `QuranPlayer`, iOS 17.0, bundle id `com.quranplayer.app`.
- `sources: [App, {path: QuranData, type: folder}]` — folder reference so the directory
  survives into the bundle; §1.1's probe covers the alternative.
- Local package dependency on the repo root (`path: .`) for `QuranCore`.
- `CODE_SIGNING_ALLOWED=NO` is a CI flag, not a project setting; the project still declares
  `DEVELOPMENT_TEAM: ""` and `CODE_SIGN_STYLE: Automatic` so Sideloadly can re-sign.
- Info.plist properties: `UIBackgroundModes: [audio]` (§3.4), `UIRequiresFullScreen`,
  launch storyboard omitted in favour of a plain black background (OLED).

### 2.2 CI workflow

`.github/workflows/build.yml`: macOS runner, `brew install xcodegen`, `swift test` (the same
Core suite that passes locally), `xcodegen generate`, `xcodebuild` with
`CODE_SIGNING_ALLOWED=NO`, zip `Payload/*.app` → `QuranPlayer.ipa`, upload artifact.
`fetch_data.py` does **not** run in CI — the dataset is committed (§11).

## 3. App architecture

```
QuranPlayerApp
└── AppEnvironment (@MainActor ObservableObject)   // loader, settings, engine, downloads, history
    └── RootView
        ├── NavigationStack per tab → screen.safeAreaInset(.bottom) { MiniPlayer }
        ├── TabView: Home / Reciters / Settings
        └── .fullScreenCover(NowPlaying) + .sheet(SyncedText)
```

**Why `safeAreaInset` and not a ZStack overlay:** the mini-player must float *above* the system
tab bar and inset scroll content on every screen including Synced Text. Applying it once per
tab's `NavigationStack` in `RootView` gets both behaviours from one call site instead of
duplicating padding math across six screens.

**Single position stream (§3.2).** `AVPlayer`'s periodic time observer is the *only* place
`currentTime()` is ever read. It writes into one `AsyncStream<PlaybackTick>` whose single
consumer updates the engine's `@Published` projection; the mini-player, scrubber, elapsed label
and (Stage 3) highlighted ayah all read that projection. No consumer touches the player.

### 3.1 PlaybackEngine

`@MainActor final class PlaybackEngine: ObservableObject`.

| Published | Meaning |
|---|---|
| `chapter` / `reciter` | what is loaded |
| `isPlaying`, `isBuffering` | transport |
| `positionMs`, `durationMs` | from the single stream |
| `currentAyah` | `TimingLookup.ayah(atMs:in:)` — already Linux-tested |
| `rate`, `repeatMode`, `sleepRemainingMs` | controls |
| `errorMessage` | §10 inline `Retry`, never a reset |

Behaviours: end of chapter → `PlaybackRules.nextChapter`; repeat chapter → re-seek to start;
zero-tolerance seeks (§3.3); `AVAudioSession .playback` activated on first play only;
`MPNowPlayingInfoCenter` + `MPRemoteCommandCenter` registered once.

### 3.2 AudioSource and DownloadManager

`AudioSource` resolves local file → manifest-verified → streaming URL. `DownloadManager` is a
background `URLSession` keyed by `(reciter, chapter)`, emits `DownloadState.Event`s that go
through the already-tested state machine, moves completed files to
`Application Support/Audio/{reciter}/{n}.mp3`, then records bytes in the manifest.

## 4. Design system (`App/Design/Theme.swift`)

Implemented exactly from spec §5 — no invented tokens.

| Token | Value |
|---|---|
| `bg.primary` | `Color.black` |
| `bg.card` | `Color(28,26,24,0.72)` over `.ultraThinMaterial` |
| `text.primary` / `text.secondary` | `#FFFFFF` / `#A0A0A5` |
| `icon.bg` | white 0.14 |
| `accent` | white only — no purple, no blue gradient anywhere |
| Glass radius / padding | 16 / 16 |
| Control circles | 48 outer, 64 play |
| Scrubber | 4pt white elapsed, 2pt grey remaining, 14pt thumb |

`HeroImage` (§5.4): `reciters/{id}.jpg` if bundled, else a per-reciter **seeded** dark gradient
+ geometric motif. The vignette is identical either way so photos drop in later with no layout
change. This is the shipping state, not a placeholder.

## 5. Tasks

| # | Task | Gate |
|---|---|---|
| 1 | `History.Entry.reciter` + `History.recent` | `linux-test.sh` |
| 2 | `QuranBundleLoader` | `linux-test.sh` (asserts over the real shipped JSON) |
| 3 | `SettingsStore` + `PlaybackRules` | `linux-test.sh` |
| 4 | `DownloadManifest` | `linux-test.sh` |
| 5 | `project.yml`, `Info.plist`, CI workflow | YAML parse + review |
| 6 | `Theme` + `Components` + `AppEnvironment` + `Router` | `parse-check.sh` |
| 7 | `PlaybackEngine`, `AudioSource`, `DownloadManager` | `parse-check.sh` |
| 8 | `RootView`, `MiniPlayerView`, `QuranPlayerApp` | `parse-check.sh` |
| 9 | Now Playing | `parse-check.sh` + design review |
| 10 | Home, Reciters, Reciter detail, All Surahs, Settings | `parse-check.sh` + design review |
| 11 | Full Core suite + parse gate + independent review | all green |

## 6. Not in this stage

Synced Text, `AA` sizing, share, word highlight, widgets (Stage 3). Streak, Activity,
Most Listened, khatma target editing (Stage 4). Home's Khatma card and the
Timed Listening picker ship here because both have a working default — total mushaf duration
of the active reciter — and both read from Core that already exists.

**Amended while building:** the `Listed / Not Yet` segment on All Surahs moves *into*
Stage 2 for exactly the same reason — `History.isListed` and `durationsMsByChapter` are
both written and tested, and an All Surahs screen without it is not the screen §4
describes. Everything else above stays deferred.

## 7. Definition of done

1. `Scripts/linux-test.sh` green (Stage 1's 79 plus the new tests).
2. `Scripts/parse-check.sh` clean over every file in `App/`.
3. Import guard still reports zero Apple frameworks under `Sources/`.
4. `grep` for dangling symbols: every type referenced in `App/` exists in `App/` or `QuranCore`.
5. No colour outside §5.1's table appears in `App/`.
6. Independent review of the diff; legitimate findings fixed and re-verified.
