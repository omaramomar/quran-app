# Stage 3 — Synced Text, word segments, Now Playing cards, text size, widgets

**Spec:** `docs/superpowers/specs/2026-09-25-quran-audio-player-design.md`
**Plan sources:** §2.2 (payload budget), §2.1(4) (segment landmines), §2.3 (tafsir unavailable),
§4 (screen inventory), §6 (Now Playing cards), §7 (Synced Text), §9 (widgets), §13 (stages).

Written with the writing-plans skill. Stage 2 delivered every screen except the reading
view and the two Now Playing pill buttons; this plan closes §13's Stage 3 row.

## Header

**Why:** the app can play a surah but has no way to *read* it. The reading view is the
screen §7 defines in full — it is the reason word-level timing data exists.

**What must be true:**

1. Arabic Uthmani text scrolls itself to follow playback; the current ayah is centred.
2. The current word is highlighted while its reciter speaks it, for the reciter whose
   segments are bundled.
3. A manual scroll never fights the user; only a *new ayah* takes control back.
4. `AA` changes the reading size from both the reading view and Settings, persistently.
5. The current ayah can be shared as text.
6. Card 1 and Card 2 on Now Playing both work (§6).
7. A widget ships as a second target.
8. Linux suite stays green; `Scripts/parse-check.sh` stays clean.

**Measured constraint (§2.2):** word segments for *every* reciter are ~30 MB — over the
25 MB budget on their own. §2.2 already decided this: *"Word segments, per reciter | ~3 MB |
✅ default reciter; others on demand."* This plan bundles segments for **the default
reciter only** (the first id in `QuranData/reciters.json`, which is what
`SettingsStore.sanitized` falls back to) and every other reciter falls back to ayah-level
highlight. "Others on demand" is a later stage, not this one.

**Rejected alternative — a `ReadingFollow` state machine.** The natural reading of §7 is a
`following` flag with three transitions. Working it through: auto-scroll only needs to fire
when the ayah *changes*, and `onChange(of: engine.currentAyah)` already fires only on change.
So the state machine collapses to "scroll when the ayah number changes" plus a pill that is
visible whenever the shown ayah differs from the live one. No type, no transitions, nothing
to test that `TimingLookup.ayah` does not already cover.

## File structure

**Pipeline** (Python, testable here)

| File | Change |
|---|---|
| `Scripts/fetch_data.py` | Collect word segments; write `QuranData/segments.json` |
| `Scripts/test_fetch_data.py` | Tests for segment stripping, validation, reciter selection |

**Core** (Linux-testable)

| File | Change |
|---|---|
| `Sources/QuranCore/Models.swift` | Add `WordSegments` |
| `Sources/QuranCore/QuranDataSource.swift` | `segments(from:)` |
| `Sources/QuranCore/QuranBundleLoader.swift` | `wordSegments(reciter:chapter:)`, lazy + cached |
| `Tests/QuranCoreTests/QuranDataSourceTests.swift` | Segment decode cases |
| `Tests/QuranCoreTests/QuranBundleLoaderTests.swift` | Reciter mismatch, absent file, chapter lookup |
| `Tests/QuranCoreTests/TimingLookupTests.swift` | `wordIndex` coverage: containment, restart, overlap |

**App**

| File | Change |
|---|---|
| `App/Screens/ReadingView.swift` | **New.** §7 in full |
| `App/Screens/NowPlayingView.swift` | Card 1 / Card 2 with working pills |
| `App/Screens/SettingsView.swift` | Text size section (§4 "reciter, text size, about") |
| `App/Support/AppEnvironment.swift` | Reading presentation state, `openReading()`, text size |
| `App/Support/ShareCard.swift` | **New.** `UIActivityViewController` bridge |
| `App/Design/Theme.swift` | `syncedTextSize(_:)`, `syncedLineSpacing(_:)` |
| `App/Design/Components.swift` | `CircleIconButton` (nav circles), `AyahMedallion` |

**Widgets**

| File | Change |
|---|---|
| `Widget/QuranWidget.swift` | **New.** Timeline + deep link, plus the `@main` `QuranWidgetBundle` |
| `project.yml` | Widget extension target, App Group, embed |

