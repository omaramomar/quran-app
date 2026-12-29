#!/usr/bin/env python3
"""Fetch strict-murattal reciter data into QuranData/timings/.

Three sources:
  A) quran.com v4 chapter_recitations (IDs with real per-ayah timestamps):
     97 Yasser Al-Dosari, 88 Mustafa Ismail, 129 Mahmoud Ali Al-Banna.
  B) Derived timestamps for Ali Jaber (24): per-ayah HEAD content-lengths of
     EveryAyah 64 kbps CBR cuts -> cumulative ranges, linearly rescaled to
     the real per-surah duration of the 320 kbps archive.org recording.
  C) Maher Al-Muaiqly (52): quran-pro-content's measured full-surah timings
     for its archive.org audio item (64 kbps, all 114 surahs).

Output format matches the app loader exactly:
  {"<chapter>": {"ranges": [[from_ms, to_ms], ...], "audio_url": "..."}}
with len(ranges) == verses_count (validated against QuranData/chapters.json).
"""

import json
import os
import re
import struct
import sys
import time
from concurrent.futures import ThreadPoolExecutor, as_completed
from urllib.parse import quote
from urllib.request import Request, urlopen

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TIMINGS = os.path.join(ROOT, "Resources", "QuranData", "timings")
UA = {"User-Agent": "Mozilla/5.0 (quran-player build)"}

QURAN_DOT_COM = {
    97: "Yasser Al-Dosari",
    88: "Mustafa Ismail",
    129: "Mahmoud Ali Al-Banna",
}
DERIVED = {
    24: ("Ali Jaber", "Ali_Jaber_64kbps"),
}

# Ali Jaber full-surah audio: archive.org item with 114 MP3s at 320 kbps /
# 44.1 kHz. Its durations track the EveryAyah cuts much more closely than
# the old mp3quran recording, so derived boundaries need only tiny rescaling.
ALI_JABER_ARCHIVE = "002SAlBaqarah"
ALI_JABER_PATTERN = r"^(\d{3})S_.*\.mp3$"

# Maher Al-Muaiqly: quran-pro-content timings measured against the matching
# archive.org item (114 MP3s at 64 kbps / 22.05 kHz). Each chapter's timings
# include the basmala as index 0 except Al-Fatihah and At-Tawbah.
MAHER_TIMINGS_URL = (
    "https://raw.githubusercontent.com/adilbenmoussa/quran-pro-content/"
    "main/timings/muaiqly-r1.json"
)
MAHER_ARCHIVE = "quranpro-maher-al-muaiqly"


chapters = json.load(open(os.path.join(ROOT, "Resources", "QuranData", "chapters.json")))
verses = {int(c["id"]): c["verses_count"] for c in chapters}


def http(url, method="GET", range_=None, timeout=25):
    headers = dict(UA)
    if range_:
        headers["Range"] = f"bytes={range_}"
    req = Request(url, headers=headers, method=method)
    with urlopen(req, timeout=timeout) as r:
        return r.status, dict(r.headers), r.read()


def content_length(url):
    for attempt in range(4):
        try:
            status, headers, _ = http(url, method="HEAD")
            if status in (200, 206):
                return int(
                    headers.get("Content-Length") or headers.get("content-length")
                )
        except Exception:
            pass
        time.sleep(1.5 * (attempt + 1))
    raise RuntimeError(f"HEAD failed: {url}")


def mp3_bitrate_kbps(url):
    """Parse bitrate from the first real MP3 frame, past any ID3v2 tag."""
    last_error = None
    for attempt in range(6):
        try:
            return _mp3_bitrate_kbps_once(url)
        except Exception as exc:
            last_error = exc
            time.sleep(1.5 * (attempt + 1))
    raise RuntimeError(f"bitrate failed after 6 attempts: {url}: {last_error}")


def _mp3_bitrate_kbps_once(url):
    status, _, body = http(url, range_="0-511")
    offset = 0
    if body[:3] == b"ID3":
        if len(body) < 10:
            raise RuntimeError(f"truncated ID3 header: {url}")
        # ID3v2 synchsafe size, then the tag body.
        size = (body[6] << 21) | (body[7] << 14) | (body[8] << 7) | body[9]
        offset = 10 + size + (10 if body[5] & 0x10 else 0)
        if offset >= len(body):
            _, _, body = http(url, range_=f"{offset}-{offset + 511}")
            offset = 0
    i = -1
    for index in range(offset, len(body) - 3):
        if body[index] == 0xFF and (body[index + 1] & 0xE0) == 0xE0:
            i = index
            break
    if i < 0 or i + 3 >= len(body):
        raise RuntimeError(f"no frame sync: {url}")
    b1, b2 = body[i + 1], body[i + 2]
    version_bits = (b1 >> 3) & 0x03  # 3=MPEG1, 2=MPEG2, 0=MPEG2.5
    layer_bits = (b1 >> 1) & 0x03  # 1=Layer III
    bitrate_idx = (b2 >> 4) & 0x0F
    if layer_bits != 1 or bitrate_idx in (0, 15):
        raise RuntimeError(f"unexpected header: {url}")
    if version_bits == 3:  # MPEG1 Layer III
        table = [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320]
    else:  # MPEG2 / 2.5 Layer III
        table = [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160]
    return table[bitrate_idx]


