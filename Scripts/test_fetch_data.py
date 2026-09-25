#!/usr/bin/env python3
"""Unit tests for the data pipeline. No network access anywhere."""

import contextlib
import io
import json
import os
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import fetch_data  # noqa: E402
from fetch_data import (  # noqa: E402
    AUDIO_RANGE_RE,
    MIN_AUDIO_BYTES,
    SIZE_BUDGET_MB,
    _write,
    directory_size,
    fetch_timings,
    strip_segments,
    strip_timings,
    validate_reciter,
    validate_segments,
)


def make_reciter(chapters):
    return {"id": 7, "name": "Test", "style": None, "chapters": chapters}


def good_ranges(count):
    return [[i * 1000, i * 1000 + 900] for i in range(count)]


def good_segments(count):
    """Two words inside every ayah range, in start order."""
    return [
        [
            [1, float(i * 1000), float(i * 1000 + 450)],
            [2, float(i * 1000 + 450), float(i * 1000 + 900)],
        ]
        for i in range(count)
    ]


def segment_record(count):
    """The chapter record `fetch_timings` builds, without any network."""
    return {
        "ranges": good_ranges(count),
        "audio_url": "https://x/1.mp3",
        "audio_bytes": 700 * 1024,
        "verses_count": count,
        "segments": good_segments(count),
    }


class StripTimingsTest(unittest.TestCase):
    def test_keeps_only_from_and_to(self):
        raw = [
            {
                "timestamp_from": 0,
                "timestamp_to": 6300,
                "duration": -35850,
                "segments": [[1, 0, 6300]],
            },
            {
                "timestamp_from": 6300,
                "timestamp_to": 16440,
                "duration": -35850,
                "segments": [[1, 6300, 16440]],
            },
        ]
        self.assertEqual(strip_timings(raw), [[0, 6300], [6300, 16440]])

    def test_negative_duration_is_ignored_not_fatal(self):
        # Documented landmine: upstream reports duration: -35850 for 2:234.
        raw = [{"timestamp_from": 0, "timestamp_to": 1, "duration": -35850}]
        self.assertEqual(strip_timings(raw), [[0, 1]])

    def test_stripping_shrinks_payload_substantially(self):
        raw = [
            {
                "timestamp_from": i,
                "timestamp_to": i + 10,
                "duration": 10,
                "segments": [[w, i, i + 10] for w in range(1, 12)],
            }
            for i in range(0, 10000, 10)
        ]
        stripped = strip_timings(raw)
        self.assertEqual(len(stripped), 1000)
        self.assertLess(len(json.dumps(stripped)), len(json.dumps(raw)) / 3)


class ValidateReciterTest(unittest.TestCase):
    def test_valid_reciter_passes(self):
        rec = make_reciter(
            {
                "1": {
                    "ranges": good_ranges(7),
                    "audio_url": "https://x/1.mp3",
                    "verses_count": 7,
                }
            }
        )
        self.assertIsNone(validate_reciter(rec))

    def test_count_mismatch_rejected(self):
        rec = make_reciter(
            {
                "1": {
                    "ranges": good_ranges(6),
                    "audio_url": "https://x/1.mp3",
                    "verses_count": 7,
                }
            }
        )
        with self.assertRaises(ValueError) as ctx:
            validate_reciter(rec)
        self.assertIn("count mismatch 6 != 7", str(ctx.exception))

    def test_non_ascending_rejected(self):
        rec = make_reciter(
            {
                "1": {
                    "ranges": [[100, 200], [50, 150]],
                    "audio_url": "u",
                    "verses_count": 2,
                }
            }
        )
        with self.assertRaises(ValueError) as ctx:
            validate_reciter(rec)
        self.assertIn("not ascending", str(ctx.exception))

    def test_non_positive_range_rejected(self):
        rec = make_reciter(
            {"1": {"ranges": [[100, 100]], "audio_url": "u", "verses_count": 1}}
        )
        with self.assertRaises(ValueError) as ctx:
            validate_reciter(rec)
        self.assertIn("non-positive", str(ctx.exception))

    def test_missing_audio_url_rejected(self):
        rec = make_reciter(
            {"1": {"ranges": good_ranges(1), "audio_url": "", "verses_count": 1}}
        )
        with self.assertRaises(ValueError) as ctx:
            validate_reciter(rec)
        self.assertIn("missing audio_url", str(ctx.exception))

    def test_no_chapters_rejected(self):
        with self.assertRaises(ValueError):
            validate_reciter({"id": 1, "name": "x", "style": None, "chapters": {}})

    def test_problem_report_names_the_chapter_and_is_truncated(self):
        ranges = [[100, 200], [50, 150]]
        chapters = {
            str(c): {"ranges": ranges, "audio_url": "u", "verses_count": 2}
            for c in range(1, 20)
        }
        with self.assertRaises(ValueError) as ctx:
            validate_reciter(make_reciter(chapters))
        message = str(ctx.exception)
        self.assertIn("ch1", message)
        self.assertLessEqual(message.count(";"), 3, "problem list must be capped")


