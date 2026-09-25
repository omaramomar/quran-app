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
  * word `segments` are stripped entirely -- they are ~476 B/ayah against 19 B
    for the bare range, and their word indices restart mid-ayah.

Usage:
    python3 fetch_data.py            # full dataset into ../QuranData
    python3 fetch_data.py --smoke    # 2 surahs, 2 reciters, into ../QuranData-smoke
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
OUT_DIR = os.path.join(SCRIPT_DIR, "..", "QuranData")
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

    Drops `duration` (negative upstream) and `segments` (word indices restart
    mid-ayah, and they quadruple the payload). ~173 KB -> ~5 KB per chapter.
    """
    out = []
    for item in raw:
        start = int(item["timestamp_from"])
        end = int(item["timestamp_to"])
        out.append([start, end])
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
    """{surah_id: {ranges, audio_url, audio_bytes, verses_count}} for one reciter.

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

        audio_url = audio_file.get("audio_url") or ""
        out[str(cid)] = {
            "ranges": ranges,
            "audio_url": audio_url,
            "audio_bytes": probe_audio(audio_url),
            "verses_count": want,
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
    args = parser.parse_args(argv)

    root = SMOKE_DIR if args.smoke else OUT_DIR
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
    with ThreadPoolExecutor(max_workers=min(WORKERS, max(1, len(reciters)))) as pool:
        for rec, chapters_map, error in pool.map(build, reciters):
            if error:
                problems.append(f"reciter {rec['id']} ({rec['name']}): {error}")
                print(f"  DROPPED {rec['id']} {rec['name']}: {error}")
                continue

            validate_reciter({**rec, "chapters": chapters_map})
            kept.append(rec)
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