def fetch_quran_dot_com(rid):
    out = {}

    def one(ch):
        url = (
            f"https://api.quran.com/api/v4/chapter_recitations/{rid}/{ch}?segments=true"
        )
        for attempt in range(4):
            try:
                status, _, body = http(url)
                af = json.loads(body).get("audio_file") or {}
                ts = af.get("timestamps") or []
                if ts and af.get("audio_url"):
                    return ch, {
                        "ranges": [
                            [t["timestamp_from"], t["timestamp_to"]] for t in ts
                        ],
                        "audio_url": af["audio_url"],
                    }
            except Exception:
                pass
            time.sleep(1.5 * (attempt + 1))
        return ch, None

    with ThreadPoolExecutor(max_workers=8) as pool:
        futs = [pool.submit(one, ch) for ch in range(1, 115)]
        for f in as_completed(futs):
            ch, entry = f.result()
            if entry is None:
                raise RuntimeError(f"quran.com id {rid} chapter {ch}: no timestamps")
            out[ch] = entry
    return out


def archive_metadata(item):
    status, _, body = http(f"https://archive.org/metadata/{item}", timeout=40)
    if status != 200:
        raise RuntimeError(f"archive metadata failed: {item}: HTTP {status}")
    return json.loads(body)


def archive_audio_files(item, pattern, require_length=True):
    """Map chapter number -> archive.org audio file using a regex pattern."""
    out = {}
    for f in archive_metadata(item).get("files", []):
        name = f.get("name", "")
        match = re.match(pattern, name)
        if not match:
            continue
        ch = int(match.group(1))
        entry = {"name": name}
        if require_length:
            entry["length_ms"] = round(float(f["length"]) * 1000)
        out[ch] = entry
    missing = [ch for ch in range(1, 115) if ch not in out]
    if missing:
        raise RuntimeError(f"archive {item}: missing chapters {missing}")
    return out


def archive_audio_url(item, name):
    return f"https://archive.org/download/{item}/{quote(name, safe='')}"


def fetch_quran_pro(rid, label, files):
    """Absolute ranges from quran-pro-content, stripping the basmala row."""
    status, _, body = http(MAHER_TIMINGS_URL, timeout=40)
    if status != 200:
        raise RuntimeError(f"quran-pro timings failed: HTTP {status}")
    payload = json.loads(body)
    surahs = payload.get("surahs") or []
    if len(surahs) != 114:
        raise RuntimeError(f"quran-pro timings: {len(surahs)} surahs")

    out = {}
    for ch in range(1, 115):
        entries = surahs[ch - 1]
        if ch > 1 and entries and entries[0][0] == 0:
            entries = entries[1:]
        if len(entries) != verses[ch]:
            raise RuntimeError(
                f"{label} ch{ch}: {len(entries)} ranges != {verses[ch]} verses"
            )
        out[ch] = {
            "ranges": [[int(e[1]), int(e[2])] for e in entries],
            "audio_url": archive_audio_url(MAHER_ARCHIVE, files[ch]["name"]),
            "format": "mp3",
            "bitrate_kbps": 64,
        }
    return out


def quran_com_audio_url(rid, ch):
    url = f"https://api.quran.com/api/v4/chapter_recitations/{rid}/{ch}"
    for attempt in range(4):
        try:
            status, _, body = http(url)
            af = json.loads(body).get("audio_file") or {}
            if af.get("audio_url"):
                return af["audio_url"]
        except Exception:
            pass
        time.sleep(1.5 * (attempt + 1))
    raise RuntimeError(f"quran.com id {rid} chapter {ch}: no audio_url")


