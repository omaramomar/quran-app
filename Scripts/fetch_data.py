#!/usr/bin/env python3
"""Fetch, validate and emit the Quran dataset bundled into the app.

Everything that can go wrong upstream (spec 2.1) is caught HERE, once, at
build time. The app never defends against upstream breakage at runtime.

Notable rules implemented below:
  * the `duration` field is never read -- it is negative on many ayahs;
  * the `file_size` field is never trusted -- it lies (recitation 6 chapter 2
    reports 2048 for a 95,778,386 byte file), so audio is probed with an HTTP
    range request and the real total is read from `Content-Range`;
  * `timestamp count` must equal the chapter's `verses_count`;
  * word `segments` are stripped from the timing files -- ~476 B/ayah against
    19 B for the bare range -- and captured separately by `strip_segments`
    into `segments.json`, for the default reciter only (spec 2.2: every
    reciter would be ~30 MB, over the whole payload budget). Their word
    indices restart mid-ayah, so lookup matches by containment, never index.

Usage:
    python3 fetch_data.py            # full dataset into ../QuranData
    python3 fetch_data.py --smoke    # 2 surahs, 2 reciters, into ../QuranData-smoke
    python3 fetch_data.py --out DIR  # into DIR instead (staging runs)
"""

from __future__ import annotations

import argparse
import json
import os
import re
import sys
import time
import urllib.error
import urllib.request
from concurrent.futures import ThreadPoolExecutor

API = "https://api.quran.com/api/v4"
# The API returns 403 to a default python-urllib agent.
UA = {
    "User-Agent": (
        "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) "
        "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
    )
}

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
OUT_DIR = os.path.join(SCRIPT_DIR, "..", "Resources", "QuranData")
SMOKE_DIR = os.path.join(SCRIPT_DIR, "..", "QuranData-smoke")

SIZE_BUDGET_MB = 25
# The smallest real chapter is ~700 KB, so anything under 50 KB is a stub,
# a 404 page or a truncated transfer rather than audio.
MIN_AUDIO_BYTES = 50 * 1024
PROBE_RETRIES = 3
WORKERS = 8
# M. Pickthall, verified ~1.6 MB for the whole Quran.
DEFAULT_TRANSLATION_ID = 19
AUDIO_RANGE_RE = re.compile(r"bytes\s+\d+-\d+/(\d+)")


# --------------------------------------------------------------------------
# transport
# --------------------------------------------------------------------------


def get(path: str, retries: int = 4):
    """GET a JSON document from the API, retrying with backoff."""
    url = path if path.startswith("http") else f"{API}{path}"
    last: Exception | None = None
    for attempt in range(retries):
        try:
            request = urllib.request.Request(url, headers=UA)
            with urllib.request.urlopen(request, timeout=60) as response:
                return json.load(response)
        except (
            urllib.error.URLError,
            urllib.error.HTTPError,
            TimeoutError,
            ValueError,
        ) as exc:
            last = exc
            time.sleep(1.0 * (attempt + 1))
    raise RuntimeError(f"GET {url} failed after {retries} tries: {last}")


def probe_audio(url: str) -> int:
    """Return the real byte length of `url`, or raise.

    Sends `Range: bytes=0-1`. A healthy host answers 206 with
    `Content-Range: bytes 0-1/<total>`. A missing file answers 404 and a
    zero/stub file answers a total below MIN_AUDIO_BYTES.
    """
    if not url:
        raise ValueError("no audio_url")

    last: Exception | None = None
    for attempt in range(PROBE_RETRIES):
        try:
            request = urllib.request.Request(url, headers={**UA, "Range": "bytes=0-1"})
            with urllib.request.urlopen(request, timeout=60) as response:
                status = response.status
                header = response.headers.get("Content-Range", "")
                response.read(2)

            if status not in (200, 206):
                raise ValueError(f"HTTP {status}")

            match = AUDIO_RANGE_RE.search(header)
            if match:
                total = int(match.group(1))
            elif status == 200:
                total = int(response.headers.get("Content-Length") or 0)
            else:
                raise ValueError(f"206 without Content-Range: {header!r}")

            if total < MIN_AUDIO_BYTES:
                raise ValueError(f"audio too small ({total} bytes)")
            return total
        except Exception as exc:  # noqa: BLE001 -- retried, then raised
            last = exc
            time.sleep(1.0 * (attempt + 1))
    raise ValueError(f"audio probe failed for {url}: {last}")


