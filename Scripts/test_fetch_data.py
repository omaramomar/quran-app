#!/usr/bin/env python3
"""Unit tests for the data pipeline. No network access anywhere."""

import json
import os
import sys
import tempfile
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from fetch_data import (  # noqa: E402
    AUDIO_RANGE_RE,
    MIN_AUDIO_BYTES,
    SIZE_BUDGET_MB,
    _write,
    directory_size,
    strip_timings,
    validate_reciter,
)


def make_reciter(chapters):
    return {"id": 7, "name": "Test", "style": None, "chapters": chapters}


def good_ranges(count):
    return [[i * 1000, i * 1000 + 900] for i in range(count)]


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


if __name__ == "__main__":
    unittest.main(verbosity=2)