def fetch_derived(rid, folder):
    def ayah_ms(ch, ayah):
        url = f"https://everyayah.com/data/{folder}/{ch:03d}{ayah:03d}.mp3"
        size = content_length(url)
        return (ch, ayah), size

    jobs = []
    for ch in range(1, 115):
        for ayah in range(1, verses[ch] + 1):
            jobs.append((ch, ayah))
    cache_path = os.path.join(TIMINGS, f".ayah-sizes-{folder}.json")
    sizes = {}
    if os.path.exists(cache_path):
        sizes = {
            tuple(map(int, key.split(":"))): value
            for key, value in json.load(open(cache_path)).items()
        }
    missing = [job for job in jobs if tuple(job) not in sizes]
    print(f"    {len(missing)}/{len(jobs)} HEAD requests to everyayah ({folder}) ...", flush=True)

    done = 0
    with ThreadPoolExecutor(max_workers=24) as pool:
        futs = [pool.submit(ayah_ms, ch, ayah) for ch, ayah in missing]
        for f in as_completed(futs):
            key, size = f.result()
            sizes[key] = size
            done += 1
            if done % 1000 == 0:
                print(f"      {done}/{len(missing)}", flush=True)
    with open(cache_path, "w") as f:
        json.dump({f"{ch}:{ayah}": size for (ch, ayah), size in sizes.items()}, f)

    # CBR bitrate from folder samples (verified constant per folder)
    bitrate = None
    for (ch, ayah), _ in list(sizes.items())[:6]:
        bitrate = mp3_bitrate_kbps(
            f"https://everyayah.com/data/{folder}/{ch:03d}{ayah:03d}.mp3"
        )
        break
    print(f"    CBR bitrate: {bitrate} kbps", flush=True)

    if rid != 24:
        raise RuntimeError(f"no derived source configured for reciter {rid}")
    archive_files = archive_audio_files(ALI_JABER_ARCHIVE, ALI_JABER_PATTERN)
    audio_urls = {
        ch: archive_audio_url(ALI_JABER_ARCHIVE, archive_files[ch]["name"])
        for ch in range(1, 115)
    }

    def source_total_ms(ch):
        """Real per-surah duration and bitrate from the full-surah file."""
        kbps = mp3_bitrate_kbps(audio_urls[ch])
        return archive_files[ch]["length_ms"], kbps

    out = {}
    for ch in range(1, 115):
        bounds = [0]
        acc_ms = 0.0
        for ayah in range(1, verses[ch] + 1):
            acc_ms += sizes[(ch, ayah)] * 8 / (bitrate * 1000) * 1000
            bounds.append(acc_ms)
        actual, kbps = source_total_ms(ch)
        factor = actual / acc_ms if 0 < acc_ms else 1.0
        if abs(factor - 1.0) > 0.05:
            print(
                f"    WARN ch{ch}: derived {acc_ms / 1000:.1f}s vs source "
                f"{actual / 1000:.1f}s (factor {factor:.3f}) - check recording match",
                flush=True,
            )
        ranges = []
        for ayah in range(1, verses[ch] + 1):
            start = round(bounds[ayah - 1] * factor)
            end = round(bounds[ayah] * factor)
            if end <= start:
                end = start + 1
            ranges.append([start, end])
        assert len(ranges) == verses[ch], f"ch{ch}: {len(ranges)} != {verses[ch]}"
        out[ch] = {
            "ranges": ranges,
            "audio_url": audio_urls[ch],
            "format": "mp3",
            "bitrate_kbps": kbps,
        }
    return out


def validate(rid, data, label):
    assert sorted(map(int, data.keys())) == list(range(1, 115)), (
        f"{label}: chapters incomplete"
    )
    for ch in range(1, 115):
        entry = data[str(ch)] if str(ch) in data else data[ch]
        assert len(entry["ranges"]) == verses[ch], f"{label} ch{ch}: range count"
        prev = 0
        for start, end in entry["ranges"]:
            assert 0 <= start < end, f"{label} ch{ch}: bad range {start},{end}"
            assert start >= prev - 1, f"{label} ch{ch}: non-monotonic"
            prev = end
        assert entry["audio_url"].startswith("http"), f"{label} ch{ch}: audio_url"
    print(f"  OK {label}: 114 chapters, {sum(verses.values())} ayah ranges")


def main():
    os.makedirs(TIMINGS, exist_ok=True)
    only = {int(x) for x in sys.argv[1:]}
    for rid, label in QURAN_DOT_COM.items():
        if only and rid not in only:
            continue
        print(f"[{rid}] {label}: quran.com timestamps ...", flush=True)
        data = fetch_quran_dot_com(rid)
        validate(rid, data, label)
        with open(os.path.join(TIMINGS, f"recitation-{rid}.json"), "w") as f:
            json.dump(data, f, separators=(",", ":"))
        print(f"  written recitation-{rid}.json", flush=True)

    for rid, (label, folder) in DERIVED.items():
        if only and rid not in only:
            continue
        print(f"[{rid}] {label}: derived timestamps ({folder}) ...", flush=True)
        data = fetch_derived(rid, folder)
        validate(rid, data, label)
        with open(os.path.join(TIMINGS, f"recitation-{rid}.json"), "w") as f:
            json.dump(data, f, separators=(",", ":"))
        print(f"  written recitation-{rid}.json", flush=True)

    if not only or 52 in only:
        print("[52] Maher Al-Muaiqly: quran-pro timings ...", flush=True)
        files = archive_audio_files(MAHER_ARCHIVE, r"^(\d{3})\.mp3$", require_length=False)
        data = fetch_quran_pro(52, "Maher Al-Muaiqly", files)
        validate(52, data, "Maher Al-Muaiqly")
        with open(os.path.join(TIMINGS, "recitation-52.json"), "w") as f:
            json.dump(data, f, separators=(",", ":"))
        print("  written recitation-52.json", flush=True)

    print("ALL DONE")


if __name__ == "__main__":
    sys.exit(main())
