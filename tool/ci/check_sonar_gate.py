"""Enforce SonarQube Cloud Quality Gate and zero-issue thresholds in CI.

Reads ``.scannerwork/report-task.txt`` produced by ``sonarqube-scan-action``,
waits for Compute Engine processing using the short-lived OIDC ``SONAR_TOKEN``,
preserves the built-in ``Sonar way`` quality gate check, and enforces
``0 issues`` and ``0 security issues`` across both Overall Code and New Code.
"""

from __future__ import annotations

import json
import os
import re
import sys
import time
from collections.abc import Callable, Mapping
from dataclasses import dataclass
from pathlib import Path
from typing import Any
from urllib.error import HTTPError, URLError
from urllib.parse import parse_qs, urlencode, urlparse
from urllib.request import Request, urlopen

REPORT_TASK_PATH = Path(".scannerwork/report-task.txt")
SONARCLOUD_HOST = "sonarcloud.io"
SONARCLOUD_ORIGIN = f"https://{SONARCLOUD_HOST}"
CE_TASK_API_PATH = "/api/ce/task"
CE_TASK_URL_PREFIX = f"{SONARCLOUD_ORIGIN}{CE_TASK_API_PATH}?id="
PROJECT_STATUS_API_PATH = "/api/qualitygates/project_status"
MEASURES_API_PATH = "/api/measures/component"
ISSUES_SEARCH_API_PATH = "/api/issues/search"
METRICS_SEARCH_URL = f"{SONARCLOUD_ORIGIN}/api/metrics/search"

POLL_INTERVAL_SECONDS = 3.0
POLL_TIMEOUT_SECONDS = 300.0
HTTP_TIMEOUT_SECONDS = 30
MAX_ISSUES_REPORTED = 20

KEY_PULL_REQUEST = "pullRequest"
KEY_BRANCH = "branch"
KEY_VALUE = "value"
KEY_STATUS = "status"
STATUS_OK = "OK"
STATUS_NONE = "NONE"
STATUS_SUCCESS = "SUCCESS"
STATUS_FAILED = "FAILED"
STATUS_CANCELED = "CANCELED"

METRIC_VIOLATIONS = "violations"
METRIC_SECURITY_ISSUES = "software_quality_security_issues"
METRIC_NEW_VIOLATIONS = "new_violations"
METRIC_NEW_SECURITY_ISSUES = "new_software_quality_security_issues"
# SonarCloud only exposes ``security_hotspots`` / ``new_security_hotspots``;
# ``security_hotspots_to_review`` is not a valid API metric key and makes
# ``/api/measures/component`` fail with HTTP 404. See
# https://sonarcloud.io/api/metrics/search.
METRIC_SECURITY_HOTSPOTS = "security_hotspots"
METRIC_NEW_SECURITY_HOTSPOTS = "new_security_hotspots"
METRIC_DUPLICATED_LINES = "duplicated_lines_density"
METRIC_NEW_DUPLICATED_LINES = "new_duplicated_lines_density"
METRIC_DEBT_RATIO = "sqale_debt_ratio"
METRIC_NEW_LINES = "new_lines"

OVERALL_METRICS = (METRIC_VIOLATIONS, METRIC_SECURITY_ISSUES)
NEW_CODE_METRICS = (METRIC_NEW_VIOLATIONS, METRIC_NEW_SECURITY_ISSUES)
ZERO_METRICS = (
    METRIC_SECURITY_HOTSPOTS,
    METRIC_NEW_SECURITY_HOTSPOTS,
)
# Upper bounds: duplicated lines density (overall/new) and technical debt ratio.
THRESHOLD_METRICS = {
    METRIC_DUPLICATED_LINES: 1.0,
    METRIC_NEW_DUPLICATED_LINES: 1.0,
    METRIC_DEBT_RATIO: 5.0,
}
# Ratio metrics over New Code (e.g. new_duplicated_lines_density =
# new_duplicated_lines / new_lines * 100) are omitted by SonarQube Cloud when
# new_lines is absent or 0, even when projectStatus.status == "OK".
NEW_LINES_RATIO_METRICS = frozenset({METRIC_NEW_DUPLICATED_LINES})
ALL_METRICS = (
    OVERALL_METRICS + NEW_CODE_METRICS + ZERO_METRICS + tuple(THRESHOLD_METRICS)
)
AUXILIARY_METRICS = (METRIC_NEW_LINES,)
REQUESTED_METRICS = ALL_METRICS + AUXILIARY_METRICS

