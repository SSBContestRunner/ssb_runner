"""Unit tests for check_outdated_deps.py."""

from __future__ import annotations

import json
import tempfile
import unittest
from pathlib import Path
from typing import Any

import check_outdated_deps as gate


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
            code = gate.main(
                ["--input", str(payload_path), "--summary", str(summary)]
            )
            self.assertEqual(code, 1)
            self.assertIn("old", summary.read_text(encoding="utf-8"))


if __name__ == "__main__":
    unittest.main()
