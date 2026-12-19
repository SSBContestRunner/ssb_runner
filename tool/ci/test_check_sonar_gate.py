"""Unit tests for tool/ci/check_sonar_gate.py."""

from __future__ import annotations

import contextlib
import io
import json
import tempfile
import unittest
from collections.abc import Mapping
from pathlib import Path
from typing import Any
from urllib.error import HTTPError
from urllib.parse import parse_qs, urlparse, urlunparse

import check_sonar_gate as csg

PROJECT_KEY = "SSBContestRunner_ssb_runner"
TASK_ID = "AaJrn4BJNke6UCRIw3tU"
ANALYSIS_ID = "538d475f-16ec-475e-b6ef-bf30ae17c81a"
SONAR_ORIGIN = "https://sonarcloud.io"
TASK_URL = f"{SONAR_ORIGIN}/api/ce/task?id={TASK_ID}"
DASHBOARD_MAIN = f"{SONAR_ORIGIN}/dashboard?id={PROJECT_KEY}&branch=main"
DASHBOARD_PR = f"{SONAR_ORIGIN}/dashboard?id={PROJECT_KEY}&pullRequest=125"
TEST_TOKEN = "oidc-short-lived-token"
# The metric keys SonarCloud actually accepts (verified against
# /api/metrics/search). The historical `security_hotspots_to_review` and
# `new_security_hotspots_to_review` keys are rejected with HTTP 404.
EXPECTED_METRIC_KEYS = [
    "violations",
    "software_quality_security_issues",
    "new_violations",
    "new_software_quality_security_issues",
    "security_hotspots",
    "new_security_hotspots",
    "duplicated_lines_density",
    "new_duplicated_lines_density",
    "sqale_debt_ratio",
    "new_lines",
]


class _FakeResponse:
    def __init__(self, payload: Mapping[str, Any]) -> None:
        self._body = json.dumps(payload).encode("utf-8")

    def read(self) -> bytes:
        return self._body

    def __enter__(self) -> _FakeResponse:
        return self

    def __exit__(self, *_args: object) -> None:
        return None


def _write_report_task(
    directory: Path,
    *,
    server_url: str = SONAR_ORIGIN,
    ce_task_url: str = TASK_URL,
    dashboard_url: str = DASHBOARD_MAIN,
) -> Path:
    path = directory / "report-task.txt"
    path.write_text(
        "\n".join(
            [
                f"projectKey={PROJECT_KEY}",
                f"serverUrl={server_url}",
                f"ceTaskId={TASK_ID}",
                f"ceTaskUrl={ce_task_url}",
                f"dashboardUrl={dashboard_url}",
            ]
        )
        + "\n",
        encoding="utf-8",
    )
    return path


def _measures_payload(
    *,
    violations: int = 0,
    security: int = 0,
    new_violations: int | None = 0,
    new_security: int | None = 0,
    hotspots: int = 0,
    new_hotspots: int | None = 0,
    duplication: float = 0.0,
    new_duplication: float | None = 0.0,
    debt: float = 0.0,
    new_lines: int | str | None = 10,
) -> dict[str, Any]:
    measures: list[dict[str, Any]] = [
        {"metric": csg.METRIC_VIOLATIONS, "value": str(violations)},
        {"metric": csg.METRIC_SECURITY_ISSUES, "value": str(security)},
        {"metric": csg.METRIC_SECURITY_HOTSPOTS, "value": str(hotspots)},
        {"metric": csg.METRIC_DUPLICATED_LINES, "value": str(duplication)},
        {"metric": csg.METRIC_DEBT_RATIO, "value": str(debt)},
    ]
    new_code_values: tuple[tuple[str, int | float | str | None], ...] = (
        (csg.METRIC_NEW_SECURITY_HOTSPOTS, new_hotspots),
        (csg.METRIC_NEW_DUPLICATED_LINES, new_duplication),
        (csg.METRIC_NEW_VIOLATIONS, new_violations),
        (csg.METRIC_NEW_SECURITY_ISSUES, new_security),
        (csg.METRIC_NEW_LINES, new_lines),
    )
    for key, val in new_code_values:
        if val is not None:
            measures.append(
                {
                    "metric": key,
                    "periods": [{"index": 1, "value": str(val)}],
                }
            )
    return {"component": {"key": PROJECT_KEY, "measures": measures}}


