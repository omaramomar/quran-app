# Stage 4 — Listening intelligence

Plan for the last stage before the first real CI build. Written after Stage 3
landed, so it assumes that tree.

Spec: `docs/superpowers/specs/2026-09-25-quran-audio-player-design.md` §3.6
(history store), §4 (Activity row), §13 (stage table).

## What Stage 4 actually is

The stage name in §13 is broader than the work left. Checked against the tree:

| Spec item | State |
|---|---|
| Timed Listening (incl. *Until time*) | shipped in Stage 2 — `startSleep(until:)` handles midnight rollover |
| Recently listened (Home 2×2) | shipped in Stage 2 — `HomeView.recentlyListened` |
| Listed / Not Yet (All Surahs) | shipped in Stage 2 — `AllSurahsView` + `HistoryRecorder.listedChapters` |
| Khatma card (Home) | shipped, but the denominator is hard-coded to the active reciter's mushaf |
| **Activity screen** | **not started** |
| **Khatma target editing** | **not started** |

So Stage 4 is two features plus their wiring. The Core half of both already
landed in Stage 3's tree (139 tests green):

```swift
History.secondsByReciter(in:)                 -> [Int: Int]
History.topChapters(limit:in:)                -> [(chapter: Int, seconds: Int)]
History.topReciters(limit:in:)                -> [(reciter: Int, seconds: Int)]
Settings.khatmaTargetSeconds: Int?            // nil = resolve to mushaf at read time
SettingsStore.sanitized  clamps <= 0 -> nil
```

Stage 4's UI is written against exactly those. Nothing in Core changes unless
a task below says so.

## Decisions

### D1 — The khatma target is a *listening goal*, and the card says so

`khatmaTargetSeconds` is a denominator in seconds, so the honest editable
meaning is "how much listening counts as finished". Two states, and the card
labels itself by which one it is in:

| `khatmaTargetSeconds` | Card title | Subtitle | Accessibility |
|---|---|---|---|
| `nil` (default) | Khatma progress | `Full mushaf • 35:12:00` | "…percent of the full mushaf" |
| set | Listening goal | `Goal • 12:00:00` | "…percent of the goal" |

A goal *below* the mushaf would otherwise read "Khatma progress 100%" while
the Quran is unfinished, which is exactly the kind of quiet lie this app
should not ship. Relabelling removes it: the title never claims a khatma when
the number is a personal goal.

Editor: an edit affordance on the card opening a sheet — a stepper over whole
hours (1…999, defaulting to the full mushaf's length when opened) and a
"Use full mushaf" reset that writes `nil`.

One wart, documented in the code rather than hidden: a stored value is pinned
in seconds at the moment it was written, so it does not follow the active
reciter's mushaf afterwards. `nil` always follows, which is why it stays the
default.

### D2 — Activity is a pushed destination inside the Settings tab

`Route` gains `case activity`; `SettingsView` gains a row between the text-size
section and About. §4: *"Settings — shell only … Activity is reached from this
tab."* No new tab, no new cover.

### D3 — Activity's five blocks, in order

1. **Total Time** and **Streak** as two half-width `GlassCard`s side by side.
   Total Time renders with `TimeFormat.clock(seconds:)` — the same formatter
   Home already uses, so `12:04:00` looks identical everywhere. No new Core
   formatter.
2. **Most Listened** bar chart: `History.topReciters(limit: 5)`, horizontal
   bars, reciter avatar leading each row (reuse the existing thumbnail
   component rather than introducing a second one).
3. **Surah Progress** ring: `listedChapters` count over 114, drawn with a
   `Circle`/`trim` pair and the count in the middle — same geometry language as
   the rest of the app.
4. **Most Listened Surahs**: `History.topChapters(limit: 10)` as ranked rows —
   rank index, surah name, listened time.

Empty state matters more than the filled one: on a fresh install every number
is `0` and every list is empty. The screen must read as intentional (a
sentence of copy), not as a broken layout of zeroes.

## Tasks

### Task 1 — `HistoryRecorder` query surface

Add thin wrappers over the Core queries, matching the existing style
(`totalSeconds()`, `recent(_:)`, `khatmaPercent(target:)` already look like
this):

```swift
func streak() -> Int
func secondsByReciter() -> [Int: Int]
func topReciters(limit: Int) -> [(reciter: Int, seconds: Int)]
func topChapters(limit: Int) -> [(chapter: Int, seconds: Int)]
```

Plus the resolved khatma target, since two screens need the same rule:

```swift
/// `nil` in settings means "the active reciter's mushaf", resolved here so
/// Home and Activity can never disagree about what100% means.
func khatmaTargetSeconds(reciterTotalSeconds: Int) -> Int
```

No test additions needed beyond what Stage 4's Core work already covers — these
are one-line delegates.

### Task 2 — Activity screen

New `App/Screens/ActivityView.swift` with the five blocks above, plus `Route.activity`,
its `navigationDestination` branch, and the Settings row.

Constraints that apply to it exactly as they did to Stage 3's screens:

- **No colours, font sizes, radii, or raw spacing outside `Theme`/`Components`.**
  New tokens go in `Theme` and must be *used* — `design-gate.sh` fails an
  unused token as loudly as an undeclared one.
- Every interactive element ≥ 44 pt; hit targets grow with padding, not by
  shrinking the visible control.
- No `frame(height:)` under 44 pt on anything tappable (the gate's advisory
  list is where you check your own additions).
- Semantic structure, labels on non-text controls, and a screen that still
  makes sense at the largest accessibility text size.

### Task 3 — Khatma goal editing

Per D1: card affordance, sheet, stepper, reset, persistence through
`env.update`. Home's card switches title/subtitle/a11y by state; the percent
computation moves to the resolved target so both states share one line.

### Task 4 — Gates, review, commit

```bash
bash Scripts/design-gate.sh     # passed, blocking = 0
bash Scripts/parse-check.sh     # clean, count rises by the new files
bash Scripts/linux-test.sh      # 139 tests, 0 failures, 0 warnings
python3 -m unittest Scripts.test_fetch_data   # 36 OK
```

Then an independent review of the Stage 4 diff, findings triaged (not blindly
accepted), and Stage 4 committed on its own.

## Definition of done

- Activity opens from Settings and renders all five blocks with real numbers
  from the log, plus a deliberate empty state.
- The khatma card edits and persists its target, and relabels itself whenever
  the target is not the full mushaf.
- All four gates green; no new raw design values; no test removed or weakened.
- Stage 4 committed separately from Stage 3.