# --------------------------------------------------------------------------
# transforms + validation
# --------------------------------------------------------------------------


def strip_timings(raw: list) -> list:
    """Keep only `[startMs, endMs]` per ayah.

    Drops `duration` (negative upstream) and `segments`: word indices restart
    mid-ayah, and segments are captured separately by `strip_segments` for the
    default reciter only, so the per-reciter timing file stays ~173 KB -> ~5 KB
    per chapter.
    """
    out = []
    for item in raw:
        start = int(item["timestamp_from"])
        end = int(item["timestamp_to"])
        out.append([start, end])
    return out


def strip_segments(timestamps: list, ayah_ranges: list) -> list:
    """Per-ayah `[[wordIndex, fromMs, toMs], ...]`, in ayah order.

    Each entry of `timestamps` lines up 1:1 with its ayah, so a chapter with a
    count mismatch has already failed before this runs.

    Upstream word numbers restart partway through a long ayah (2:235 emits
    18,19,20 twice). They are kept verbatim rather than renumbered: matching is
    by containment against the current time, never by index, so a restarted
    sequence costs nothing at lookup and renumbering would silently merge two
    distinct words.

    Three upstream defects are normalized rather than rejected, because all
    three are inert at runtime (measured over reciter 2, 77,929 segments):

      * `len(raw) != 3` entries are dropped -- chapters 2 and 13 append
        duplicate sentinels (`[19, 278793]`, `[405867]`) carrying no end time;
      * a segment starting at or past its ayah's end is dropped -- it can
        never match a time while this ayah is current (571 of them);
      * a segment merely *ending* past its ayah's end -- systematically +45 ms
        on the last word (504 of them) -- has its end clamped to the ayah
        end, so the word keeps its highlight.

    `word < 1`, `end < start` and `start < ayah_start` still raise: zero
    occurrences upstream, so they signal real corruption.
    """
    out = []
    for index, item in enumerate(timestamps):
        ayah_start, ayah_end = ayah_ranges[index]
        words = []
        for raw in item.get("segments") or []:
            if len(raw) != 3:
                continue
            word = int(raw[0])
            start = float(raw[1])
            end = float(raw[2])
            if word < 1:
                raise ValueError(f"ayah {index + 1}: word number {word} < 1")
            if end < start:
                raise ValueError(f"ayah {index + 1}: segment ends before it starts")
            if start < ayah_start:
                raise ValueError(f"ayah {index + 1}: segment outside its ayah range")
            if start >= ayah_end:
                continue
            if end > ayah_end:
                end = float(ayah_end)
            words.append([word, start, end])
        # Segments are emitted in start order upstream; sort anyway so the
        # "later segment in array order wins" tie-break in
        # `TimingLookup.wordIndex` means "the word that began last", which is
        # the invariant that rule is written against.
        words.sort(key=lambda s: s[1])
        out.append(words)
    return out


def validate_reciter(rec: dict) -> None:
    """Raise ValueError when this reciter's ranges violate a spec 2.1 rule."""
    chapters = rec.get("chapters") or {}
    if not chapters:
        raise ValueError(f"reciter {rec['id']} has no chapters")

    problems = []
    for cid in sorted(chapters, key=int):
        chapter = chapters[cid]
        want = chapter["verses_count"]
        ranges = chapter["ranges"]
        got = len(ranges)

        if got != want:
            problems.append(f"ch{cid}: count mismatch {got} != {want}")
            continue
        if not chapter["audio_url"]:
            problems.append(f"ch{cid}: missing audio_url")

        previous_start = None
        for index, (start, end) in enumerate(ranges, start=1):
            if end <= start:
                problems.append(f"ch{cid} ayah {index}: non-positive range")
                break
            if previous_start is not None and start < previous_start:
                problems.append(f"ch{cid} ayah {index}: not ascending")
                break
            previous_start = start

    if problems:
        raise ValueError(f"reciter {rec['id']}: " + "; ".join(problems[:3]))


