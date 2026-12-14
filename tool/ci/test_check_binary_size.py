"""Unit tests for check_binary_size.py."""

from __future__ import annotations

import contextlib
import io
import json
import os
import tempfile
import unittest
from pathlib import Path

import check_binary_size as gate


def _outside_path(name: str) -> Path:
    """An absolute path outside every trusted root on any platform."""
    return Path(os.sep) / "ssb-outside" / name


def _traversal_path(name: str) -> str:
    """A relative path with enough `..` segments to leave any root."""
    return os.sep.join([".."] * 12 + [name])


class CheckBinarySizeTest(unittest.TestCase):
    def test_total_size_of_file_and_tree(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            single = root / "single.bin"
            single.write_bytes(b"x" * 10)
            self.assertEqual(gate.total_size(single), 10)

            tree = root / "tree"
            (tree / "nested").mkdir(parents=True)
            (tree / "a.bin").write_bytes(b"a" * 4)
            (tree / "nested" / "b.bin").write_bytes(b"b" * 6)
            self.assertEqual(gate.total_size(tree), 10)

    def test_within_budget_passes(self) -> None:
        rows = gate.compare({"web": 102}, {"web": 100})
        self.assertEqual(rows, [])

    def test_two_percent_growth_passes_three_percent_fails(self) -> None:
        self.assertEqual(gate.compare({"web": 103}, {"web": 100}), [])
        rows = gate.compare({"web": 104}, {"web": 100})
        self.assertEqual(len(rows), 1)
        self.assertIn("`web`", rows[0])

    def test_missing_baseline_is_skipped(self) -> None:
        self.assertEqual(gate.compare({"new": 999}, {}), [])

    def test_write_baseline_round_trip(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            artifact = root / "app.bin"
            artifact.write_bytes(b"x" * 128)
            baseline = root / "baseline.json"
            code = gate.main(
                [
                    "--artifact",
                    f"app={artifact}",
                    "--baseline",
                    str(baseline),
                    "--write-baseline",
                ]
            )
            self.assertEqual(code, 0)
            self.assertEqual(
                json.loads(baseline.read_text(encoding="utf-8")),
                {"app": 128},
            )

    def test_cli_fails_on_regression(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            artifact = root / "app.bin"
            artifact.write_bytes(b"x" * 120)
            baseline = root / "baseline.json"
            baseline.write_text(json.dumps({"app": 100}), encoding="utf-8")
            summary = root / "summary.md"
            code = gate.main(
                [
                    "--artifact",
                    f"app={artifact}",
                    "--baseline",
                    str(baseline),
                    "--summary",
                    str(summary),
                ]
            )
            self.assertEqual(code, 1)
            self.assertIn("app", summary.read_text(encoding="utf-8"))


class PathGuardTest(unittest.TestCase):
    """Every CLI path is guarded before it reaches a file sink."""

    def setUp(self) -> None:
        self._directory = tempfile.TemporaryDirectory()
        self.addCleanup(self._directory.cleanup)
        self.root = Path(self._directory.name)
        self.artifact = self.root / "app.bin"
        self.artifact.write_bytes(b"x" * 16)
        self.baseline = self.root / "baseline.json"
        self.baseline.write_text("{}", encoding="utf-8")

    def _run(self, argv: list[str]) -> tuple[int, str]:
        stderr = io.StringIO()
        with (
            contextlib.redirect_stdout(io.StringIO()),
            contextlib.redirect_stderr(stderr),
        ):
            code = gate.main(argv)
        return code, stderr.getvalue()

    def test_rejects_a_traversal_artifact(self) -> None:
        code, err = self._run(
            [
                "--artifact",
                f"app={_traversal_path('app.bin')}",
                "--baseline",
                str(self.baseline),
            ]
        )

        self.assertEqual(code, 1)
        self.assertIn("--artifact app", err)
        self.assertIn("trusted roots", err)

    def test_rejects_an_artifact_outside_the_roots(self) -> None:
        code, err = self._run(
            [
                "--artifact",
                f"app={_outside_path('app.bin')}",
                "--baseline",
                str(self.baseline),
            ]
        )

        self.assertEqual(code, 1)
        self.assertIn("--artifact app", err)

    def test_rejects_a_baseline_outside_the_roots(self) -> None:
        code, err = self._run(
            [
                "--artifact",
                f"app={self.artifact}",
                "--baseline",
                str(_outside_path("baseline.json")),
            ]
        )

        self.assertEqual(code, 1)
        self.assertIn("--baseline", err)

    def test_rejects_a_summary_outside_the_roots(self) -> None:
        code, err = self._run(
            [
                "--artifact",
                f"app={self.artifact}",
                "--baseline",
                str(self.baseline),
                "--summary",
                str(_outside_path("summary.md")),
            ]
        )

        self.assertEqual(code, 1)
        self.assertIn("--summary", err)

    def test_accepts_an_artifact_directory_under_a_trusted_root(self) -> None:
        directory = self.root / "bundle"
        (directory / "nested").mkdir(parents=True)
        (directory / "nested" / "a.bin").write_bytes(b"a" * 4)
        baseline = self.root / "sizes.json"

        code, err = self._run(
            [
                "--artifact",
                f"bundle={directory}",
                "--baseline",
                str(baseline),
                "--write-baseline",
            ]
        )

        self.assertEqual(code, 0, err)
        self.assertEqual(
            json.loads(baseline.read_text(encoding="utf-8")), {"bundle": 4}
        )


if __name__ == "__main__":
    unittest.main()
