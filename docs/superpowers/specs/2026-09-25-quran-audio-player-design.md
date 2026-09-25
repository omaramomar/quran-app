# Quran Audio Player — Design Spec

**Date:** 2026-09-25
**Status:** Approved for implementation (verbal go-ahead; user delegated all remaining decisions)
**Platform:** iOS 17+ (target device: iOS 27), iPhone only
**Distribution:** Sideloaded with a free Apple ID. No Mac anywhere in the build path.

---

## 1. Constraints (non-negotiable)

1. **Completely free.** No paid Apple Developer account, no paid API, no paid build service.
2. **No Mac.** Build must run on a free CI macOS runner. Install must run on Windows.
3. **Works offline.** Quran text, all reciter sync maps, and the English translation ship inside the app binary (translation is ~1.6 MB, verified). Tafsir content does not exist in any free source — see §2.3; v1 is translation-only and does not fake it. Audio is streamed by default and downloaded on command — nothing is pre-downloaded on install.
4. **iOS only.** Android is explicitly out of scope.
5. **Weekly re-sign is accepted.** A free Apple ID expires after 7 days; the user re-plugs into a PC weekly. This is understood and agreed.
6. **TrollStore is not available** (device is on iOS 27) and must not be designed around.
7. **No features or screens outside the approved inventory** (§4). Nothing "nice to have" gets added.

---

## 2. Verified data sources

All endpoints confirmed working, including HTTP `Range` support (a `206` response) which is what makes scrubbing possible.

| Purpose | Endpoint | Verified |
|---|---|---|
| Uthmani text, per chapter | `GET https://api.quran.com/api/v4/quran/verses/uthmani?chapter_number={n}` | ✅ |
| Chapter metadata (names, `verses_count`, mushaf `pages`) | `GET https://api.quran.com/api/v4/chapters?language=en` | ✅ 114 |
| Reciter list | `GET https://api.quran.com/api/v4/resources/recitations?language=en` | ✅ 12 |
| **Full-surah audio URL + per-ayah timestamps** | `GET https://api.quran.com/api/v4/chapter_recitations/{recitationId}/{n}?segments=true` | ✅ |
| English translations | `GET https://api.quran.com/api/v4/resources/translations?language=en` | ✅ 126 |
| Tafsir **metadata** | `GET https://api.quran.com/api/v4/resources/tafsirs` | ✅ 20 listed |
| Tafsir **content** | see §2.3 | ❌ unavailable |
| Alternate full-surah CDN | `https://cdn.islamic.network/quran/audio-surah/128/{slug}/{n}.mp3` | ✅ `206` |

**Audio host:** `download.quranicaudio.com` (BunnyCDN). Confirmed `Accept-Ranges` behaviour via `206` on a byte-range request, `access-control-allow-origin: *`.

### 2.3 Tafsir content: unavailable — decided, not deferred

Every content path was probed and failed:

- `quran.com/api/v4/tafsirs/{id}/{chapter}` → 404
- `.../tafsirs/{id}/verses/{n}` → 404
- `.../quran/tafsirs/{id}?chapter_number={n}` → 200 but `"tafsirs": []` for every id tried (169, 168, 14)
- `.../verses/by_key/{key}?tafsirs=169` → 200, no tafsir field returned
- `api.alquran.cloud` tafsir editions → 6 total, **all Arabic** (`ar.muyassar`, `ar.jalalayn`, `ar.qurtubi`, `ar.miqbas`, `ar.waseet`, `ar.baghawi`)

**Decision:** v1 ships the **English translation only**. The "Meaning and Tafsir" card's preview block is specified as translation text anyway ("1. Ya Sin. 2. By the Qur'an…"), so the card's visible design is fully satisfied. The data model keeps an optional `tafsir` slot per ayah so a source can be added later without a schema change — but **no stage blocks on tafsir, and nothing is stubbed with placeholder text.** If no source exists, the screen shows translation and does not pretend otherwise.

### 2.1 Data landmines — handled at build time, not runtime

These were discovered during verification and are the reason a validation step exists in the pipeline:

1. **`duration` is wrong.** The API returns negative `duration` values on many ayahs (e.g. `2:234 → -35850`). Never read it. Duration is always `timestamp_to − timestamp_from`.
2. **`file_size` metadata is unreliable and must never be trusted.** Recitation `6` chapter 2 reports `file_size: 2048.0`, yet the file is really **95,778,386 bytes**. An earlier probe concluded "reciter 12 returns 0-byte audio" from this same field — that conclusion was **wrong**; a `Range: bytes=0-1` request returns `206` with a real `content-range` total for every chapter of recitation 12 (e.g. ch2 = 223 MB).\n   **Correct rule:** validate audio with an HTTP range probe and read the total out of `Content-Range`, rejecting only totals below `50 KB` (the smallest real chapter, An-Nas, is ~700 KB). A reciter is kept only if **all 114 chapters** pass both the timestamp checks and the audio probe; a reciter with any hole is dropped whole and named in the build log, because a mushaf that skips Al-Baqarah is worse than one fewer reciter. Retries: 3, to keep a transient CDN blip from discarding a good reciter.
3. **`timestamp count` must equal `verses_count`.** Verified matching on all sampled chapters (1→7, 2→286, 36→83, 114→6). The pipeline asserts this and refuses to emit data otherwise.
4. **Word `segments` indices restart.** Within one ayah the segment word indices are not monotonic (`18,19,20` appears twice in `2:235`). Word highlight must therefore locate the segment whose `[from,to]` **contains** the current time, preferring the highest index — never index by word number.
5. **API blocks requests without a `User-Agent`.** Returns `403` to default `urllib`. Every pipeline request sends a browser UA.
6. **`verses_count` in metadata is authoritative**, not `len(verses)` of a partial response.

### 2.2 Bundled payload budget

Measured, not estimated:

| Asset | Size | Bundled? |
|---|---|---|
| Uthmani text, all 6236 ayahs | ~1.5 MB | ✅ always |
| Ayah timings, **every surviving reciter (12 probed)** | **~1.3 MB** | ✅ always |
| Chapter metadata + page ranges | ~50 KB | ✅ always |
| English translation, all ayahs | ~2 MB (est.) | ✅ always |
| Tafsir | — | ❌ unavailable (§2.3) |
| Word segments, per reciter | ~3 MB | ✅ default reciter; others on demand |
| Reciter photos | ~0 | ⚠️ see §5.4 |

App payload target: **under 25 MB** excluding reciter photos.

---

## 3. Architecture

**Zero third-party dependencies.** Rationale: the app is built on someone else's CI runner and re-signed weekly. A dependency that breaks upstream breaks the user's only build path. Convenience is not worth that.

### 3.1 Modules

Each module has one responsibility, a defined interface, and can be understood without reading the others.

| Module | Responsibility | Depends on |
|---|---|---|
| `Core/` | Platform-independent logic: models, timing lookup, download state machine, streak/khatma math, data decoding | Foundation only |
| `QuranData` | Loads bundled JSON into typed models; exposes lookups | `Core` |
| `AudioSource` | Resolve "local file if downloaded, else stream URL" for (reciter, chapter) | `QuranData`, `DownloadManager` |
| `PlaybackEngine` | Owns the single `AVPlayer`. Publishes `currentAyah`, `progress`, `isPlaying`, `rate` | `AudioSource`, `QuranData` |
| `HighlightCoordinator` | Pure transform: `currentAyah` → scroll target + word highlight | `Core` |
| `DownloadManager` | Background `URLSession` transfers, per-surah state, storage totals | `QuranData` |
| `HistoryStore` | Listening log: per-second accumulation, streaks, khatma progress | `Core` |
| `SettingsStore` | Reciter, rate, text size, theme, resume position | `Core` |

`Core` is deliberately free of UIKit/AVFoundation/SwiftUI so it compiles and tests on Linux — that is how this project is verified on a machine with no Xcode.

### 3.2 Data flow

```
QuranData ──┐
            ├─> PlaybackEngine ─> currentAyah ─> HighlightCoordinator ─> SyncedTextView (auto-scroll + word hl)
AudioSource ┘        │                          ├─> MiniPlayer (progress bar)
                     │                          ├─> NowPlayingView (scrubber)
                     │                          ├─> HistoryStore (per-second log)
                     │                          └─> WidgetState ─> home + lock screen widgets
                     └─> MPNowPlayingInfoCenter + MPRemoteCommandCenter (lock-screen card)
```

**Single source of truth for time.** The master directive is explicit: Now Playing elapsed time, the mini-player progress bar, and the active highlighted ayah must subscribe to **one** audio position stream. `PlaybackEngine` exposes a single `AsyncStream<PlaybackTick>` (position, duration, ayah) sampled at 4 Hz. Every consumer observes that stream. No consumer reads `AVPlayer.currentTime()` directly.

### 3.3 Sync algorithm