def _build_opener(
    *,
    ce_statuses: list[str] | None = None,
    ce_extra: Mapping[str, Any] | None = None,
    gate_status: str = "OK",
    conditions: list[dict[str, Any]] | None = None,
    measures: dict[str, Any] | None = None,
    issues: list[dict[str, Any]] | None = None,
):
    status_queue = list(ce_statuses or [csg.STATUS_SUCCESS])
    calls: list[tuple[str, dict[str, list[str]], str]] = []

    def opener(req: Any, timeout: float = 30) -> _FakeResponse:
        del timeout
        parsed = urlparse(req.full_url)
        query = parse_qs(parsed.query)
        auth = req.headers.get("Authorization", "")
        calls.append((parsed.path, query, auth))

        if parsed.path == csg.CE_TASK_API_PATH:
            status = status_queue.pop(0) if status_queue else csg.STATUS_SUCCESS
            task: dict[str, Any] = {"id": TASK_ID, "status": status}
            if status == csg.STATUS_SUCCESS:
                task["analysisId"] = ANALYSIS_ID
            if ce_extra:
                task.update(ce_extra)
            return _FakeResponse({"task": task})

        if parsed.path == csg.PROJECT_STATUS_API_PATH:
            return _FakeResponse(
                {
                    "projectStatus": {
                        "status": gate_status,
                        "conditions": conditions or [],
                    }
                }
            )

        if parsed.path == csg.MEASURES_API_PATH:
            return _FakeResponse(measures or _measures_payload())

        if parsed.path == csg.ISSUES_SEARCH_API_PATH:
            return _FakeResponse({"issues": issues or []})

        raise AssertionError(f"Unexpected API path requested: {parsed.path}")

    return opener, calls


def _build_measures_error_opener(*, status_code: int = 404):
    """Opener that rejects the measures call the way an unknown metric key does."""
    opener, calls = _build_opener()

    def failing(req: Any, timeout: float = 30) -> _FakeResponse:
        parsed = urlparse(req.full_url)
        if parsed.path == csg.MEASURES_API_PATH:
            calls.append(
                (
                    parsed.path,
                    parse_qs(parsed.query),
                    req.headers.get("Authorization", ""),
                )
            )
            raise HTTPError(
                req.full_url,
                status_code,
                "Not Found",
                {},
                io.BytesIO(
                    b'{"errors": [{"msg": "The following metric keys are not '
                    b'found: security_hotspots_to_review"}]}'
                ),
            )
        return opener(req, timeout)

    return failing, calls


def _build_forbidden_opener(*, status_code: int = 403):
    opener, calls = _build_opener()

    def forbidden(req: Any, timeout: float = 30) -> _FakeResponse:
        parsed = urlparse(req.full_url)
        if parsed.path == csg.PROJECT_STATUS_API_PATH:
            calls.append(
                (
                    parsed.path,
                    parse_qs(parsed.query),
                    req.headers.get("Authorization", ""),
                )
            )
            raise HTTPError(
                req.full_url,
                status_code,
                "Forbidden",
                {},
                io.BytesIO(b'{"errors": [{"msg": "non main branch"}]}'),
            )
        return opener(req, timeout)

    return forbidden, calls