class ContentRangeParsingTest(unittest.TestCase):
    def test_parses_total_from_content_range(self):
        match = AUDIO_RANGE_RE.search("bytes 0-1/95778386")
        self.assertIsNotNone(match)
        self.assertEqual(int(match.group(1)), 95778386)

    def test_rejects_unparseable_header(self):
        self.assertIsNone(AUDIO_RANGE_RE.search("items 0-1/100"))
        self.assertIsNone(AUDIO_RANGE_RE.search(""))

    def test_minimum_audio_floor_sits_below_real_chapters(self):
        # Smallest real chapter (An-Nas) is ~700 KB; stubs are a few KB.
        self.assertEqual(MIN_AUDIO_BYTES, 50 * 1024)
        self.assertLess(MIN_AUDIO_BYTES, 700 * 1024)


class OutputTest(unittest.TestCase):
    def test_write_produces_minified_utf8_json(self):
        with tempfile.TemporaryDirectory() as tmp:
            size = _write(tmp, "chapters.json", [{"name_arabic": "الفاتحة"}])
            path = os.path.join(tmp, "chapters.json")
            with open(path, encoding="utf-8") as handle:
                text = handle.read()
            self.assertEqual(os.path.getsize(path), size)
            self.assertNotIn("\n", text)
            self.assertIn("الفاتحة", text)
            self.assertEqual(json.loads(text)[0]["name_arabic"], "الفاتحة")

    def test_write_creates_nested_directories(self):
        with tempfile.TemporaryDirectory() as tmp:
            _write(tmp, "timings/recitation-7.json", {"1": {"ranges": [[0, 1]]}})
            self.assertTrue(
                os.path.exists(os.path.join(tmp, "timings", "recitation-7.json"))
            )

    def test_directory_size_sums_every_file(self):
        with tempfile.TemporaryDirectory() as tmp:
            _write(tmp, "a.json", [1, 2, 3])
            _write(tmp, "nested/b.json", [1, 2, 3])
            self.assertEqual(
                directory_size(tmp),
                os.path.getsize(os.path.join(tmp, "a.json"))
                + os.path.getsize(os.path.join(tmp, "nested", "b.json")),
            )


class BudgetTest(unittest.TestCase):
    def test_budget_is_sane(self):
        self.assertLessEqual(SIZE_BUDGET_MB, 25)
        self.assertGreater(SIZE_BUDGET_MB, 5)