- Timings are `[startMs, endMs]` per ayah, monotonically increasing, length equal to `verses_count`.
- Position → ayah: **binary search** over the current chapter's array. Array sizes are ≤ 286, but binary search is free and makes the cost obvious.
- Seek to ayah: `player.seek(to: CMTime(value: startMs, timescale: 1000), toleranceBefore: .zero, toleranceAfter: .zero)`. Zero tolerance is deliberate — default tolerance makes the highlight lag the audio by up to a second.
- Seek from a scrub position: inverse map, `time → ayah`, then clamp into `[startMs, endMs]`.
- End of chapter → auto-advance to next chapter (respecting repeat mode).

### 3.4 Playback engine behaviour

- Single `AVPlayer`; no queue of players.
- `AVAudioSession` category `.playback`, `.mixWithOthers` off, activates on first play.
- Background audio enabled in `Info.plist` → lock-screen Now Playing card with scrubbing comes for free.
- `MPRemoteCommandCenter`: play, pause, changePlaybackPosition (scrub), next/previous chapter.
- `MPNowPlayingInfoCenter`: title = surah name, artist = reciter name, elapsed/duration, artwork.
- Rates: `0.75, 1.0, 1.25, 1.5`.
- Repeat: off / repeat chapter / repeat ayah range.
- Sleep timer (Timed Listening): fixed durations (30m, 1h, 3h, 5h, 8h) or "until time". Fires → fade then pause. Persisted so it survives relaunch.

### 3.5 Download manager

- `URLSessionConfiguration.background` so downloads survive app suspension.
- State per `(reciter, chapter)`: `notDownloaded | queued | downloading(progress) | downloaded(size) | failed(reason)`.
- On completion, move from the session container into `Application Support/Audio/{reciterId}/{n}.mp3` and atomically write a manifest entry.
- `AudioSource` prefers the local file; falls back to streaming when absent.
- Storage total is computed from the manifest, never by walking the directory.
- A corrupt or truncated file is detected by comparing stored byte length to the manifest, and is deleted rather than played.

### 3.6 History store (powers Activity, Streak, Khatma, Listed/Not Yet)

- Appends `(chapter, reciter, secondsListened, localDate)` to an append-only JSONL file, flushed at most once every 5 seconds and on backgrounding. The whole file is read into an in-memory index at launch.
- **Storage format is JSONL, not SQLite.** Decided: a year of daily listening entries is a few hundred kilobytes, the format is trivially testable on Linux, and it avoids hand-rolling `sqlite3` C-API bridging for no measurable gain. If the file ever exceeds 5 MB the store rotates the oldest entries into a monthly summary — a constant, not a code path written speculatively.
- **Streak:** count consecutive local days with `secondsListened > threshold`. Threshold is a named constant, not a magic number.
- **Khatma:** progress = cumulative seconds listened ÷ total seconds of the current khatma target, per chapter completion.
- **Listed / Not Yet:** a chapter is "listed" once listened seconds ≥ 60% of that chapter's duration for the active reciter.
- All queries read from the same store; nothing recomputes from the audio files.

---

## 4. Screen inventory (authoritative)

Taken from the supplied references. Red circles in the references are deletions.

**In scope**

| Screen | Contents |
|---|---|
| **Home** | "Timed Listening" duration picker (30m / 1h / 3h / 5h / 8h / Until time); Popular reciters horizontal row; Recently listened grid (2×2, reciter thumb + duration); Khatma Progress card |
| **Reciters** | Circular avatar grid; segmented `All / Favorites {n} / Downloaded {n}` |
| **Reciter detail** | Full-bleed hero photo; name; pill `Full Mushaf • {total} • {n}/114`; heart / **Start** / download buttons; numbered surah list with per-surah duration and `…` menu |
| **All Surahs** | Segmented `Listed / Not Yet`; rows: index · name · `{verses} verses` · duration |
| **Activity** | Total Time card, Streak card; Most Listened bar chart with reciter avatars; Surah Progress ring `{n}/114`; Most Listened Surahs ranked list |
| **Now Playing** | Full-bleed hero, dual-weight scrubber, 5 control circles, two glass cards (see §6) |
| **Synced Text** | See §7 |
| **Settings** | Shell only — reciter, text size, about. Activity is reached from this tab. |
| **Global mini-player** | Persists on every screen above |

**Out of scope (red in references):** Recommended surahs, Selected Quranic passages, Library screen, Playlists, Favorites screen (favorites remain a *filter* on the Reciters screen, not a screen).

**Tab bar:** Home / Reciters / Settings, plus search. Matches the references with Library removed.

**Green annotations:** not legible to the implementer. Rule adopted: *red = delete, everything else = keep.* User was told and did not object.

---

## 5. Design system

### 5.1 Colour

