"""Unit tests for check_osv_severity.py."""

from __future__ import annotations

import json
import tempfile
import unittest
from pathlib import Path
from typing import Any

import check_osv_severity as gate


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


if __name__ == "__main__":
    unittest.main()