NA_REASON_NO_NEW_CODE_PERIOD = "N/A (no New Code period)"
NA_REASON_NO_NEW_LINES = "N/A (no new lines)"

TASK_ID_RE = re.compile(r"^[A-Za-z0-9_-]+$")
PR_REF_RE = re.compile(r"^refs/pull/(\d+)/")

Opener = Callable[..., Any]


class GateError(RuntimeError):
    """Raised when the SonarQube gate cannot complete or fails validation."""


@dataclass(frozen=True)
class ReportTask:
    project_key: str
    server_url: str
    task_id: str
    dashboard_url: str


@dataclass(frozen=True)
class MetricResult:
    key: str
    scope_label: str
    value: float | None
    passed: bool
    threshold: str = "0"
    na_reason: str | None = None


def parse_report_task(path: Path = REPORT_TASK_PATH) -> dict[str, str]:
    """Parse a SonarScanner ``report-task.txt`` properties file."""
    if not path.is_file():
        raise GateError(f"Sonar report-task file not found: {path}")

    props: dict[str, str] = {}
    for raw_line in path.read_text(encoding="utf-8").splitlines():
        line = raw_line.strip()
        if not line or line.startswith(("#", "!")):
            continue
        if "=" not in line:
            continue
        key, val = line.split("=", 1)
        props[key.strip()] = val.strip().replace(r"\:", ":")
    return props


def _validate_sonarcloud_url(raw_url: str, label: str) -> str:
    parsed = urlparse(raw_url)
    if parsed.scheme != "https" or parsed.netloc != SONARCLOUD_HOST:
        raise GateError(f"Untrusted {label} {raw_url!r}; expected {SONARCLOUD_ORIGIN}")
    return raw_url


def validate_report_task(props: Mapping[str, str]) -> ReportTask:
    """Validate report-task fields against the strict sonarcloud.io allowlist."""
    project_key = props.get("projectKey", "").strip()
    if not project_key:
        raise GateError("Missing projectKey in report-task.txt")

    raw_server_url = props.get("serverUrl", "").strip().rstrip("/")
    _validate_sonarcloud_url(raw_server_url, "serverUrl")
    if raw_server_url != SONARCLOUD_ORIGIN:
        raise GateError(
            f"Invalid serverUrl {raw_server_url!r}; expected {SONARCLOUD_ORIGIN}"
        )

    ce_task_url = props.get("ceTaskUrl", "").strip()
    _validate_sonarcloud_url(ce_task_url, "ceTaskUrl")
    if not ce_task_url.startswith(CE_TASK_URL_PREFIX):
        raise GateError(
            f"Invalid ceTaskUrl {ce_task_url!r}; must start with {CE_TASK_URL_PREFIX!r}"
        )

    parsed_ce = urlparse(ce_task_url)
    if parsed_ce.path != CE_TASK_API_PATH:
        raise GateError(f"Unexpected ceTaskUrl path {parsed_ce.path!r}")

    task_id = parse_qs(parsed_ce.query).get("id", [""])[0].strip()
    if not task_id or not TASK_ID_RE.fullmatch(task_id):
        raise GateError(f"Invalid ceTaskUrl task id: {task_id!r}")

    declared_id = props.get("ceTaskId", "").strip()
    if declared_id and declared_id != task_id:
        raise GateError(
            f"ceTaskId {declared_id!r} does not match ceTaskUrl id {task_id!r}"
        )

    dashboard_url = props.get("dashboardUrl", "").strip()
    if dashboard_url:
        _validate_sonarcloud_url(dashboard_url, "dashboardUrl")

    return ReportTask(
        project_key=project_key,
        server_url=raw_server_url,
        task_id=task_id,
        dashboard_url=dashboard_url,
    )