class StripSegmentsTest(unittest.TestCase):
    def test_strip_segments_keeps_word_bounds(self):
        ranges = [[0, 900], [1000, 1900]]
        timestamps = [
            {"segments": [[1, 10.5, 400.0], [2, 400.0, 900]]},
            {"segments": [[7, 1000, 1900.0]]},
        ]
        self.assertEqual(
            strip_segments(timestamps, ranges),
            [[[1, 10.5, 400.0], [2, 400.0, 900.0]], [[7, 1000.0, 1900.0]]],
        )
        for ayah in strip_segments(timestamps, ranges):
            for word, start, end in ayah:
                self.assertIsInstance(word, int)
                self.assertIsInstance(start, float)
                self.assertIsInstance(end, float)
        # Upstream's `10680.0` form survives as a float, unchanged.
        self.assertEqual(
            strip_segments([{"segments": [[1, 10680.0, 11200.0]]}], [[10680, 11200]]),
            [[[1, 10680.0, 11200.0]]],
        )

    def test_strip_segments_drops_malformed_entry(self):
        # Documented upstream defect: chapters 2/13 append duplicate
        # sentinels with no end time ([19, 278793], [405867]).
        timestamps = [
            {
                "segments": [
                    [1, 0.0, 450.0],
                    [1, 450.0],  # len 2: dropped
                    [450.0],  # len 1: dropped
                    [2, 450.0, 900.0],
                    [3, 900.0, 900.0, 900.0],  # len 4: dropped
                ]
            }
        ]
        self.assertEqual(
            strip_segments(timestamps, [[0, 900]]),
            [[[1, 0.0, 450.0], [2, 450.0, 900.0]]],
        )

    def test_strip_segments_rejects_inverted_range(self):
        with self.assertRaises(ValueError) as ctx:
            strip_segments([{"segments": [[1, 500.0, 100.0]]}], [[0, 900]])
        self.assertIn("ends before it starts", str(ctx.exception))

    def test_strip_segments_rejects_word_below_one(self):
        with self.assertRaises(ValueError) as ctx:
            strip_segments([{"segments": [[0, 0.0, 900.0]]}], [[0, 900]])
        self.assertIn("word number 0 < 1", str(ctx.exception))

    def test_strip_segments_clamps_past_ayah_end(self):
        # 458 ayahs end their last word 45-55 ms past the frozen ayah range;
        # clamped so the word keeps its highlight inside the ayah.
        self.assertEqual(
            strip_segments([{"segments": [[2, 400.0, 945.0]]}], [[0, 900]]),
            [[[2, 400.0, 900.0]]],
        )

    def test_strip_segments_drops_unreachable_tail(self):
        # A segment starting at/past the ayah end can never match a time
        # while this ayah is current (571 of them on reciter 2).
        self.assertEqual(
            strip_segments(
                [{"segments": [[1, 0.0, 450.0], [2, 900.0, 1200.0]]}],
                [[0, 900]],
            ),
            [[[1, 0.0, 450.0]]],
        )

    def test_strip_segments_rejects_start_before_ayah(self):
        with self.assertRaises(ValueError) as ctx:
            strip_segments([{"segments": [[1, -1.0, 900.0]]}], [[0, 900]])
        self.assertIn("outside its ayah range", str(ctx.exception))

    def test_strip_segments_sorts_by_start(self):
        # The "later segment in array order wins" tie-break in
        # TimingLookup.wordIndex only holds if array order is start order.
        timestamps = [
            {
                "segments": [
                    [3, 600.0, 900.0],
                    [1, 0.0, 600.0],
                    [2, 300.0, 600.0],
                ]
            }
        ]
        self.assertEqual(
            strip_segments(timestamps, [[0, 900]]),
            [[[1, 0.0, 600.0], [2, 300.0, 600.0], [3, 600.0, 900.0]]],
        )

    def test_strip_segments_keeps_restarted_word_numbers(self):
        # Documented landmine (spec 2.1): 2:235 emits 18,19,20 twice. Kept
        # verbatim -- matching is by containment, never by index.
        words = [
            [17, 0.0, 500.0],
            [18, 500.0, 1000.0],
            [19, 1000.0, 1500.0],
            [20, 1500.0, 2000.0],
            [18, 2000.0, 2500.0],
            [19, 2500.0, 3000.0],
        ]
        self.assertEqual(
            strip_segments([{"segments": [list(w) for w in words]}], [[0, 3000]]),
            [words],
        )