def validate_segments(chapters: dict) -> None:
    """Raise ValueError when the default reciter's word segments break a rule.

    `chapters` maps surah id to the chapter record `fetch_timings` built, so
    each ayah list is checked against its own `verses_count` and `ranges` --
    the same values `segments.json` is written from. `strip_segments`
    normalizes per entry; this re-asserts every rule over the whole file at
    once, because this is the gate that runs on what ships: entry length 3,
    `word >= 1`, `end >= start`, and the whole segment inside its ayah's
    `[start, end]`.
    """
    problems = []
    for cid in sorted(chapters, key=int):
        rec = chapters[cid]
        segments = rec.get("segments") or []
        want = rec["verses_count"]

        if len(segments) != want:
            problems.append(
                f"ch{cid}: segment count mismatch {len(segments)} != {want}"
            )
            continue

        # Every real ayah has at least one word; only a degenerate chapter
        # carrying one word or fewer in total is exempt from the check.
        total_words = sum(len(ayah) for ayah in segments)
        for index, ayah in enumerate(segments, start=1):
            ayah_start, ayah_end = rec["ranges"][index - 1]
            if not ayah:
                if total_words > 1:
                    problems.append(f"ch{cid} ayah {index}: no segments")
                continue
            for raw in ayah:
                if len(raw) != 3:
                    problems.append(f"ch{cid} ayah {index}: malformed {raw!r}")
                    break
                word, start, end = raw
                if word < 1:
                    problems.append(f"ch{cid} ayah {index}: word number {word} < 1")
                    break
                if end < start:
                    problems.append(
                        f"ch{cid} ayah {index}: segment ends before it starts"
                    )
                    break
                if start < ayah_start:
                    problems.append(
                        f"ch{cid} ayah {index}: segment starts before its ayah"
                    )
                    break
                if end > ayah_end:
                    problems.append(
                        f"ch{cid} ayah {index}: segment ends after its ayah"
                    )
                    break

    if problems:
        raise ValueError("segments: " + "; ".join(problems[:3]))


# --------------------------------------------------------------------------
# fetchers
# --------------------------------------------------------------------------


def fetch_chapters() -> list:
    data = get("/chapters?language=en")["chapters"]
    return [
        {
            "id": c["id"],
            "name_simple": c["name_simple"],
            "name_arabic": c["name_arabic"],
            "translated_name": c["translated_name"]["name"],
            "verses_count": c["verses_count"],
            "revelation_place": c["revelation_place"],
            "pages": c["pages"],
        }
        for c in data
    ]


def _fetch_one_ayah(cid: int) -> tuple:
    verses = get(f"/quran/verses/uthmani?chapter_number={cid}")["verses"]
    return cid, [v["text_uthmani"].strip() for v in verses]


def fetch_ayahs(chapter_ids: list) -> dict:
    """{surah_id: [Uthmani text per ayah]} for all 6236 ayahs."""
    with ThreadPoolExecutor(max_workers=WORKERS) as pool:
        results = dict(pool.map(_fetch_one_ayah, chapter_ids))
    return {str(cid): text for cid, text in results.items()}


def _fetch_one_translation(row: tuple) -> tuple:
    cid, tid = row
    rows = get(f"/quran/translations/{tid}?chapter_number={cid}")["translations"]
    return cid, [r["text"].strip() for r in rows]


def fetch_translation(chapter_ids: list, tid: int = DEFAULT_TRANSLATION_ID) -> dict:
    with ThreadPoolExecutor(max_workers=WORKERS) as pool:
        results = dict(
            pool.map(_fetch_one_translation, [(c, tid) for c in chapter_ids])
        )
    return {str(cid): text for cid, text in results.items()}