## Task 1 — Pipeline: bundle word segments for the default reciter

`strip_timings` currently drops `segments` with the comment *"word indices restart mid-ayah,
and they quadruple the payload"*. Keep the drop for `ranges`, and capture segments separately.

### 1.1 New transform

```python
def strip_segments(timestamps: list, ayah_ranges: list) -> list:
    """Per-ayah `[[wordIndex, fromMs, toMs], ...]`, in ayah order.

    Each entry of `timestamps` lines up 1:1 with its ayah, so a chapter with a
    count mismatch has already failed before this runs.

    Upstream word numbers restart partway through a long ayah (2:235 emits
    18,19,20 twice). They are kept verbatim rather than renumbered: matching is
    by containment against the current time, never by index, so a restarted
    sequence costs nothing at lookup and renumbering would silently merge two
    distinct words.
    """
    out = []
    for index, item in enumerate(timestamps):
        ayah_start, ayah_end = ayah_ranges[index]
        words = []
        for raw in item.get("segments") or []:
            if len(raw) != 3:
                raise ValueError(f"ayah {index + 1}: malformed segment {raw!r}")
            word = int(raw[0])
            start = float(raw[1])
            end = float(raw[2])
            if word < 1:
                raise ValueError(f"ayah {index + 1}: word number {word} < 1")
            if end < start:
                raise ValueError(f"ayah {index + 1}: segment ends before it starts")
            if start < ayah_start or end > ayah_end:
                raise ValueError(f"ayah {index + 1}: segment outside its ayah range")
            words.append([word, start, end])
        # Segments are emitted in start order upstream; sort anyway so the
        # "later segment in array order wins" tie-break in
        # `TimingLookup.wordIndex` means "the word that began last", which is
        # the invariant that rule is written against.
        words.sort(key=lambda s: s[1])
        out.append(words)
    return out
```

`start`/`end` stay `float` because upstream emits floats (`10680.0`) and
`TimingLookup.wordIndex` takes `[[Double]]`.

### 1.2 Collect and write

In `fetch_timings`, build `ranges` first (it already does), then
`segments = strip_segments(audio_file.get("timestamps") or [], ranges)` and store it on the
chapter record.

In `main`, after all reciters are fetched:

```python
segments = {
    "reciter": reciters[0]["id"],
    "chapters": {
        cid: rec["chapters"][cid]["segments"]
        for cid in reciters[0]["chapters"]
    },
}
size += _write(root, "segments.json", segments)
```

`reciters` is ordered exactly as `QuranData/reciters.json` is written, so `reciters[0]["id"]`
is the id `SettingsStore.sanitized` falls back to when `Settings.reciterID` is out of the
bundle. One definition, one place.

Drop `segments` from the per-reciter timing record afterwards so `validate_reciter` (which
only inspects `ranges`) and the output writer stay untouched.

### 1.3 Validation

Extend `validate_reciter` only if segments live on the record it walks — they do not, so add
a dedicated `validate_segments(chapters)` that asserts:

- `len(chapters[cid]) == verses_count`
- every ayah's segment list is non-empty for a surah with more than one word
- first segment starts at or after its ayah start (already enforced in `strip_segments`,
  re-checked here because this is what runs over the *written* file)

### 1.4 Tests (`Scripts/test_fetch_data.py`)

| Test | Asserts |
|---|---|
| `test_strip_segments_keeps_word_bounds` | Values survive the round trip, `float` preserved |
| `test_strip_segments_rejects_malformed_entry` | `len != 3` raises |
| `test_strip_segments_rejects_inverted_range` | `end < start` raises |
| `test_strip_segments_rejects_word_below_one` | `word = 0` raises |
| `test_strip_segments_rejects_ayah_overflow` | segment past `ayah_end` raises |
| `test_strip_segments_sorts_by_start` | Shuffled input comes back start-ordered |
| `test_segments_written_for_default_reciter_only` | `segments.json` `reciter` == `reciters[0].id` |
| `test_segments_count_matches_verses_count` | Written file's ayah count == `verses_count` |