def api_get_json(
    api_path: str,
    params: Mapping[str, str],
    token: str,
    opener: Opener = urlopen,
) -> dict[str, Any]:
    """Call a SonarCloud GET JSON endpoint using a fixed HTTPS origin."""
    if not api_path.startswith("/api/"):
        raise GateError(f"Unsupported SonarCloud API path: {api_path!r}")

    query = urlencode(sorted(params.items()))
    url = f"{SONARCLOUD_ORIGIN}{api_path}?{query}"
    req = Request(
        url,
        headers={
            "Authorization": f"Bearer {token}",
            "Accept": "application/json",
        },
        method="GET",
    )
    try:
        with opener(req, timeout=HTTP_TIMEOUT_SECONDS) as resp:
            raw_body = resp.read().decode("utf-8")
    except HTTPError as exc:
        detail = exc.read().decode("utf-8", errors="replace").strip()
        raise GateError(
            f"SonarCloud API {api_path} returned HTTP {exc.code}: {detail}"
        ) from exc
    except URLError as exc:
        raise GateError(f"SonarCloud API {api_path} request failed: {exc}") from exc

    try:
        data = json.loads(raw_body)
    except json.JSONDecodeError as exc:
        raise GateError(f"Invalid JSON from {api_path}: {exc}") from exc
    if not isinstance(data, dict):
        raise GateError(f"Unexpected JSON payload type from {api_path}")
    return data


def wait_for_ce_task(
    task_id: str,
    token: str,
    *,
    poll_interval: float = POLL_INTERVAL_SECONDS,
    timeout: float = POLL_TIMEOUT_SECONDS,
    opener: Opener = urlopen,
    sleep_fn: Callable[[float], None] = time.sleep,
    clock: Callable[[], float] = time.monotonic,
) -> dict[str, Any]:
    """Poll SonarCloud Compute Engine until the scan task reaches SUCCESS."""
    deadline = clock() + timeout
    while True:
        payload = api_get_json(CE_TASK_API_PATH, {"id": task_id}, token, opener)
        task = payload.get("task")
        if not isinstance(task, dict):
            raise GateError(f"Malformed CE task response for {task_id!r}")

        status = str(task.get(KEY_STATUS, ""))
        if status == STATUS_SUCCESS:
            analysis_id = str(task.get("analysisId", "")).strip()
            if not analysis_id:
                raise GateError("CE task succeeded without an analysisId")
            return task
        if status in {STATUS_FAILED, STATUS_CANCELED}:
            err_msg = str(task.get("errorMessage") or "no error message")
            raise GateError(
                f"SonarCloud CE task {task_id} ended with {status}: {err_msg}"
            )
        if status not in {"PENDING", "IN_PROGRESS"}:
            raise GateError(f"Unexpected SonarCloud CE task status: {status!r}")

        remaining = deadline - clock()
        if remaining <= 0:
            raise GateError(
                f"Timed out after {timeout:.0f}s waiting for CE task {task_id}"
            )
        sleep_fn(min(poll_interval, remaining))


def resolve_scope(
    dashboard_url: str,
    ce_task: Mapping[str, Any],
    env: Mapping[str, str],
) -> tuple[str, str]:
    """Resolve the SonarCloud query dimension as ``('pullRequest'|'branch', value)``."""
    if dashboard_url:
        query = parse_qs(urlparse(dashboard_url).query)
        for key in (KEY_PULL_REQUEST, KEY_BRANCH):
            val = query.get(key, [""])[0].strip()
            if val:
                return key, val

    for key in (KEY_PULL_REQUEST, KEY_BRANCH):
        val = str(ce_task.get(key) or "").strip()
        if val:
            return key, val

    if env.get("GITHUB_EVENT_NAME") == "pull_request":
        match = PR_REF_RE.match(env.get("GITHUB_REF", ""))
        if match:
            return KEY_PULL_REQUEST, match.group(1)

    branch = env.get("GITHUB_REF_NAME", "").strip()
    if branch:
        return KEY_BRANCH, branch

    raise GateError("Unable to determine SonarCloud branch or pullRequest scope")