def fetch_reciters() -> list:
    recitations = get("/resources/recitations?language=en")["recitations"]
    return [
        {"id": r["id"], "name": r["reciter_name"], "style": r.get("style")}
        for r in recitations
    ]


def fetch_timings(reciter_id: int, verses_count_by_id: dict, chapter_ids: list) -> dict:
    """{surah_id: {ranges, audio_url, audio_bytes, verses_count, segments}}.

    `segments` is the per-ayah word timing from `strip_segments`; it rides
    along here for every reciter but only the default reciter's copy is ever
    written out (spec 2.2).

    Raises when any chapter fails its timestamp or audio checks, so the caller
    can drop the whole reciter rather than ship a mushaf with holes.
    """
    out = {}
    for cid in chapter_ids:
        payload = get(f"/chapter_recitations/{reciter_id}/{cid}?segments=true")
        audio_file = payload.get("audio_file") or {}
        ranges = strip_timings(audio_file.get("timestamps") or [])
        want = verses_count_by_id[cid]

        if len(ranges) != want:
            raise ValueError(
                f"reciter {reciter_id} ch{cid}: count mismatch {len(ranges)} != {want}"
            )

        previous_start = None
        for index, (start, end) in enumerate(ranges, start=1):
            if end <= start:
                raise ValueError(
                    f"reciter {reciter_id} ch{cid} ayah {index}: non-positive range"
                )
            if previous_start is not None and start < previous_start:
                raise ValueError(
                    f"reciter {reciter_id} ch{cid} ayah {index}: not ascending"
                )
            previous_start = start

        # `ranges` is built and validated first; `timestamps` lines up 1:1
        # with it, so `strip_segments` cannot index past an ayah here.
        segments = strip_segments(audio_file.get("timestamps") or [], ranges)

        audio_url = audio_file.get("audio_url") or ""
        out[str(cid)] = {
            "ranges": ranges,
            "audio_url": audio_url,
            "audio_bytes": probe_audio(audio_url),
            "verses_count": want,
            "segments": segments,
        }
    return out


# --------------------------------------------------------------------------
# output
# --------------------------------------------------------------------------


def _write(root: str, name: str, obj) -> int:
    path = os.path.join(root, name)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as handle:
        json.dump(obj, handle, ensure_ascii=False, separators=(",", ":"))
    return os.path.getsize(path)


def directory_size(root: str) -> int:
    total = 0
    for base, _dirs, files in os.walk(root):
        for name in files:
            total += os.path.getsize(os.path.join(base, name))
    return total


# --------------------------------------------------------------------------
# main
# --------------------------------------------------------------------------


