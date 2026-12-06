#!/usr/bin/env python3
"""Build QuranData/tajweed.json from quran.com's Uthmani-tajweed edition.

The upstream verse text is HTML-ish: plain runs with
``<tajweed class=RULE>…</tajweed>`` around the letters a rule applies to, plus
``<span class=end>١</span>`` ayah markers. The API also serves the same text in
two orthographies, and the tajweed edition's is not byte-identical to
``ayahs.json`` (e.g. ١:٦ uses ٲ where ayahs.json uses ٰ), so spans cannot be
indexed against the local text. The edition's own characters are stored.

The markup nests: a silent letter can carry its own ``<tajweed>`` inside a
madd run (2:190 does), so the runs are read with an HTML parser and a stack.
A regular expression stops at the inner closing tag and leaves raw markup in
the verse, which is what the previous version of this script did.

Stored form, per ayah, is a single string where a rule run is wrapped in
``\\x01<rule index>\\x02 … \\x03``. This is ~35% smaller than the HTML and needs
no regular expression at launch: ``Tajweed.segments(from:rules:)`` in
QuranCore walks the string once.

    python3 Scripts/fetch_tajweed.py            # writes QuranData/tajweed.json
    python3 Scripts/fetch_tajweed.py --check    # verify the file is current

The data is the Uthmani-tajweed text from Quran.com (QuranEnc/quran.com
dataset, CC BY 4.0); the app attributes it on the About screen.
"""

from __future__ import annotations

import argparse
import json
import sys
import urllib.request
from html.parser import HTMLParser
from pathlib import Path

API = "https://api.quran.com/api/v4/quran/verses/uthmani_tajweed"
ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "Resources" / "QuranData" / "tajweed.json"

# One verse ships malformed markup: the opening `<tajweed>` of a madd run is
# missing, which leaves a stray `>` and an unmatched closing tag in the middle
# of 32:3. The letters themselves are intact, so the tag is restored rather
# than the verse rewritten; without this the page shows a `>` in the Quran.
UPSTREAM_REPAIRS = {
    "32:3": [
        (
            "فْتَرَ>ٮٰ</tajweed>",
            "فْتَرَ<tajweed class=madda_normal>ٮٰ</tajweed>",
        )
    ],
}


class Runs(HTMLParser):
    """Collects ``(rule, text)`` runs from the edition's markup.

    ``<tajweed>`` opens a run and ``</tajweed>`` closes it; the innermost open
    run owns the text, which is what makes a silent letter inside a madd span
    come out as its own run instead of as literal markup. ``<span class=end>``
    is the ayah number, which the app draws itself, so it is skipped.
    """

    def __init__(self) -> None:
        super().__init__(convert_charrefs=True)
        self.open_runs: list[str | None] = []
        self.skipping = 0
        self.runs: list[tuple[str | None, str]] = []

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        if tag == "tajweed":
            self.open_runs.append(dict(attrs).get("class"))
        elif tag == "span" and dict(attrs).get("class") == "end":
            self.skipping += 1

    def handle_endtag(self, tag: str) -> None:
        if tag == "tajweed":
            if self.open_runs:
                self.open_runs.pop()
        elif tag == "span" and self.skipping:
            self.skipping -= 1

    def handle_data(self, data: str) -> None:
        if self.skipping or not data:
            return
        rule = self.open_runs[-1] if self.open_runs else None
        # The parser may hand one run over in several chunks (an entity, an
        # inner tag boundary); they are one run unless the rule changed.
        if self.runs and self.runs[-1][0] == rule:
            self.runs[-1] = (rule, self.runs[-1][1] + data)
        else:
            self.runs.append((rule, data))


def encode(text: str, rules: list[str], index: dict[str, int]) -> str:
    """Replace every rule run with a marker run; drop the ayah-end marker."""
    parser = Runs()
    parser.feed(text)
    parser.close()
    out: list[str] = []
    for rule, run in parser.runs:
        if rule is None:
            out.append(run)
            continue
        if rule not in index:
            index[rule] = len(rules)
            rules.append(rule)
        out.append(f"\x01{index[rule]}\x02{run}\x03")
    return "".join(out).rstrip()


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
        text = verse["text_uthmani_tajweed"]
        for broken, fixed in UPSTREAM_REPAIRS.get(verse["verse_key"], ()):
            text = text.replace(broken, fixed)
        chapters.setdefault(str(chapter), []).append(encode(text, rules, index))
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
