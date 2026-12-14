"""Unit tests for check_outdated_deps.py."""

from __future__ import annotations

import contextlib
import io
import json
import os
import tempfile
import unittest
from pathlib import Path
from typing import Any

import check_outdated_deps as gate
import path_guard


def _outside_path(name: str) -> Path:
    """An absolute path outside every trusted root on any platform."""
    return Path(os.sep) / "ssb-outside" / name


def _traversal_path(name: str) -> str:
    """A relative path with enough `..` segments to leave any root."""
    return os.sep.join([".."] * 12 + [name])


def _package(
    name: str,
    current: str,
    latest: str,
    *,
    kind: str = "direct",
) -> dict[str, Any]:
    return {
        "package": name,
        "kind": kind,
        "current": {"version": current},
        "latest": {"version": latest},
    }


class CheckOutdatedDepsTest(unittest.TestCase):
    def _payload(self, *packages: dict[str, Any]) -> dict[str, Any]:
        return {"packages": list(packages)}

    def test_within_window_passes(self) -> None:
        payload = self._payload(
            _package("one_behind", "1.5.0", "2.0.0"),
            _package("same", "3.1.0", "3.2.0"),
        )
        self.assertEqual(gate.violations(payload), [])

    def test_two_major_versions_behind_fails(self) -> None:
        payload = self._payload(_package("old", "1.0.0", "3.0.0"))
        rows = gate.violations(payload)
        self.assertEqual(len(rows), 1)
        self.assertIn("`old`", rows[0])
        self.assertIn("2", rows[0])

    def test_transitive_packages_are_ignored(self) -> None:
        payload = self._payload(
            _package("transitive", "1.0.0", "9.0.0", kind="transitive")
        )
        self.assertEqual(gate.violations(payload), [])

    def test_dev_dependency_counts_as_direct(self) -> None:
        payload = self._payload(_package("dev", "1.0.0", "3.0.0", kind="dev"))
        self.assertEqual(len(gate.violations(payload)), 1)

    def test_custom_lag_threshold(self) -> None:
        payload = self._payload(_package("one_behind", "1.0.0", "2.0.0"))
        self.assertEqual(gate.violations(payload, max_major_lag=2), [])
        self.assertEqual(len(gate.violations(payload, max_major_lag=1)), 1)

    def test_invalid_json_is_reported(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "outdated.json"
            path.write_text("{not json", encoding="utf-8")
            with self.assertRaises(ValueError):
                gate.load_outdated(path)

    def test_cli_exit_code_and_summary(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            payload_path = root / "outdated.json"
            payload_path.write_text(
                json.dumps(self._payload(_package("old", "1.0.0", "3.0.0"))),
                encoding="utf-8",
            )
            summary = root / "summary.md"
            code = gate.main(["--input", str(payload_path), "--summary", str(summary)])
            self.assertEqual(code, 1)
            self.assertIn("old", summary.read_text(encoding="utf-8"))


class PathGuardTest(unittest.TestCase):
    """The saved payload, the repo used as cwd and the summary are guarded."""

    def setUp(self) -> None:
        self._directory = tempfile.TemporaryDirectory()
        self.addCleanup(self._directory.cleanup)
        self.root = Path(self._directory.name)
        self.payload = self.root / "outdated.json"
        self.payload.write_text(
            json.dumps({"packages": []}),
            encoding="utf-8",
        )

    def _run(self, argv: list[str]) -> tuple[int, str]:
        stderr = io.StringIO()
        with (
            contextlib.redirect_stdout(io.StringIO()),
            contextlib.redirect_stderr(stderr),
        ):
            code = gate.main(argv)
        return code, stderr.getvalue()

    def test_rejects_a_traversal_input(self) -> None:
        code, err = self._run(["--input", _traversal_path("outdated.json")])

        self.assertEqual(code, 1)
        self.assertIn("--input", err)
        self.assertIn("trusted roots", err)

    def test_rejects_an_input_outside_the_roots(self) -> None:
        code, err = self._run(["--input", str(_outside_path("outdated.json"))])

        self.assertEqual(code, 1)
        self.assertIn("--input", err)

    def test_rejects_a_repo_outside_the_roots_before_running_flutter(self) -> None:
        code, err = self._run(["--repo", str(_outside_path("repo"))])

        self.assertEqual(code, 1)
        self.assertIn("--repo", err)
        self.assertNotIn("flutter pub outdated failed", err)

    def test_rejects_a_summary_outside_the_roots(self) -> None:
        code, err = self._run(
            ["--input", str(self.payload), "--summary", str(_outside_path("s.md"))]
        )

        self.assertEqual(code, 1)
        self.assertIn("--summary", err)

    def test_accepts_the_working_directory_as_the_repo(self) -> None:
        self.assertEqual(
            path_guard.resolve_trusted_path(".", flag="--repo", allow_root=True),
            os.path.realpath(os.getcwd()),
        )

    def test_accepts_an_input_and_summary_under_a_trusted_root(self) -> None:
        summary = self.root / "summary.md"

        code, err = self._run(["--input", str(self.payload), "--summary", str(summary)])

        self.assertEqual(code, 0, err)
        self.assertIn("Dependency freshness", summary.read_text(encoding="utf-8"))


if __name__ == "__main__":
    unittest.main()