class ValidateSegmentsTest(unittest.TestCase):
    def test_valid_segments_pass(self):
        chapters = {"1": segment_record(7), "2": segment_record(4)}
        self.assertIsNone(validate_segments(chapters))

    def test_validate_segments_rejects_count_mismatch(self):
        rec = segment_record(7)
        rec["segments"] = rec["segments"][:6]
        with self.assertRaises(ValueError) as ctx:
            validate_segments({"1": rec})
        self.assertIn("segment count mismatch 6 != 7", str(ctx.exception))

    def test_validate_segments_rejects_empty_ayah(self):
        rec = segment_record(7)
        rec["segments"][3] = []
        with self.assertRaises(ValueError) as ctx:
            validate_segments({"1": rec})
        self.assertIn("ch1 ayah 4: no segments", str(ctx.exception))

    def test_validate_segments_rejects_segment_before_ayah(self):
        rec = segment_record(4)
        rec["segments"][1][0][1] = -1.0
        with self.assertRaises(ValueError) as ctx:
            validate_segments({"1": rec})
        self.assertIn("starts before its ayah", str(ctx.exception))

    def test_validate_segments_rejects_segment_after_ayah(self):
        rec = segment_record(4)
        rec["segments"][1][-1][2] = rec["ranges"][1][1] + 1.0
        with self.assertRaises(ValueError) as ctx:
            validate_segments({"1": rec})
        self.assertIn("ends after its ayah", str(ctx.exception))

    def test_validate_segments_rejects_malformed_entry(self):
        rec = segment_record(4)
        rec["segments"][2][0] = [1, 1000.0]  # len 2
        with self.assertRaises(ValueError) as ctx:
            validate_segments({"1": rec})
        self.assertIn("malformed", str(ctx.exception))


class FetchTimingsSegmentsTest(unittest.TestCase):
    @mock.patch.object(fetch_data, "probe_audio", return_value=95_778_386)
    @mock.patch.object(fetch_data, "get")
    def test_fetch_timings_stores_segments(self, m_get, _m_probe):
        timestamps = [
            {
                "timestamp_from": i * 1000,
                "timestamp_to": i * 1000 + 900,
                "duration": -35850,
                "segments": [
                    [1, float(i * 1000), float(i * 1000 + 450)],
                    [2, float(i * 1000 + 450), float(i * 1000 + 900)],
                ],
            }
            for i in range(7)
        ]
        m_get.return_value = {
            "audio_file": {"audio_url": "https://x/1.mp3", "timestamps": timestamps}
        }
        chapters = fetch_timings(2, {1: 7}, [1])
        # The frozen Stage 1 output shape is untouched.
        self.assertEqual(
            chapters["1"]["ranges"], [[i * 1000, i * 1000 + 900] for i in range(7)]
        )
        self.assertEqual(chapters["1"]["verses_count"], 7)
        self.assertEqual(len(chapters["1"]["segments"]), 7)
        self.assertEqual(
            chapters["1"]["segments"][0], [[1, 0.0, 450.0], [2, 450.0, 900.0]]
        )


def fake_chapters():
    return [
        {
            "id": 1,
            "name_simple": "Al-Fatihah",
            "name_arabic": "الفاتحة",
            "translated_name": "The Opener",
            "verses_count": 7,
            "revelation_place": "Makkah",
            "pages": [1, 1],
        },
        {
            "id": 2,
            "name_simple": "Al-Baqarah",
            "name_arabic": "البقرة",
            "translated_name": "The Cow",
            "verses_count": 4,
            "revelation_place": "Madinah",
            "pages": [2, 3],
        },
    ]