def _extract_raw_measure_value(
    measure: Mapping[str, Any],
    *,
    is_new_code: bool,
) -> str | None:
    if not is_new_code:
        raw = measure.get(KEY_VALUE)
        return None if raw is None else str(raw)

    periods = measure.get("periods")
    if isinstance(periods, list) and periods and isinstance(periods[0], dict):
        raw = periods[0].get(KEY_VALUE)
        if raw is not None:
            return str(raw)

    period = measure.get("period")
    if isinstance(period, dict) and period.get(KEY_VALUE) is not None:
        return str(period[KEY_VALUE])

    raw = measure.get(KEY_VALUE)
    return None if raw is None else str(raw)


def _has_new_lines(measures_by_key: Mapping[str, Mapping[str, Any]]) -> bool:
    measure = measures_by_key.get(METRIC_NEW_LINES)
    raw = (
        None
        if measure is None
        else _extract_raw_measure_value(measure, is_new_code=True)
    )
    if raw is None:
        return False
    try:
        parsed_val = int(raw)
    except ValueError as exc:
        raise GateError(
            f"Invalid integer value {raw!r} for SonarCloud metric {METRIC_NEW_LINES!r}"
        ) from exc
    if parsed_val < 0:
        raise GateError(
            f"Invalid integer value {raw!r} for SonarCloud metric {METRIC_NEW_LINES!r}"
        )
    return parsed_val > 0


def _resolve_missing_reason(
    metric_key: str,
    *,
    is_new_code: bool,
    has_new_code_period: bool,
    has_new_lines: bool,
) -> str | None:
    if not is_new_code:
        return None
    if not has_new_code_period:
        return NA_REASON_NO_NEW_CODE_PERIOD
    if metric_key in NEW_LINES_RATIO_METRICS and not has_new_lines:
        return NA_REASON_NO_NEW_LINES
    return None


def _parse_metric(
    measures_by_key: Mapping[str, Mapping[str, Any]],
    metric_key: str,
    *,
    is_new_code: bool,
    missing_reason: str | None = None,
) -> MetricResult:
    scope_label = "New Code" if is_new_code else "Overall Code"
    measure = measures_by_key.get(metric_key)
    raw = (
        None
        if measure is None
        else _extract_raw_measure_value(measure, is_new_code=is_new_code)
    )
    if raw is None:
        if is_new_code and missing_reason is not None:
            return MetricResult(
                metric_key,
                scope_label,
                None,
                True,
                na_reason=missing_reason,
            )
        raise GateError(
            f"Missing SonarCloud metric value for {metric_key!r}; "
            f"confirm the key is supported at {METRICS_SEARCH_URL}"
        )

    try:
        parsed_val = int(raw)
    except ValueError as exc:
        raise GateError(
            f"Non-integer value {raw!r} for SonarCloud metric {metric_key!r}"
        ) from exc
    return MetricResult(metric_key, scope_label, parsed_val, parsed_val == 0)


def _parse_threshold_metric(
    measures_by_key: Mapping[str, Mapping[str, Any]],
    metric_key: str,
    max_value: float,
    *,
    is_new_code: bool,
    missing_reason: str | None = None,
) -> MetricResult:
    scope_label = "New Code" if is_new_code else "Overall Code"
    measure = measures_by_key.get(metric_key)
    raw = (
        None
        if measure is None
        else _extract_raw_measure_value(measure, is_new_code=is_new_code)
    )
    if raw is None:
        if is_new_code and missing_reason is not None:
            return MetricResult(
                metric_key,
                scope_label,
                None,
                True,
                f"<={max_value}",
                na_reason=missing_reason,
            )
        raise GateError(
            f"Missing SonarCloud metric value for {metric_key!r}; "
            f"confirm the key is supported at {METRICS_SEARCH_URL}"
        )

    try:
        parsed_val = float(raw)
    except ValueError as exc:
        raise GateError(
            f"Non-numeric value {raw!r} for SonarCloud metric {metric_key!r}"
        ) from exc
    return MetricResult(
        metric_key,
        scope_label,
        parsed_val,
        parsed_val <= max_value,
        f"<={max_value}",
    )