### 1.5 Generate

Run into a **staging directory**, then move only `segments.json` into `QuranData/`:

```bash
python3 Scripts/fetch_data.py --out /tmp/opencode/quran-segments
cp /tmp/opencode/quran-segments/segments.json QuranData/segments.json
```

Staging matters: re-running the live pipeline would re-download and re-probe all 1254 audio
URLs and could rewrite the eleven timing files that Stage 1 already validated. Only the new
file is copied across.

Expected size: measured at 454 B/ayah for the verbose form, so ~2.7 MB for 6236 ayahs.
Total bundle 4 + 2.7 ≈ 6.7 MB against the 25 MB budget.

**Gate 1:** `python3 -m unittest Scripts.test_fetch_data` green;
`python3 -c "import json;d=json.load(open('QuranData/segments.json'));print(d['reciter'], len(d['chapters']))"`
prints `2 114`.

## Task 2 — Core: decode and expose segments

### 2.1 `Models.swift`

```swift
/// Word-level timings for the **one** reciter whose segments ship in the bundle.
///
/// Spec §2.2: every reciter would be ~30 MB, over the whole payload budget on
/// its own, so only the default reciter is bundled and the rest fall back to
/// ayah-level highlight. `reciter` is stored in the file rather than assumed,
/// so the loader can refuse a mismatch instead of showing another reciter's
/// word boundaries against a different recitation.
public struct WordSegments: Codable, Hashable, Sendable {
    /// The reciter these boundaries belong to.
    public let reciter: Int
    /// Chapter id → per-ayah `[[word, fromMs, toMs]]`, **0-based**: index 0 is ayah 1.
    public let chapters: [Int: [[[Double]]]]

    public init(reciter: Int, chapters: [Int: [[[Double]]]]) {
        self.reciter = reciter
        self.chapters = chapters
    }
}
```

### 2.2 `QuranDataSource`

```swift
public static func segments(from data: Data) throws -> WordSegments {
    try JSONDecoder().decode(WordSegments.self, from: data)
}
```

Throwing here — unlike `verses(from:)` — is deliberate: a corrupt `segments.json` must fail
loudly in a test, not silently produce a reading view with no highlight.

### 2.3 `QuranBundleLoader`

Mirror the `translation(chapter:)` pattern exactly: lazy, cached behind the existing `lock`,
absent file means "no word highlight", not an error.

```swift
/// Word boundaries for `chapter`, or `nil` when this reciter's segments are
/// not bundled — the reading view then highlights the ayah only.
public func wordSegments(reciter: Int, chapter: Int) -> [[[Double]]]? {
    let store = wordSegmentsStore()
    guard store.reciter == reciter else { return nil }
    return store.chapters[chapter]
}

/// The reciter whose segments ship in the bundle, or `nil` when the file is absent.
public var wordSegmentsReciterID: Int? {
    wordSegmentsStore().reciter
}
```

`wordSegmentsStore()` follows `translation(chapter:)`'s two-state cache: `nil` = not decoded,
`[:]`-equivalent = decoded and empty, so a missing file is not retried on every ayah.

**Contract for the UI layer (fixed here so Tasks 3 and 4 can run in parallel):**

```swift
env.loader.wordSegments(reciter: env.engine.reciterID ?? 0,
                        chapter: env.engine.chapter ?? 0)   // [[[Double]]]?
env.loader.wordSegmentsReciterID                              // Int?
```

### 2.4 Tests

| Test | Asserts |
|---|---|
| `test_segments_decodes_round_trip` | encode → decode is equal |
| `test_segments_rejects_missing_field` | throws |
| `test_segments_int_keys_decode_from_string_keys` | `{"2": [...]}` → `[2: ...]` |
| `test_word_segments_nil_when_file_absent` | fixture without `segments.json` → `nil` |
| `test_word_segments_nil_on_reciter_mismatch` | file says 2, ask for 3 → `nil` |
| `test_word_segments_returns_ayah_ordered_array` | index 0 is ayah 1 |
| `test_word_index_by_containment` | time inside segment N → N |
| `test_word_index_restart_mid_ayah` | duplicated word numbers resolve by containment |
| `test_word_index_overlap_prefers_later_segment` | boundary → the word that began last |
| `test_word_index_nil_outside_all_segments` | gap → `nil` |