def main(argv: list | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--smoke",
        action="store_true",
        help="2 surahs and 2 reciters, into QuranData-smoke",
    )
    parser.add_argument(
        "--reciters",
        type=int,
        default=0,
        help="limit how many reciters are fetched (0 = all)",
    )
    parser.add_argument(
        "--out",
        default=None,
        metavar="DIR",
        help="write the dataset into DIR instead of the default output directory",
    )
    args = parser.parse_args(argv)

    root = args.out or (SMOKE_DIR if args.smoke else OUT_DIR)
    chapter_ids = [1, 2] if args.smoke else list(range(1, 115))
    last_chapter = max(chapter_ids)

    os.makedirs(os.path.join(root, "timings"), exist_ok=True)
    print(f"output: {os.path.abspath(root)}")

    chapters = fetch_chapters()
    if args.smoke:
        chapters = [c for c in chapters if c["id"] in chapter_ids]
    _write(root, "chapters.json", chapters)
    print(f"  chapters.json: {len(chapters)} entries")

    ayahs = fetch_ayahs(chapter_ids)
    total_verses = sum(len(v) for v in ayahs.values())
    if not args.smoke:
        assert total_verses == 6236, f"expected 6236 ayahs, got {total_verses}"
    _write(root, "ayahs.json", ayahs)
    print(f"  ayahs.json: {total_verses} ayahs")

    translation = fetch_translation(chapter_ids)
    _write(root, "translation.json", translation)
    print(f"  translation.json: {sum(len(v) for v in translation.values())} ayahs")

    verses_count_by_id = {c["id"]: c["verses_count"] for c in chapters}
    # In smoke mode verses_count still comes from the full metadata so that the
    # validation logic under test is the real one, not a truncated version.
    if args.smoke:
        full = {c["id"]: c["verses_count"] for c in fetch_chapters()}
        verses_count_by_id = {cid: full[cid] for cid in chapter_ids}
        for cid in chapter_ids:
            if len(ayahs[str(cid)]) != full[cid]:
                print(
                    f"  note: smoke surah {cid} text has {len(ayahs[str(cid)])} "
                    f"of {full[cid]} ayahs (partial fetch)"
                )

    reciters = fetch_reciters()
    if args.reciters:
        reciters = reciters[: args.reciters]
    if args.smoke:
        reciters = reciters[:2]

    def build(rec: dict) -> tuple:
        try:
            chapters_map = fetch_timings(rec["id"], verses_count_by_id, chapter_ids)
            return rec, chapters_map, None
        except (ValueError, RuntimeError, KeyError) as exc:
            return rec, None, str(exc)

    kept = []
    problems = []
    # `kept` is what reciters.json is written from, so its first element is
    # the default reciter the app falls back to -- only that reciter's word
    # segments are bundled (spec 2.2: ~3 MB each, every reciter would blow the
    # 25 MB budget on its own).
    default_chapters: dict | None = None
    with ThreadPoolExecutor(max_workers=min(WORKERS, max(1, len(reciters)))) as pool:
        for rec, chapters_map, error in pool.map(build, reciters):
            if error:
                problems.append(f"reciter {rec['id']} ({rec['name']}): {error}")
                print(f"  DROPPED {rec['id']} {rec['name']}: {error}")
                continue

            validate_reciter({**rec, "chapters": chapters_map})
            is_default = not kept
            kept.append(rec)
            if is_default:
                default_chapters = chapters_map
            else:
                # Only the default reciter's segments ship; no other record
                # keeps a copy, and the timing writer only reads
                # ranges/audio_url anyway.
                for entry in chapters_map.values():
                    entry.pop("segments", None)
            # One compact file per reciter, not one per chapter.
            _write(
                root,
                f"timings/recitation-{rec['id']}.json",
                {
                    cid: {"ranges": e["ranges"], "audio_url": e["audio_url"]}
                    for cid, e in chapters_map.items()
                },
            )
            smallest = min(e["audio_bytes"] for e in chapters_map.values())
            print(
                f"  kept {rec['id']:>2} {rec['name']}"
                f"{'' if not rec.get('style') else ' ' + rec['style']}"
                f"  ({len(chapters_map)} surahs, smallest {smallest // 1024} KB)"
            )

    if not kept:
        print("FATAL: every reciter failed validation", file=sys.stderr)
        return 1

    _write(root, "reciters.json", kept)

    # `kept` is non-empty, so the branch above set this on the first kept
    # reciter.
    assert default_chapters is not None
    validate_segments(default_chapters)
    segments = {
        "reciter": kept[0]["id"],
        "chapters": {cid: entry["segments"] for cid, entry in default_chapters.items()},
    }
    _write(root, "segments.json", segments)
    print(
        f"  segments.json: {sum(len(v) for v in segments['chapters'].values())} ayahs "
        f"for reciter {segments['reciter']}"
    )

    total_bytes = directory_size(root)
    mb = total_bytes / 1e6
    status = "OK" if mb <= SIZE_BUDGET_MB else "OVER BUDGET"
    print(f"\nreciters kept: {len(kept)} / {len(reciters)}")
    for problem in problems:
        print(f"  dropped: {problem}")
    print(f"total bundled payload: {mb:.2f} MB (budget {SIZE_BUDGET_MB}) -> {status}")
    return 0 if mb <= SIZE_BUDGET_MB else 1


if __name__ == "__main__":
    sys.exit(main())