def _evaluate_metrics(
    measures_by_key: Mapping[str, Mapping[str, Any]],
    *,
    gate_status: str,
) -> list[MetricResult]:
    has_new_code_period = gate_status != STATUS_NONE
    has_new_lines = _has_new_lines(measures_by_key)

    def reason_for(key: str, *, is_new_code: bool) -> str | None:
        return _resolve_missing_reason(
            key,
            is_new_code=is_new_code,
            has_new_code_period=has_new_code_period,
            has_new_lines=has_new_lines,
        )

    return (
        [
            _parse_metric(
                measures_by_key,
                key,
                is_new_code=False,
                missing_reason=None,
            )
            for key in OVERALL_METRICS
        ]
        + [
            _parse_metric(
                measures_by_key,
                key,
                is_new_code=True,
                missing_reason=reason_for(key, is_new_code=True),
            )
            for key in NEW_CODE_METRICS
        ]
        + [
            _parse_threshold_metric(
                measures_by_key,
                key,
                0.0,
                is_new_code=key.startswith("new_"),
                missing_reason=reason_for(key, is_new_code=key.startswith("new_")),
            )
            for key in ZERO_METRICS
        ]
        + [
            _parse_threshold_metric(
                measures_by_key,
                key,
                max_value,
                is_new_code=key.startswith("new_"),
                missing_reason=reason_for(key, is_new_code=key.startswith("new_")),
            )
            for key, max_value in THRESHOLD_METRICS.items()
        ]
    )


def _format_issue_row(issue: Mapping[str, Any]) -> str:
    key = str(issue.get("key", ""))
    rule = str(issue.get("rule", ""))
    impacts = issue.get("impacts")
    if isinstance(impacts, list) and impacts and isinstance(impacts[0], dict):
        quality = str(impacts[0].get("softwareQuality", ""))
        severity = str(impacts[0].get("severity", ""))
        impact_str = f"{quality} {severity}".strip()
    else:
        impact_str = str(issue.get("severity", ""))

    component = str(issue.get("component", ""))
    short_file = component.split(":", 1)[-1]
    line = issue.get("line")
    location = f"`{short_file}:{line}`" if line else f"`{short_file}`"
    message = str(issue.get("message", "")).replace("|", "\\|").replace("\n", " ")
    return f"| `{key}` | `{rule}` | {impact_str} | {location} | {message} |"


def _build_markdown_report(
    *,
    passed: bool,
    scope_key: str,
    scope_val: str,
    gate_status: str,
    failed_conditions: list[dict[str, Any]],
    metric_results: list[MetricResult],
    issues: list[dict[str, Any]],
    dashboard_url: str,
) -> str:
    verdict = "PASSED" if passed else "FAILED"
    lines = [
        f"## SonarQube Quality Gate: {verdict}",
        "",
        f"- Scope: `{scope_key}={scope_val}`",
        f"- Built-in `Sonar way`: `{gate_status}`",
        "",
        "| Metric | Scope | Value | Threshold | Status |",
        "|---|---|---|---|---|",
    ]
    for item in metric_results:
        val_str = (
            (item.na_reason or NA_REASON_NO_NEW_CODE_PERIOD)
            if item.value is None
            else str(item.value)
        )
        status_str = "PASS" if item.passed else "FAIL"
        lines.append(
            f"| `{item.key}` | {item.scope_label} | {val_str} | "
            f"`{item.threshold}` | {status_str} |"
        )

    if failed_conditions:
        lines.extend(["", "### Failed `Sonar way` Conditions", ""])
        for cond in failed_conditions:
            lines.append(
                f"- `{cond.get('metricKey')}`: status=`{cond.get(KEY_STATUS)}`, "
                f"actual=`{cond.get('actualValue')}`, "
                f"threshold=`{cond.get('errorThreshold')}`"
            )

    if issues:
        lines.extend(
            [
                "",
                f"### Open Issues (showing {len(issues)})",
                "",
                "| Key | Rule | Impact | Location | Message |",
                "|---|---|---|---|---|",
            ]
        )
        lines.extend(_format_issue_row(issue) for issue in issues)

    if dashboard_url:
        lines.extend(["", f"SonarQube Cloud: {dashboard_url}"])

    return "\n".join(lines) + "\n"