**Gate 2:** `Scripts/linux-test.sh` green — the cases that existed at writing plus the new ones (150 in all once the stage's review follow-ups landed).

## Task 3 — Reading view (§7) and its wiring

### 3.1 Presentation

`AppEnvironment` gains reading state next to `cover`:

```swift
/// Reading (Synced Text) is presented **from** Now Playing, so it is a sheet
/// over the cover rather than a third value on `cover`'s enum — a sheet keeps
/// Now Playing alive underneath, which is what "back to current aya" means.
@Published private(set) var isReading = false

func openReading() { isReading = true }
func closeReading() { isReading = false }
```

`NowPlayingView` attaches `.sheet(isPresented: $env.isReading)`.

### 3.2 `Theme`

```swift
/// Reading size, in points. `textSize` is the persisted value (§7 `AA`), clamped
/// 18...44 by `SettingsStore.sanitized`.
static func syncedTextSize(_ textSize: Double) -> Font {
    .system(size: textSize, weight: .regular)
}

/// §7: "generous line height so diacritics never overlap". 1.9× at the smallest
/// size still clears the tall alef-lam-hamza stack; it grows with the text so a
/// 44pt ayah is not cramped.
static func syncedLineSpacing(_ textSize: Double) -> CGFloat {
    textSize * 0.9
}
```

Both take `textSize` as an argument — this is the first token in the app that is *user*
mutable, so it cannot be a stored constant.

### 3.3 `ReadingView` — §7, in order

- **Background:** `Theme.bgPrimary` (`#000000`), `.scrollContentBackground(.hidden)` so no
  system grey shows through. Zero gradients anywhere on this screen.
- **Top nav:** `HStack` pinned in the safe area. Far left a `CircleIconButton`
  (translucent dark circle, white chevron.left) calling `env.closeReading()`. Far right two
  `CircleIconButton`s side by side: `square.and.arrow.up` → share, `textformat.size` →
  `AA` control.
- **`AA` control:** tapping reveals an `HStack` of two 44pt circle buttons directly under
  the nav — `A` with a minus, `A` with a plus — stepping `settings.textSize` by 2 through
  18...44 via `env.update { $0.textSize = … }`. The row is labelled for VoiceOver as
  "Decrease text size" / "Increase text size".
- **Ayah rows:** `ForEach(1...verseCount)` in a `ScrollViewReader`:
  - the Uthmani text as a wrapping word flow (`.frame(maxWidth: .infinity)`,
    `Theme.syncedTextSize(textSize)`, `Theme.syncedLineSpacing(textSize)`), closing with
    `AyahMedallion(number:ayah)` as its last item — a 28pt hairline circle with the ayah
    number, the same medallion language as the reference, drawn in `Theme.textSecondary`
    and in `Theme.textPrimary` when it is the current ayah
  - the English translation beneath it in `Theme.translation` / `textSecondary`, full
    width under the flow
  - `.id(ayah)` for `ScrollViewReader`
- **Word highlight:** inside the current ayah's row, render the ayah as an `Atified` run
  where the active word carries `.foregroundStyle(Theme.textPrimary)` and a background
  capsule in `Theme.accentMuted`, the rest `.foregroundStyle(Theme.textPrimary.opacity(0.75))`.
  Segments are only consulted when `loader.wordSegments(reciter:chapter:)` returns non-nil
  **and** `engine.chapter == chapter`; otherwise the whole ayah renders in the active style.
- **Auto-scroll:** `.onChange(of: engine.currentAyah)` →
  `proxy.scrollTo(ayah, anchor: .center)` with `withAnimation(.easeInOut(duration: 0.35))`.
  Fires on change only, so a manual scroll inside an ayah is never disturbed — §7's
  "manual scroll is allowed but yields until playback moves again", with no state machine.
- **Initial position:** `.onAppear` scrolls once to `engine.currentAyah` with no animation,
  so opening the view mid-surah lands on the ayah being recited rather than ayah 1.
- **`Back to current aya`:** a `Capsule` pinned `.bottom` of the screen when
  `shownAyah != engine.currentAyah`. `Theme.bgCard` background, `Theme.hairline` stroke,
  `Theme.textPrimary` label, 44pt tall, 14pt horizontal padding. Tapping scrolls to the live
  ayah. `shownAyah` is tracked with `.scrollPosition(id:anchor:)` on the scroll view, falling
  back to the nearest row id; if neither reports, the pill simply never appears rather than
  appearing wrongly.
- **Share:** `ShareCard` presents `UIActivityViewController` with
  `ayahText` + `"\n\n"` + `translationLine` + `"\n— \(reciter.name), \(surah.name_simple)"`.

### 3.4 `ShareCard`

```swift
/// `UIActivityViewController` has no SwiftUI wrapper, so it is bridged through
/// `UIViewControllerRepresentable` rather than pulled in from a package.
struct ShareCard: UIViewControllerRepresentable { let items: [Any] ... }
```

Presented from `ReadingView` with `.sheet`, so it never needs a window lookup.

**Gate 3:** `Scripts/parse-check.sh` clean over every `App/**/*.swift`;
`grep -rn "Color(" App/Screens/` empty; no raw `system(size:` outside `Theme`/`Components`;
every `Theme.*` token referenced; no tap target under 44pt; spacing on 4/8/12/16/24.

## Task 4 — Now Playing Card 1 and Card 2 (§6)

Both cards exist in `NowPlayingView` today with their titles; neither has its pill. §6 is
explicit about both, and a dead pill is worse than none.

**Card 1** — `Quran text recitation` / `Synced with the current recitation` +
full-width `PillFace` labelled `Open synced text` with `chevron.right` pinned far right →
`env.openReading()`.

**Card 2** — `Meaning and Tafsir` / `{Surah} • {X} verses`, a 2–3 line translation preview
in `Theme.translation` (14pt regular), footer `{X} meaning verses available`, then the same
pill labelled `Open meaning and tafsir` → `env.openReading()`.

**Both pills open the same screen, and that is deliberate.** §2.3 records that tafsir
content does not exist and that *"the screen shows translation and does not pretend
otherwise"*; §4's inventory lists exactly one reading screen, `Synced Text`. So the reading
view carries the translation under each ayah — which is what makes Card 2's promise true —
and there is no second destination to invent. The pill copy stays verbatim from §6.

Both pills are `Button`, 44pt minimum height, `Theme.pillInset` (14pt) inner padding,
chevron in `Theme.textSecondary`.

**Gate 4:** as Gate 3, plus both pills reachable from the cover and both dismissing it
cleanly.

## Task 5 — Settings: text size (§4)

Settings currently renders reciter and about only. Add the text size section between them:

- `SectionLabel("Text size")`
- a `Slider` over `SettingsStore.minimumTextSize...SettingsStore.maximumTextSize`
  (18...44), `step: 2`, bound to `env.settings.textSize` and written through
  `env.update { $0.textSize = newValue }` — never assigned directly, so the value is
  sanitised and persisted in one place
- a live preview line under the slider: one Uthmani ayah rendered at the chosen size with
  `Theme.syncedLineSpacing`, so the effect is visible before leaving the screen
- a `Text("\(Int(env.settings.textSize)) pt")` readout in `Theme.textSecondary`

**Gate 5:** as Gate 3.

## Task 6 — Widgets (§9)

One target, two widget families, and a data path that degrades instead of failing.

### 6.1 `project.yml`

```yaml
  QuranWidget:
    type: app-extension
    platform: iOS
    sources:
      - path: Widget
      - path: Shared
      - path: App/Design/Theme.swift
      - path: QuranData/chapters.json
        buildPhase: resources
      - path: QuranData/reciters.json
        buildPhase: resources
    dependencies:
      - package: QuranCore
        product: QuranCore
    entitlements:            # same App Group as the app
      path: Widget/QuranWidget.entitlements
      properties:
        "com.apple.security.application-groups": [group.com.quranplayer]
    info:
      path: Widget/Info.plist
      properties:
        NSExtension:
          NSExtensionPointIdentifier: com.apple.widgetkit-extension
```

and under `QuranPlayer`: `- target: QuranWidget, embed: true`, `- path: Shared` in
`sources`, and the matching `entitlements` block.

`App/Design/Theme.swift` compiles into both targets: one design system, not a second copy
of the palette. `Shared/WidgetSnapshot.swift` compiles into both for the same reason — the
suite name and the snapshot shape each exist exactly once.

Only `chapters.json` and `reciters.json` (19 KB) go into the widget, as individual
resources rather than the `QuranData` folder reference: the folder would duplicate the
6.7 MB dataset into a second bundle so a widget could print a surah name.

Both `Widget/Info.plist` and the two `.entitlements` files are generated by XcodeGen at
`xcodegen generate` and gitignored, exactly like `App/Info.plist`.

### 6.2 Data path

`Shared/WidgetSnapshot.swift` is the only door between the app and a widget: a widget is a
separate process with a separate sandbox. It writes `{chapterID, reciterID}` to the App
Group `UserDefaults(suiteName:)` and calls `WidgetCenter.reloadAllTimelines()`.

`PlaybackEngine.play` calls `WidgetBridge.record(...)` once per chapter start rather than
per position tick, because `jump(to:)` and `retry()` reach that method without going
through `AppEnvironment`.

**Amended from the draft of this plan, which rejected the App Group.** §9 names it as the
mechanism and flags it *unverified* under free provisioning rather than impossible, so the
entitlement is configured — but nothing depends on it: `UserDefaults(suiteName:)` returns
`nil` without the entitlement, both `write` and `read` return quietly, and the widget falls
back to its idle tile ("Quran Player / Open to start listening") instead of showing a blank
tile or crashing. Whether the group survives Sideloadly's re-sign is exactly the on-device
question §9 already flagged.

### 6.3 Widget

- `TimelineProvider`, 1 hour period. The app's `reloadAllTimelines()` is the fast path; the
  hour is a backstop for the case where that call never arrives.
- **Home (`systemSmall`, `systemMedium`):** Arabic surah name, transliteration beneath it,
  reciter, and a `▶ Back to play` affordance. The whole widget is the `widgetURL` →
  `quranplayer://play` → `QuranPlayerApp.onOpenURL` → `environment.resumeLastPosition()`.
- **Lock screen (`accessoryRectangular`, `accessoryInline`):** surah + reciter. These two
  families are the one place the fixed type scale does not apply — the system lays them out
  at the user's own text size on the lock screen, so they use Dynamic Type roles.
- Idle state when no snapshot exists says what to do rather than rendering an empty tile.
- Background `Theme.bgPrimary` via `containerBackground(for: .widget)`, no gradient.

**Gate 6:** `Scripts/parse-check.sh` covers `App/**`, `Widget/**`, `Shared/**`;
`xcodegen generate` succeeds with the new target; CI asserts
`$APP/PlugIns/QuranWidget.appex` exists so a widget target that fails to embed cannot pass
silently.


## Definition of done

1. `Scripts/linux-test.sh` green — Stage 2's cases plus Task 2's new ones (150 in all after the review follow-ups).
2. `Scripts/parse-check.sh` clean over `App/**` **and** `Widget/**`.
3. `python3 -m unittest Scripts.test_fetch_data` green.
4. `QuranData/segments.json` present, `reciter` = first bundled id, 114 chapters,
   total bundle under 25 MB.
5. No raw colour, no raw font size, no raw corner radius outside `Theme`/`Components`.
6. Every `Theme.*` token referenced; no tap target under 44pt; spacing on 4/8/12/16/24.
7. Independent code review run; findings fixed or rejected with reasons.
8. Stage 3 committed separately from Stage 2.

## Not in this stage

Word segments for the other ten reciters (§2.2 "others on demand" — a second download
type). Tafsir content (§2.3 — does not exist). Streak, Activity, Most Listened, khatma
target editing (Stage 4). Page-based mushaf layout (§14 non-goal).