| Token | Value | Use |
|---|---|---|
| `bg.primary` | `#000000` | All list and reading screens — true OLED black, no gradient |
| `bg.card` | `rgba(28,26,24,0.72)` | Frosted glass cards, mini-player |
| `text.primary` | `#FFFFFF` | Titles, surah names, key metrics |
| `text.secondary` | `#A0A0A5` | Subtitles, durations, timestamps |
| `icon.bg` | `rgba(255,255,255,0.14)` | Translucent circular button backgrounds |
| `accent` | `#FFFFFF` | Scrubber elapsed portion, active states |
| `hero.vignette` | `#000000 → #241A12` | Bottom 50% of Now Playing hero |

The Now Playing hero fades to a **dark earthy brown/black** (`#241A12` region), not pure black — this is what makes the glass cards read as tinted rather than grey.

Purple and blue-purple gradients are explicitly excluded. The only accent colour is white; contrast against true black is 21:1.

### 5.2 Type

| Role | Spec |
|---|---|
| Now Playing surah title | 20pt bold white |
| Now Playing reciter | 16pt regular white |
| Card title | 15pt semibold white |
| Card subtitle | 13pt regular `text.secondary` |
| Timestamps under scrubber | 11pt regular white |
| Surah list name | 16pt semibold white |
| Surah list meta | 13pt regular `text.secondary` |
| Synced Text Arabic | Uthmani script, user-adjustable via `AA`, generous line height (≥ 1.9) so diacritics never collide |

### 5.3 Geometry

- Glass card radius: **16px**, internal padding **16px**
- Inner "pill" buttons: full width of card, radius pill, background `rgba(255,255,255,0.10)`
- Control circles: outer four **48pt**, centre play **64pt**
- Scrubber: elapsed portion ~4pt pure white; remaining ~2pt translucent grey; thumb 14pt white circle

### 5.4 Reciter photography — open risk

The API provides no images. No free, verifiable source of reciter portraits exists; existing photos are press material with unclear rights.

**Decision:** `HeroImage` resolves `reciters/{id}.jpg` from the bundle if present, otherwise renders a **designed fallback** — a dark tinted gradient with a subtle geometric motif, seeded per reciter so each reciter has a stable, distinct backdrop. The vignette and layout are identical in both cases, so adding photos later is a drop-in change with no layout work.

This is not a placeholder. It is the shipping state until photographs are supplied.

---

## 6. Now Playing screen (exact)

**Background:** full-bleed reciter image. Bottom 50% carries a heavy vignette fading to dark earthy brown/black so all UI below stays readable.

**Top nav (overlay):** top-left translucent dark circle + white back chevron; top-right translucent dark circle + white `···`.

**Header (centred, above scrubber):**
- Line 1 — surah name, 20pt bold white
- Line 2 — reciter name, 16pt regular white

**Scrubber:**
- horizontal track; elapsed left = thick pure white; remaining right = thinner translucent grey
- thumb = solid white circle
- below the left edge: current time (`7:48`); below the right edge: total (`15:52`); 11pt white

**Controls row** — horizontally centred, evenly spaced, directly below scrubber, five circles:

| Position | Control |
|---|---|
| 1 | skip back `|<` |
| 2 | rewind 15s (circular arrow containing `15`) |
| 3 | **play/pause — larger than the other four** |
| 4 | repeat (two looping arrows) |
| 5 | skip forward `>|` |

**Two stacked glass cards** below the controls, 16px radius, 16px padding:

*Card 1 — Quran text recitation*
- top-left: document icon
- title `Quran text recitation` bold white / subtitle `Synced with the current recitation` grey
- full-width pill button: `Open synced text` left-aligned, chevron `>` far right

*Card 2 — Meaning and Tafsir*
- top-left: chat-bubble icon
- title `Meaning and Tafsir` bold white / subtitle `{Surah} • {X} verses` grey
- preview block: 2–3 lines of English translation, white 14pt regular
- footer label: `{X} meaning verses available`, tiny grey
- full-width pill button: `Open meaning and tafsir` + chevron

---

## 7. Synced Text screen (exact)

**Background:** absolute `#000000`, zero gradients.

**Top nav:** far left — translucent circle, white back chevron. Far right — two circles side by side: Apple share icon, then `AA` text-size control.

**Arabic text:**
- premium high-resolution Uthmani script
- perfectly centred
- generous line height so diacritics never overlap
- every ayah ends with an ornate circular Arabic medallion containing the verse number, inline with the text

**Auto-scroll:** the view scrolls itself to keep the current ayah in view, synced to the single playback stream. No manual scrolling is required of the user; manual scroll is allowed but yields until playback moves again.

**Floating overlays:**
- pill button, translucent dark grey, bottom-centre, just above the mini-player: `Back to current aya` (white)
- the **global mini-player must overlay the bottom edge of this screen** — user can pause/resume while reading without leaving the view

