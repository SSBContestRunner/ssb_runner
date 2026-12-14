"""Unit tests for check_cold_start.py."""

from __future__ import annotations

import contextlib
import io
import json
import os
import tempfile
import unittest
from pathlib import Path
from unittest import mock

import check_cold_start
import path_guard


def _line(**fields: int) -> str:
    pairs = " ".join(f"{key}={value}" for key, value in fields.items())
    return '2026-12-14T10:00:00.000Z INFO  boot      msg="boot timeline" ' + pairs


def _outside_path(name: str) -> Path:
    """An absolute path outside every trusted root on any platform."""
    return Path(os.sep) / "ssb-outside" / name


def _traversal_path(name: str) -> str:
    """A relative path with enough `..` segments to leave any root."""
    return os.sep.join([".."] * 12 + [name])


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


class BaselineKeyTest(unittest.TestCase):
    def test_scopes_the_key_by_platform(self) -> None:
        self.assertEqual(
            check_cold_start.baseline_key("main_to_first_frame_ms", "macos"),
            "macos:main_to_first_frame_ms",
        )
        self.assertEqual(
            check_cold_start.baseline_key("process_to_first_frame_ms", "windows"),
            "windows:process_to_first_frame_ms",
        )

    def test_keeps_the_bare_metric_without_a_platform(self) -> None:
        self.assertEqual(
            check_cold_start.baseline_key("main_to_first_frame_ms"),
            "main_to_first_frame_ms",
        )

    def test_ignores_a_blank_platform(self) -> None:
        self.assertEqual(
            check_cold_start.baseline_key("main_to_first_frame_ms", "  "),
            "main_to_first_frame_ms",
        )


class CompareTest(unittest.TestCase):
    def test_flags_growth_above_the_budget(self) -> None:
        self.assertAlmostEqual(check_cold_start.compare(1210, 1000), 21.0)

    def test_allows_growth_at_the_budget(self) -> None:
        self.assertIsNone(check_cold_start.compare(1100, 1000))

    def test_allows_an_improvement(self) -> None:
        self.assertIsNone(check_cold_start.compare(900, 1000))

    def test_ignores_a_non_positive_baseline(self) -> None:
        self.assertIsNone(check_cold_start.compare(900, 0))