def fake_fetch_timings(reciter_id, verses_count_by_id, chapter_ids):
    out = {}
    for cid in chapter_ids:
        record = segment_record(verses_count_by_id[cid])
        record["audio_url"] = f"https://x/{reciter_id}/{cid}.mp3"
        out[str(cid)] = record
    return out


class SegmentsOutputTest(unittest.TestCase):
    """`main` writes segments.json for the first reciter in reciters.json."""

    RECITERS = [
        {"id": 2, "name": "First", "style": None},
        {"id": 3, "name": "Second", "style": None},
    ]

    def run_pipeline(self, tmp, reciters, timings=None):
        ayahs = {"1": [f"1:{i}" for i in range(7)], "2": [f"2:{i}" for i in range(4)]}
        patches = [
            mock.patch.object(
                fetch_data, "fetch_chapters", return_value=fake_chapters()
            ),
            mock.patch.object(fetch_data, "fetch_ayahs", return_value=ayahs),
            mock.patch.object(
                fetch_data,
                "fetch_translation",
                return_value={
                    k: [f"t{i}" for i in range(len(v))] for k, v in ayahs.items()
                },
            ),
            mock.patch.object(fetch_data, "fetch_reciters", return_value=reciters),
            mock.patch.object(
                fetch_data, "fetch_timings", side_effect=timings or fake_fetch_timings
            ),
        ]
        with patches[0], patches[1], patches[2], patches[3], patches[4]:
            buffer = io.StringIO()
            with contextlib.redirect_stdout(buffer):
                code = fetch_data.main(["--smoke", "--out", tmp])
        return code, buffer.getvalue()

    def read_json(self, tmp, name):
        with open(os.path.join(tmp, name), encoding="utf-8") as handle:
            return json.load(handle)

    def test_segments_written_for_default_reciter_only(self):
        with tempfile.TemporaryDirectory() as tmp:
            code, _output = self.run_pipeline(tmp, self.RECITERS)
            self.assertEqual(code, 0)
            segments = self.read_json(tmp, "segments.json")
            kept = self.read_json(tmp, "reciters.json")
            self.assertEqual(segments["reciter"], kept[0]["id"])
            self.assertEqual(segments["reciter"], 2)
            self.assertEqual(sorted(segments["chapters"]), ["1", "2"])
            # Every reciter's timing file is still written, and still carries
            # only the frozen Stage 1 shape.
            for reciter in kept:
                timing = self.read_json(tmp, f"timings/recitation-{reciter['id']}.json")
                self.assertEqual(set(timing["1"]), {"ranges", "audio_url"})

    def test_segments_count_matches_verses_count(self):
        with tempfile.TemporaryDirectory() as tmp:
            code, _output = self.run_pipeline(tmp, self.RECITERS)
            self.assertEqual(code, 0)
            segments = self.read_json(tmp, "segments.json")
            for chapter in self.read_json(tmp, "chapters.json"):
                ayahs = segments["chapters"][str(chapter["id"])]
                self.assertEqual(len(ayahs), chapter["verses_count"])
                for ayah in ayahs:
                    self.assertTrue(ayah, "every ayah needs at least one segment")

    def test_default_reciter_is_the_first_one_kept(self):
        def flaky(reciter_id, verses_count_by_id, chapter_ids):
            if reciter_id == 2:
                raise ValueError("upstream broke")
            return fake_fetch_timings(reciter_id, verses_count_by_id, chapter_ids)

        with tempfile.TemporaryDirectory() as tmp:
            code, output = self.run_pipeline(tmp, self.RECITERS, timings=flaky)
            self.assertEqual(code, 0)
            self.assertIn("DROPPED 2", output)
            kept = self.read_json(tmp, "reciters.json")
            self.assertEqual([rec["id"] for rec in kept], [3])
            segments = self.read_json(tmp, "segments.json")
            self.assertEqual(segments["reciter"], kept[0]["id"])
            self.assertEqual(len(segments["chapters"]), 2)


if __name__ == "__main__":
    unittest.main(verbosity=2)
