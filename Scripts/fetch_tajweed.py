#!/usr/bin/env python3
"""Build QuranData/tajweed.json from quran.com's Uthmani-tajweed edition.

The upstream verse text is HTML-ish: plain runs with
``<tajweed class=RULE>…</tajweed>`` around the letters a rule applies to, plus
``<span class=end>١</span>`` ayah markers. The API also serves the same text in
two orthographies, and the tajweed edition's is not byte-identical to
``ayahs.json`` (e.g. ١:٦ uses ٲ where ayahs.json uses ٰ), so spans cannot be
indexed against the local text. The edition's own characters are stored.

Stored form, per ayah, is a single string where a rule run is wrapped in
``\\x01<rule index>\\x02 … \\x03``. This is ~35% smaller than the HTML and needs
no regular expression at launch: ``Tajweed.spans(from:)`` in QuranCore walks
the string once.

    python3 Scripts/fetch_tajweed.py            # writes QuranData/tajweed.json
    python3 Scripts/fetch_tajweed.py --check    # verify the file is current

The data is the Uthmani-tajweed text from Quran.com (QuranEnc/quran.com
dataset, CC BY 4.0); the app attributes it on the About screen.
"""

from __future__ import annotations

import argparse
import json
import re
import sys
import urllib.request
from pathlib import Path

API = "https://api.quran.com/api/v4/quran/verses/uthmani_tajweed"
ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "QuranData" / "tajweed.json"

TAG = re.compile(r"<tajweed class=([a-z_]+)>(.*?)</tajweed>", re.S)
END = re.compile(r"<span class=end>.*?</span>", re.S)
ANY_TAG = re.compile(r"<[^>]+>")


def encode(text: str, rules: list[str], index: dict[str, int]) -> str:
    """Replace every rule run with a marker run; drop the ayah-end marker."""
    text = END.sub("", text).rstrip()
    out: list[str] = []
    pos = 0
    for match in TAG.finditer(text):
        out.append(text[pos : match.start()])
        rule = match.group(1)
        if rule not in index:
            index[rule] = len(rules)
            rules.append(rule)
        out.append(f"\x01{index[rule]}\x02{match.group(2)}\x03")
        pos = match.end()
    out.append(text[pos:])
    return "".join(out)


def build() -> dict:
    request = urllib.request.Request(
        API, headers={"User-Agent": "quran-app-tajweed/1.0"}
    )
    with urllib.request.urlopen(request, timeout=90) as response:
        payload = json.load(response)
    verses = payload["verses"]
    if len(verses) != 6236:
        raise SystemExit(f"expected 6236 verses, got {len(verses)}")

    rules: list[str] = []
    index: dict[str, int] = {}
    chapters: dict[str, list[str]] = {}
    for verse in verses:
        chapter = int(verse["verse_key"].split(":")[0])
        chapters.setdefault(str(chapter), []).append(
            encode(verse["text_uthmani_tajweed"], rules, index)
        )
    if list(chapters) != [str(i) for i in range(1, 115)]:
        raise SystemExit("chapter ids are not 1...114")

    return {
        "source": "quran.com uthmani_tajweed",
        "rules": rules,
        "chapters": chapters,
    }


def serialise(data: dict) -> str:
    return json.dumps(data, ensure_ascii=False, separators=(",", ":"))


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--check",
        action="store_true",
        help="fail if QuranData/tajweed.json differs from a fresh fetch",
    )
    args = parser.parse_args()

    text = serialise(build())
    if args.check:
        current = OUT.read_text(encoding="utf-8") if OUT.exists() else ""
        if current != text:
            print(
                "tajweed.json is stale — run Scripts/fetch_tajweed.py", file=sys.stderr
            )
            return 1
        print("tajweed.json is current")
        return 0

    OUT.write_text(text, encoding="utf-8")
    print(f"wrote {OUT.relative_to(ROOT)} ({len(text.encode()) / 1e6:.2f} MB)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
