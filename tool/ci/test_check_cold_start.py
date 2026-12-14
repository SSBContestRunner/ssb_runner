"""Unit tests for check_cold_start.py."""

from __future__ import annotations

import json
import tempfile
import unittest
from pathlib import Path

import check_cold_start


def _line(**fields: int) -> str:
    pairs = " ".join(f"{key}={value}" for key, value in fields.items())
    return '2026-12-14T10:00:00.000Z INFO  boot      msg="boot timeline" ' + pairs


class ParseBootMsTest(unittest.TestCase):
    def test_prefers_the_process_wide_metric(self) -> None:
        text = "\n".join(
            [
                _line(main_to_first_frame_ms=300),
                _line(
                    process_to_first_frame_ms=1200,
                    main_to_first_frame_ms=310,
                ),
            ]
        )

        self.assertEqual(
            check_cold_start.parse_boot_ms(text),
            ("process_to_first_frame_ms", 1200),
        )

    def test_falls_back_to_the_dart_metric(self) -> None:
        text = _line(main_to_first_frame_ms=450)

        self.assertEqual(
            check_cold_start.parse_boot_ms(text),
            ("main_to_first_frame_ms", 450),
        )

    def test_ignores_unrelated_lines(self) -> None:
        text = "\n".join(
            [
                '2026-12-14T10:00:00.000Z INFO  boot      msg="app_ready" '
                "main_to_first_frame_ms=120",
                'msg="boot timeline" main_to_first_frame_ms=',
            ]
        )

        self.assertIsNone(check_cold_start.parse_boot_ms(text))

    def test_returns_none_without_a_timeline(self) -> None:
        self.assertIsNone(check_cold_start.parse_boot_ms(""))


class CompareTest(unittest.TestCase):
    def test_flags_growth_above_the_budget(self) -> None:
        self.assertAlmostEqual(check_cold_start.compare(1210, 1000), 21.0)

    def test_allows_growth_at_the_budget(self) -> None:
        self.assertIsNone(check_cold_start.compare(1100, 1000))

    def test_allows_an_improvement(self) -> None:
        self.assertIsNone(check_cold_start.compare(900, 1000))

    def test_ignores_a_non_positive_baseline(self) -> None:
        self.assertIsNone(check_cold_start.compare(900, 0))


class MainTest(unittest.TestCase):
    def setUp(self) -> None:
        self._directory = tempfile.TemporaryDirectory()
        self.addCleanup(self._directory.cleanup)
        self.root = Path(self._directory.name)
        self.log = self.root / "latest.log"
        self.baseline = self.root / "cold_start_baseline.json"
        self.log.write_text(_line(main_to_first_frame_ms=500), encoding="utf-8")

    def test_write_baseline_records_the_measurement(self) -> None:
        exit_code = check_cold_start.main(
            [
                "--log",
                str(self.log),
                "--baseline",
                str(self.baseline),
                "--write-baseline",
            ]
        )

        self.assertEqual(exit_code, 0)
        self.assertEqual(
            json.loads(self.baseline.read_text(encoding="utf-8")),
            {"main_to_first_frame_ms": 500},
        )

    def test_passes_within_the_budget(self) -> None:
        self.baseline.write_text(
            json.dumps({"main_to_first_frame_ms": 480}), encoding="utf-8"
        )

        exit_code = check_cold_start.main(
            ["--log", str(self.log), "--baseline", str(self.baseline)]
        )

        self.assertEqual(exit_code, 0)

    def test_fails_above_the_budget(self) -> None:
        self.baseline.write_text(
            json.dumps({"main_to_first_frame_ms": 400}), encoding="utf-8"
        )

        exit_code = check_cold_start.main(
            ["--log", str(self.log), "--baseline", str(self.baseline)]
        )

        self.assertEqual(exit_code, 1)

    def test_bootstraps_when_the_metric_is_missing(self) -> None:
        self.baseline.write_text(
            json.dumps({"process_to_first_frame_ms": 1000}), encoding="utf-8"
        )

        exit_code = check_cold_start.main(
            ["--log", str(self.log), "--baseline", str(self.baseline)]
        )

        self.assertEqual(exit_code, 0)

    def test_fails_without_a_timeline(self) -> None:
        self.log.write_text("no timeline here\n", encoding="utf-8")

        exit_code = check_cold_start.main(
            ["--log", str(self.log), "--baseline", str(self.baseline)]
        )

        self.assertEqual(exit_code, 1)


if __name__ == "__main__":
    unittest.main()