class CheckSonarGateTests(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self.root = Path(self._tmp.name)

    def _invoke(
        self,
        report_path: Path,
        opener: Any,
        env_extra: Mapping[str, str] | None = None,
    ) -> tuple[int, str]:
        env = {"SONAR_TOKEN": TEST_TOKEN}
        if env_extra:
            env.update(env_extra)
        stdout = io.StringIO()
        with contextlib.redirect_stdout(stdout):
            code = csg.run_gate(
                report_task_path=report_path,
                env=env,
                opener=opener,
                sleep_fn=lambda _sec: None,
            )
        return code, stdout.getvalue()

    def test_main_branch_passes_with_zero_issues_and_writes_summary(self) -> None:
        report_path = _write_report_task(self.root, dashboard_url=DASHBOARD_MAIN)
        summary_path = self.root / "summary.md"
        opener, calls = _build_opener(
            ce_statuses=["PENDING", "IN_PROGRESS", csg.STATUS_SUCCESS]
        )

        code, out = self._invoke(
            report_path,
            opener,
            {"GITHUB_STEP_SUMMARY": str(summary_path)},
        )

        self.assertEqual(code, 0)
        self.assertIn("SonarQube Quality Gate: PASSED", out)
        self.assertEqual(summary_path.read_text(encoding="utf-8"), out)
        self.assertEqual(calls[0][2], f"Bearer {TEST_TOKEN}")
        measure_call = next(c for c in calls if c[0] == csg.MEASURES_API_PATH)
        self.assertEqual(measure_call[1]["branch"], ["main"])

    def test_main_branch_passes_when_sonar_way_is_none(self) -> None:
        report_path = _write_report_task(self.root, dashboard_url=DASHBOARD_MAIN)
        opener, _ = _build_opener(
            gate_status=csg.STATUS_NONE,
            measures=_measures_payload(new_violations=None, new_security=None),
        )

        code, out = self._invoke(report_path, opener)

        self.assertEqual(code, 0)
        self.assertIn("N/A (no New Code period)", out)

    def test_pr_scope_passes_from_dashboard_and_env_fallback(self) -> None:
        report_pr = _write_report_task(self.root, dashboard_url=DASHBOARD_PR)
        opener_pr, calls_pr = _build_opener()
        code_pr, _ = self._invoke(report_pr, opener_pr)
        self.assertEqual(code_pr, 0)
        measure_pr = next(c for c in calls_pr if c[0] == csg.MEASURES_API_PATH)
        self.assertEqual(measure_pr[1]["pullRequest"], ["125"])

        report_no_dash = _write_report_task(self.root, dashboard_url="")
        opener_env, calls_env = _build_opener()
        code_env, _ = self._invoke(
            report_no_dash,
            opener_env,
            {
                "GITHUB_EVENT_NAME": "pull_request",
                "GITHUB_REF": "refs/pull/456/merge",
            },
        )
        self.assertEqual(code_env, 0)
        measure_env = next(c for c in calls_env if c[0] == csg.MEASURES_API_PATH)
        self.assertEqual(measure_env[1]["pullRequest"], ["456"])

    def test_nonzero_metric_triggers_issues_search_and_fails(self) -> None:
        report_path = _write_report_task(self.root, dashboard_url=DASHBOARD_PR)
        sample_issue = {
            "key": "ISS-1",
            "rule": "pythonsecurity:S8707",
            "component": f"{PROJECT_KEY}:tool/generate_callsign_pool.py",
            "line": 101,
            "message": "Path Traversal | detail",
            "impacts": [{"softwareQuality": "SECURITY", "severity": "HIGH"}],
        }
        cases = [
            ("violations", _measures_payload(violations=1)),
            ("security", _measures_payload(security=2)),
            ("new_violations", _measures_payload(new_violations=1)),
            ("new_security", _measures_payload(new_security=1)),
            ("security_hotspots", _measures_payload(hotspots=1)),
            ("new_security_hotspots", _measures_payload(new_hotspots=1)),
            ("duplication", _measures_payload(duplication=1.5)),
            ("new_duplication", _measures_payload(new_duplication=1.5)),
            ("debt", _measures_payload(debt=5.5)),
        ]
        for label, payload in cases:
            with self.subTest(metric=label):
                summary_path = self.root / f"summary_{label}.md"
                opener, calls = _build_opener(measures=payload, issues=[sample_issue])
                code, out = self._invoke(
                    report_path,
                    opener,
                    {"GITHUB_STEP_SUMMARY": str(summary_path)},
                )
                self.assertEqual(code, 1)
                self.assertIn("SonarQube Quality Gate: FAILED", out)
                self.assertIn("`ISS-1`", out)
                self.assertIn("Path Traversal \\| detail", out)
                self.assertEqual(summary_path.read_text(encoding="utf-8"), out)
                self.assertTrue(any(c[0] == csg.ISSUES_SEARCH_API_PATH for c in calls))

    def test_requested_metric_keys_are_the_sonarcloud_valid_set(self) -> None:
        report_path = _write_report_task(self.root, dashboard_url=DASHBOARD_MAIN)
        opener, calls = _build_opener()

        code, _ = self._invoke(report_path, opener)

        self.assertEqual(code, 0)
        measure_call = next(c for c in calls if c[0] == csg.MEASURES_API_PATH)
        requested = measure_call[1]["metricKeys"][0].split(",")
        self.assertEqual(requested, EXPECTED_METRIC_KEYS)
        self.assertEqual(len(requested), len(set(requested)))
        self.assertNotIn("security_hotspots_to_review", requested)
        self.assertNotIn("new_security_hotspots_to_review", requested)

    def test_pull_request_scope_requests_the_same_metric_keys(self) -> None:
        report_path = _write_report_task(self.root, dashboard_url=DASHBOARD_PR)
        opener, calls = _build_opener()

        code, _ = self._invoke(report_path, opener)

        self.assertEqual(code, 0)
        measure_call = next(c for c in calls if c[0] == csg.MEASURES_API_PATH)
        self.assertEqual(
            measure_call[1]["metricKeys"][0].split(","), EXPECTED_METRIC_KEYS
        )

    def test_unknown_metric_error_is_a_hard_failure_with_actionable_message(
        self,
    ) -> None:
        report_path = _write_report_task(self.root, dashboard_url=DASHBOARD_MAIN)
        opener, calls = _build_measures_error_opener()

        with self.assertRaises(csg.GateError) as ctx:
            self._invoke(report_path, opener)

        message = str(ctx.exception)
        self.assertIn("HTTP 404", message)
        self.assertIn(csg.MEASURES_API_PATH, message)
        self.assertIn("Requested metric keys", message)
        self.assertIn(csg.METRICS_SEARCH_URL, message)
        self.assertTrue(any(c[0] == csg.MEASURES_API_PATH for c in calls))
        self.assertFalse(any(c[0] == csg.ISSUES_SEARCH_API_PATH for c in calls))

    def test_missing_hotspot_measure_fails_instead_of_skipping(self) -> None:
        report_path = _write_report_task(self.root, dashboard_url=DASHBOARD_MAIN)
        payload = _measures_payload()
        payload["component"]["measures"] = [
            measure
            for measure in payload["component"]["measures"]
            if measure["metric"] != csg.METRIC_SECURITY_HOTSPOTS
        ]
        opener, _ = _build_opener(measures=payload)

        with self.assertRaises(csg.GateError) as ctx:
            self._invoke(report_path, opener)

        message = str(ctx.exception)
        self.assertIn(csg.METRIC_SECURITY_HOTSPOTS, message)
        self.assertIn(csg.METRICS_SEARCH_URL, message)

    def test_pr_without_new_lines_allows_missing_new_duplication(self) -> None:
        report_path = _write_report_task(self.root, dashboard_url=DASHBOARD_PR)
        opener, _ = _build_opener(
            measures=_measures_payload(new_lines=None, new_duplication=None)
        )

        code, out = self._invoke(report_path, opener)

        self.assertEqual(code, 0)
        self.assertIn("SonarQube Quality Gate: PASSED", out)
        self.assertIn("N/A (no new lines)", out)

    def test_pr_with_zero_new_lines_allows_missing_new_duplication(self) -> None:
        report_path = _write_report_task(self.root, dashboard_url=DASHBOARD_PR)
        opener, _ = _build_opener(
            measures=_measures_payload(new_lines=0, new_duplication=None)
        )

        code, out = self._invoke(report_path, opener)

        self.assertEqual(code, 0)
        self.assertIn("N/A (no new lines)", out)

    def test_missing_new_duplication_with_positive_new_lines_fails_closed(self) -> None:
        report_path = _write_report_task(self.root, dashboard_url=DASHBOARD_PR)
        opener, _ = _build_opener(
            measures=_measures_payload(new_lines=56, new_duplication=None)
        )

        with self.assertRaises(csg.GateError) as ctx:
            self._invoke(report_path, opener)

        self.assertIn(csg.METRIC_NEW_DUPLICATED_LINES, str(ctx.exception))

    def test_missing_count_metrics_still_fail_when_new_lines_absent(self) -> None:
        report_path = _write_report_task(self.root, dashboard_url=DASHBOARD_PR)
        cases = (
            ("new_violations", {"new_violations": None}),
            ("new_security", {"new_security": None}),
            ("new_hotspots", {"new_hotspots": None}),
        )
        for label, overrides in cases:
            with self.subTest(metric=label):
                opener, _ = _build_opener(
                    measures=_measures_payload(
                        new_lines=None,
                        new_duplication=None,
                        **overrides,
                    )
                )
                with self.assertRaises(csg.GateError):
                    self._invoke(report_path, opener)

    def test_overall_threshold_still_enforced_when_new_lines_absent(self) -> None:
        report_path = _write_report_task(self.root, dashboard_url=DASHBOARD_PR)
        cases = (
            ("duplication", {"duplication": 1.5}),
            ("violations", {"violations": 1}),
        )
        for label, overrides in cases:
            with self.subTest(metric=label):
                opener, _ = _build_opener(
                    measures=_measures_payload(
                        new_lines=None,
                        new_duplication=None,
                        **overrides,
                    )
                )
                code, out = self._invoke(report_path, opener)
                self.assertEqual(code, 1)
                self.assertIn("SonarQube Quality Gate: FAILED", out)

    def test_invalid_new_lines_value_fails_closed(self) -> None:
        report_path = _write_report_task(self.root, dashboard_url=DASHBOARD_PR)
        for bad_value in ("abc", "-1"):
            with self.subTest(new_lines=bad_value):
                opener, _ = _build_opener(
                    measures=_measures_payload(
                        new_lines=bad_value,
                        new_duplication=None,
                    )
                )
                with self.assertRaises(csg.GateError) as ctx:
                    self._invoke(report_path, opener)
                self.assertIn(csg.METRIC_NEW_LINES, str(ctx.exception))

    def test_builtin_sonar_way_error_fails_even_with_zero_issues(self) -> None:
        report_path = _write_report_task(self.root)
        opener, calls = _build_opener(
            gate_status="ERROR",
            conditions=[
                {
                    "metricKey": "new_coverage",
                    "status": "ERROR",
                    "actualValue": "65.0",
                    "errorThreshold": "80",
                }
            ],
        )

        code, out = self._invoke(report_path, opener)

        self.assertEqual(code, 1)
        self.assertIn("Failed `Sonar way` Conditions", out)
        self.assertIn("new_coverage", out)
        self.assertTrue(any(c[0] == csg.ISSUES_SEARCH_API_PATH for c in calls))

    def test_ce_task_failed_canceled_or_timeout_raises_gate_error(self) -> None:
        report_path = _write_report_task(self.root)
        for status in (csg.STATUS_FAILED, csg.STATUS_CANCELED):
            with self.subTest(status=status):
                opener, _ = _build_opener(ce_statuses=[status])
                with self.assertRaises(csg.GateError):
                    self._invoke(report_path, opener)

        ticks = iter([0.0, 400.0])
        opener_pending, _ = _build_opener(ce_statuses=["PENDING"])
        with self.assertRaises(csg.GateError):
            csg.wait_for_ce_task(
                TASK_ID,
                TEST_TOKEN,
                timeout=300.0,
                opener=opener_pending,
                sleep_fn=lambda _sec: None,
                clock=lambda: next(ticks),
            )

    def test_non_main_branch_denial_fails(self) -> None:
        report_path = _write_report_task(
            self.root,
            dashboard_url=(
                f"{SONAR_ORIGIN}/dashboard?id={PROJECT_KEY}&branch=feat%2Fquality-gates"
            ),
        )
        opener, calls = _build_forbidden_opener()

        with self.assertRaises(csg.GateError):
            self._invoke(report_path, opener)

        self.assertTrue(any(c[0] == csg.PROJECT_STATUS_API_PATH for c in calls))
        self.assertFalse(any(c[0] == csg.MEASURES_API_PATH for c in calls))

    def test_main_branch_denial_still_raises(self) -> None:
        report_path = _write_report_task(self.root, dashboard_url=DASHBOARD_MAIN)
        opener, _ = _build_forbidden_opener()

        with self.assertRaises(csg.GateError):
            self._invoke(report_path, opener)

    def test_pull_request_scope_denial_still_raises(self) -> None:
        report_path = _write_report_task(self.root, dashboard_url=DASHBOARD_PR)
        opener, _ = _build_forbidden_opener()

        with self.assertRaises(csg.GateError):
            self._invoke(report_path, opener)

    def test_rejects_untrusted_server_or_ce_urls(self) -> None:
        cleartext_origin = urlunparse(("http", csg.SONARCLOUD_HOST, "", "", "", ""))
        bad_server_urls = [
            "https://evil.example",
            "https://sonarcloud.io.evil.example",
            cleartext_origin,
        ]
        for bad_url in bad_server_urls:
            with self.subTest(server_url=bad_url):
                path = _write_report_task(self.root, server_url=bad_url)
                with self.assertRaises(csg.GateError):
                    csg.validate_report_task(csg.parse_report_task(path))

        bad_ce_path = _write_report_task(
            self.root, ce_task_url=f"https://evil.example/api/ce/task?id={TASK_ID}"
        )
        with self.assertRaises(csg.GateError):
            csg.validate_report_task(csg.parse_report_task(bad_ce_path))


if __name__ == "__main__":
    unittest.main()