class PathGuardTest(unittest.TestCase):
    """The guard every gate script runs before touching a CLI path."""

    def setUp(self) -> None:
        self._directory = tempfile.TemporaryDirectory()
        self.addCleanup(self._directory.cleanup)
        self.root = Path(self._directory.name)
        self.log = self.root / "latest.log"
        self.log.write_text(_line(main_to_first_frame_ms=500), encoding="utf-8")
        self.baseline = self.root / "cold_start_baseline.json"
        self.baseline.write_text("{}", encoding="utf-8")

    def _run(self, argv: list[str]) -> tuple[int, str]:
        stderr = io.StringIO()
        with contextlib.redirect_stderr(stderr):
            code = check_cold_start.main(argv)
        return code, stderr.getvalue()

    def test_accepts_paths_under_the_temp_root(self) -> None:
        self.assertEqual(
            path_guard.resolve_trusted_path(self.log, flag="--log"),
            os.path.realpath(self.log),
        )

    def test_accepts_a_path_under_the_tool_directory(self) -> None:
        committed = path_guard.TOOL_DIR / "cold_start_baseline.json"
        self.assertEqual(
            path_guard.resolve_trusted_path(committed, flag="--baseline"),
            os.path.realpath(committed),
        )

    def test_ignores_a_filesystem_root(self) -> None:
        outside = _outside_path("latest.log")
        with mock.patch.object(path_guard.os, "getcwd", lambda: os.sep):
            roots = path_guard.trusted_roots()
            self.assertNotIn(os.path.realpath(os.sep), roots)
            with self.assertRaises(ValueError):
                path_guard.resolve_trusted_path(outside, flag="--log")

    def test_trusts_the_runner_temp_directory_when_it_is_set(self) -> None:
        runner_temp = self.root / "runner-temp"

        with mock.patch.dict(os.environ, {"RUNNER_TEMP": str(runner_temp)}):
            roots = path_guard.trusted_roots()

        self.assertIn(os.path.realpath(runner_temp), roots)

    def test_rejects_a_traversal_path(self) -> None:
        with self.assertRaises(ValueError) as ctx:
            path_guard.resolve_trusted_path(_traversal_path("passwd"), flag="--log")
        self.assertIn("--log", str(ctx.exception))
        self.assertIn("trusted roots", str(ctx.exception))

    def test_rejects_an_absolute_path_outside_the_roots(self) -> None:
        with self.assertRaises(ValueError):
            path_guard.resolve_trusted_path(_outside_path("latest.log"), flag="--log")

    def test_rejects_a_sibling_that_shares_the_root_prefix(self) -> None:
        base = self.root / "base"
        (base / "root").mkdir(parents=True)
        sibling = base / "root-sibling"
        sibling.mkdir()
        target = sibling / "latest.log"
        target.write_text(_line(main_to_first_frame_ms=500), encoding="utf-8")

        with mock.patch.object(
            path_guard,
            "trusted_roots",
            lambda extra=(): (os.path.realpath(base / "root"),),
        ):
            with self.assertRaises(ValueError):
                path_guard.resolve_trusted_path(target, flag="--log")
            self.assertEqual(
                path_guard.resolve_trusted_path(
                    base / "root" / "latest.log", flag="--log"
                ),
                os.path.realpath(base / "root" / "latest.log"),
            )

    def test_the_root_itself_is_rejected_unless_it_is_a_measured_target(self) -> None:
        temp_root = Path(tempfile.gettempdir())

        with self.assertRaises(ValueError):
            path_guard.resolve_trusted_path(temp_root, flag="--baseline")
        self.assertEqual(
            path_guard.resolve_trusted_path(
                temp_root, flag="--artifact app", allow_root=True
            ),
            os.path.realpath(temp_root),
        )

    def test_cli_rejects_a_traversal_log_path(self) -> None:
        code, err = self._run(
            ["--log", _traversal_path("passwd"), "--baseline", str(self.baseline)]
        )

        self.assertEqual(code, 1)
        self.assertIn("--log", err)
        self.assertIn("trusted roots", err)

    def test_cli_rejects_a_baseline_outside_the_roots(self) -> None:
        code, err = self._run(
            ["--log", str(self.log), "--baseline", str(_outside_path("baseline.json"))]
        )

        self.assertEqual(code, 1)
        self.assertIn("--baseline", err)

    def test_cli_rejects_a_summary_outside_the_roots(self) -> None:
        self.baseline.write_text(
            json.dumps({"main_to_first_frame_ms": 480}), encoding="utf-8"
        )
        code, err = self._run(
            [
                "--log",
                str(self.log),
                "--baseline",
                str(self.baseline),
                "--summary",
                str(_outside_path("summary.md")),
            ]
        )

        self.assertEqual(code, 1)
        self.assertIn("--summary", err)

    def test_cli_writes_the_summary_under_a_trusted_root(self) -> None:
        self.baseline.write_text(
            json.dumps({"main_to_first_frame_ms": 480}), encoding="utf-8"
        )
        summary = self.root / "summary.md"

        code, _ = self._run(
            [
                "--log",
                str(self.log),
                "--baseline",
                str(self.baseline),
                "--summary",
                str(summary),
            ]
        )

        self.assertEqual(code, 0)
        self.assertIn("Cold-start regression", summary.read_text(encoding="utf-8"))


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

    def test_platform_write_records_the_scoped_key(self) -> None:
        exit_code = check_cold_start.main(
            [
                "--log",
                str(self.log),
                "--baseline",
                str(self.baseline),
                "--platform",
                "macos",
                "--write-baseline",
            ]
        )

        self.assertEqual(exit_code, 0)
        self.assertEqual(
            json.loads(self.baseline.read_text(encoding="utf-8")),
            {"macos:main_to_first_frame_ms": 500},
        )

    def test_platform_compare_uses_the_scoped_key(self) -> None:
        self.baseline.write_text(
            json.dumps({"macos:main_to_first_frame_ms": 480}), encoding="utf-8"
        )

        within = check_cold_start.main(
            [
                "--log",
                str(self.log),
                "--baseline",
                str(self.baseline),
                "--platform",
                "macos",
            ]
        )
        self.assertEqual(within, 0)

        self.baseline.write_text(
            json.dumps({"macos:main_to_first_frame_ms": 400}), encoding="utf-8"
        )
        above = check_cold_start.main(
            [
                "--log",
                str(self.log),
                "--baseline",
                str(self.baseline),
                "--platform",
                "macos",
            ]
        )
        self.assertEqual(above, 1)

    def test_platforms_do_not_overwrite_each_other(self) -> None:
        self.baseline.write_text("{}", encoding="utf-8")

        for platform, millis in (("macos", 500), ("linux", 620), ("windows", 900)):
            self.log.write_text(_line(main_to_first_frame_ms=millis), encoding="utf-8")
            exit_code = check_cold_start.main(
                [
                    "--log",
                    str(self.log),
                    "--baseline",
                    str(self.baseline),
                    "--platform",
                    platform,
                    "--write-baseline",
                ]
            )
            self.assertEqual(exit_code, 0)

        self.assertEqual(
            json.loads(self.baseline.read_text(encoding="utf-8")),
            {
                "linux:main_to_first_frame_ms": 620,
                "macos:main_to_first_frame_ms": 500,
                "windows:main_to_first_frame_ms": 900,
            },
        )

    def test_platform_ignores_the_legacy_bare_key(self) -> None:
        # A bare key is only read when --platform is omitted, so a platform run
        # asks for its own sample instead of silently reusing another one.
        self.baseline.write_text(
            json.dumps({"main_to_first_frame_ms": 100}), encoding="utf-8"
        )

        exit_code = check_cold_start.main(
            [
                "--log",
                str(self.log),
                "--baseline",
                str(self.baseline),
                "--platform",
                "macos",
            ]
        )

        self.assertEqual(exit_code, 0)

    def test_legacy_run_without_a_platform_reads_the_bare_key(self) -> None:
        self.baseline.write_text(
            json.dumps({"main_to_first_frame_ms": 400}), encoding="utf-8"
        )

        exit_code = check_cold_start.main(
            ["--log", str(self.log), "--baseline", str(self.baseline)]
        )

        self.assertEqual(exit_code, 1)


if __name__ == "__main__":
    unittest.main()
