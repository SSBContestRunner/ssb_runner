"""Unit tests for check_osv_severity.py."""

from __future__ import annotations

import contextlib
import io
import json
import os
import tempfile
import unittest
from pathlib import Path
from typing import Any

import check_osv_severity as gate


def _outside_path(name: str) -> Path:
    """An absolute path outside every trusted root on any platform."""
    return Path(os.sep) / "ssb-outside" / name


def _traversal_path(name: str) -> str:
    """A relative path with enough `..` segments to leave any root."""
    return os.sep.join([".."] * 12 + [name])


def _sarif(results: list[dict[str, Any]], **rule_props: Any) -> dict[str, Any]:
    return {
        "runs": [
            {
                "tool": {
                    "driver": {
                        "rules": [
                            {
                                "id": "GHSA-test",
                                "properties": rule_props,
                            }
                        ]
                    }
                },
                "results": results,
            }
        ]
    }


class CheckOsvSeverityTest(unittest.TestCase):
    def test_result_security_severity_blocks(self) -> None:
        sarif = _sarif(
            [
                {
                    "ruleId": "GHSA-test",
                    "message": {"text": "RCE"},
                    "properties": {"security-severity": "9.8"},
                }
            ]
        )
        rows = gate.blocking_findings(sarif)
        self.assertEqual(len(rows), 1)
        self.assertIn("GHSA-test", rows[0])

    def test_rule_severity_label_blocks(self) -> None:
        sarif = _sarif(
            [{"ruleId": "GHSA-test", "message": {"text": "x"}}],
            severity="CRITICAL",
        )
        self.assertEqual(len(gate.blocking_findings(sarif)), 1)

    def test_low_score_passes(self) -> None:
        sarif = _sarif(
            [
                {
                    "ruleId": "GHSA-test",
                    "message": {"text": "low"},
                    "properties": {"security-severity": "4.3"},
                }
            ]
        )
        self.assertEqual(gate.blocking_findings(sarif), [])

    def test_level_error_without_score_blocks(self) -> None:
        sarif = _sarif([{"ruleId": "GHSA-test", "level": "error"}])
        self.assertEqual(len(gate.blocking_findings(sarif)), 1)

    def test_invalid_sarif_is_reported(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "osv.sarif"
            path.write_text("not json", encoding="utf-8")
            with self.assertRaises(json.JSONDecodeError):
                gate.evaluate(path)

    def test_cli_exit_codes(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            failing = root / "failing.sarif"
            failing.write_text(
                json.dumps(
                    _sarif(
                        [
                            {
                                "ruleId": "GHSA-test",
                                "properties": {"security-severity": "8.0"},
                            }
                        ]
                    )
                ),
                encoding="utf-8",
            )
            passing = root / "passing.sarif"
            passing.write_text(json.dumps(_sarif([])), encoding="utf-8")
            self.assertEqual(gate.main([str(failing)]), 1)
            self.assertEqual(gate.main([str(passing)]), 0)


class PathGuardTest(unittest.TestCase):
    """The SARIF path and the summary sink are guarded CLI paths."""

    def setUp(self) -> None:
        self._directory = tempfile.TemporaryDirectory()
        self.addCleanup(self._directory.cleanup)
        self.root = Path(self._directory.name)
        self.sarif = self.root / "osv.sarif"
        self.sarif.write_text(json.dumps(_sarif([])), encoding="utf-8")

    def _run(self, argv: list[str]) -> tuple[int, str]:
        stderr = io.StringIO()
        with (
            contextlib.redirect_stdout(io.StringIO()),
            contextlib.redirect_stderr(stderr),
        ):
            code = gate.main(argv)
        return code, stderr.getvalue()

    def test_rejects_a_traversal_sarif_path(self) -> None:
        code, err = self._run([_traversal_path("osv.sarif")])

        self.assertEqual(code, 2)
        self.assertIn("sarif", err)
        self.assertIn("trusted roots", err)

    def test_rejects_a_sarif_path_outside_the_roots(self) -> None:
        code, err = self._run([str(_outside_path("osv.sarif"))])

        self.assertEqual(code, 2)
        self.assertIn("sarif", err)

    def test_rejects_a_summary_outside_the_roots(self) -> None:
        code, err = self._run(
            [str(self.sarif), "--summary", str(_outside_path("summary.md"))]
        )

        self.assertEqual(code, 2)
        self.assertIn("--summary", err)

    def test_accepts_a_sarif_and_summary_under_a_trusted_root(self) -> None:
        summary = self.root / "summary.md"

        code, err = self._run([str(self.sarif), "--summary", str(summary)])

        self.assertEqual(code, 0, err)
        self.assertIn("OSV severity gate", summary.read_text(encoding="utf-8"))


if __name__ == "__main__":
    unittest.main()