**Word highlight:** current word highlighted using the containment rule from §2.1(4).

---

## 8. Global mini-player

Dark frosted background; reciter image left; surah + reciter text centre; play/pause right; **thin white progress bar flush with the absolute bottom edge**. Present on every screen, including Synced Text.

---

## 9. Widgets

- **Home screen widget:** last listened surah, reciter, and a `Back to play` deep link via `widgetURL`.
- **Lock screen widget (iOS 16+ accessory):** current surah + reciter, glanceable.
- Both read state from an App Group container written by the app; both call `WidgetCenter.reload` when playback state changes.
- ⚠️ **Risk:** App Group entitlements under free (personal-team) provisioning are expected to work but are **unverified**. If they do not, the fallback is that widgets read a shared `UserDefaults(suiteName:)` written by the main app, which uses the same entitlement; if that also fails, widgets ship without live data and show last-known state. This is flagged, not assumed.

---

## 10. Error handling

| Failure | Behaviour |
|---|---|
| Stream stalls / no network | keep position, show inline `Retry`, do not reset the ayah |
| Download fails | stay in queue with the reason, offer retry; never silently mark as downloaded |
| Missing/empty audio for a chapter | detected at build time and excluded; at runtime, show `Not available for this reciter` and do not crash |
| Timing array shorter than `verses_count` | runtime guard clamps lookup; logs; falls back to chapter-level highlight |
| Corrupt local file | byte-length mismatch vs manifest → delete → auto re-download on next play |
| Widget data unavailable | render last-known state, never an empty widget |
| App relaunch mid-surah | restore from `ResumeStore` (chapter + ms), do not autoplay |

---

## 11. Build & distribution (no Mac)

1. **Project generation:** an `project.yml` for XcodeGen is committed. CI runs `xcodegen` then `xcodebuild`, so no `.xcodeproj` is hand-maintained and it cannot drift.
2. **Build:** `xcodebuild -scheme QuranPlayer -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO`
3. **Package:** zip `Payload/*.app` → `QuranPlayer.ipa`
4. **Install:** user downloads the `.ipa` from the CI artifact and opens it in **Sideloadly on Windows** with a free Apple ID.
5. **Expiry:** 7 days → re-plug weekly. Optionally, `AltStore` on Windows does the same job.

Code signing is **disabled in CI**, which is why no Apple certificates, secrets, or paid account are needed anywhere in the pipeline.

**Data generation:** a Python script fetches and validates all bundled JSON. It runs locally (this machine) and is committed with its output, so CI never depends on the upstream API being up.

---

## 12. Testing strategy

Verification on a machine with no Xcode is the hard constraint, so testing is layered:

1. **`Core` unit tests run on Linux** with a locally installed Swift 6.4.0 toolchain. Covers: ayah binary search and boundary conditions, seek inverse mapping, word-segment containment (including the restarting-index case), download state machine transitions, streak computation across day boundaries, khatma percentage, Listed/Not Yet threshold, timing validation, negative-duration handling.
2. **Data pipeline tests** run in Python on this machine: response validation, `timestamp count == verses_count`, `file_size > 0` rejection, payload size budget assertions.
3. **CI** compiles the app, runs the `Core` test target, and produces the `.ipa`.
4. **On-device pass** (user, after sideload): play, seek, background audio, lock-screen card, auto-scroll sync, widgets, download/resume, airplane-mode playback of downloaded surah.

Nothing is declared working on the basis of having written it.

---

## 13. Delivery stages

| Stage | Delivers | Verified by |
|---|---|---|
| **1 — Foundation** | Data pipeline + validated bundled JSON; `Core` with `PlaybackEngine` logic, timing lookup, download state machine; Linux test suite | `swift test` on this machine |
| **2 — Player UI** | Home, Reciters, Reciter detail, All Surahs, Settings shell, Now Playing, mini-player | compile on CI + design review |
| **3 — Synced Text + widgets** | Reading view, auto-scroll, word highlight, `AA` sizing, share, widgets | compile on CI + design review |
| **4 — Listening intelligence** | Timed Listening, Khatma, Streak, Activity, Listed/Not Yet, Recently listened | `swift test` + CI |

Stages are independent enough to be reviewed separately. Stage 1 alone yields a working, testable core.

---

## 14. Explicit non-goals

- Android
- App Store distribution
- Any paid service or account
- Page-based madani mushaf layout, page-turn animations
- Playlists, Library screen, Recommended/Selected passage shelves
- Real-time network features, accounts, sync
- Any dependency outside the Swift standard library and Apple frameworks