def _write_step_summary(report: str, env: Mapping[str, str]) -> None:
    summary_path = env.get("GITHUB_STEP_SUMMARY", "").strip()
    if not summary_path:
        return
    with open(summary_path, "a", encoding="utf-8") as handle:
        handle.write(report)


def run_gate(
    *,
    report_task_path: Path = REPORT_TASK_PATH,
    env: Mapping[str, str] | None = None,
    opener: Opener = urlopen,
    sleep_fn: Callable[[float], None] = time.sleep,
    clock: Callable[[], float] = time.monotonic,
) -> int:
    """Execute the full SonarQube Cloud Quality Gate check and return exit code."""
    active_env = os.environ if env is None else env
    token = active_env.get("SONAR_TOKEN", "").strip()
    if not token:
        raise GateError("Missing SONAR_TOKEN environment variable")

    report_task = validate_report_task(parse_report_task(report_task_path))
    ce_task = wait_for_ce_task(
        report_task.task_id,
        token,
        opener=opener,
        sleep_fn=sleep_fn,
        clock=clock,
    )
    analysis_id = str(ce_task["analysisId"])
    scope_key, scope_val = resolve_scope(report_task.dashboard_url, ce_task, active_env)

    gate_payload = api_get_json(
        PROJECT_STATUS_API_PATH,
        {"analysisId": analysis_id},
        token,
        opener,
    )
    project_status = gate_payload.get("projectStatus")
    if not isinstance(project_status, dict):
        raise GateError("Malformed project_status payload from SonarCloud")

    gate_status = str(project_status.get(KEY_STATUS, "UNKNOWN"))
    gate_ok = gate_status in {STATUS_OK, STATUS_NONE}
    failed_conditions = [
        cond
        for cond in project_status.get("conditions", [])
        if isinstance(cond, dict) and cond.get(KEY_STATUS) in {"ERROR", "WARN"}
    ]

    try:
        measures_payload = api_get_json(
            MEASURES_API_PATH,
            {
                "component": report_task.project_key,
                scope_key: scope_val,
                "metricKeys": ",".join(REQUESTED_METRICS),
            },
            token,
            opener,
        )
    except GateError as exc:
        raise GateError(
            f"Unable to read SonarCloud metrics for component "
            f"{report_task.project_key!r}: {exc}. Requested metric keys: "
            f"{', '.join(REQUESTED_METRICS)}. Confirm them at {METRICS_SEARCH_URL}"
        ) from exc
    component = measures_payload.get("component")
    if not isinstance(component, dict):
        raise GateError("Malformed measures/component payload from SonarCloud")

    measures_by_key = {
        str(m["metric"]): m
        for m in component.get("measures", [])
        if isinstance(m, dict) and "metric" in m
    }
    metric_results = _evaluate_metrics(measures_by_key, gate_status=gate_status)

    passed = gate_ok and all(item.passed for item in metric_results)
    issues: list[dict[str, Any]] = []
    if not passed:
        issues_payload = api_get_json(
            ISSUES_SEARCH_API_PATH,
            {
                "organization": "ssbcontestrunner",
                "componentKeys": report_task.project_key,
                scope_key: scope_val,
                "resolved": "false",
                "ps": str(MAX_ISSUES_REPORTED),
            },
            token,
            opener,
        )
        raw_issues = issues_payload.get("issues", [])
        if isinstance(raw_issues, list):
            issues = [item for item in raw_issues if isinstance(item, dict)]

    report = _build_markdown_report(
        passed=passed,
        scope_key=scope_key,
        scope_val=scope_val,
        gate_status=gate_status,
        failed_conditions=failed_conditions,
        metric_results=metric_results,
        issues=issues,
        dashboard_url=report_task.dashboard_url,
    )

    sys.stdout.write(report)
    _write_step_summary(report, active_env)
    return 0 if passed else 1


def main() -> int:
    try:
        return run_gate()
    except GateError as exc:
        sys.stderr.write(f"ERROR: {exc}\n")
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
