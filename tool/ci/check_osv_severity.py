"""Block pull requests that introduce High/Critical dependency vulnerabilities.

OSV-Scanner writes SARIF. Severity is not part of the SARIF core schema, so the
scanner records it in ``properties`` either on the result or on the rule
(``security-severity`` numeric string, ``cvss`` score, or a ``severity`` label).
This gate maps those to a policy: any HIGH/CRITICAL finding, or a CVSS score of
7.0 or more, fails the Security job
(docs/design/quality_gates_strict.md §10).
"""

from __future__ import annotations

import argparse
import json
import sys
from collections.abc import Mapping
from pathlib import Path
from typing import Any

import path_guard

CVSS_BLOCK_THRESHOLD = 7.0
BLOCKING_LABELS = {"HIGH", "CRITICAL"}


def _rules_by_id(run: Mapping[str, Any]) -> dict[str, dict[str, Any]]:
    tool = run.get("tool")
    if not isinstance(tool, dict):
        return {}
    driver = tool.get("driver")
    if not isinstance(driver, dict):
        return {}
    rules = driver.get("rules")
    if not isinstance(rules, list):
        return {}
    return {
        str(rule.get("id")): rule
        for rule in rules
        if isinstance(rule, dict) and rule.get("id") is not None
    }


def _score(value: Any) -> float | None:
    try:
        return float(value)
    except (TypeError, ValueError):
        return None


def severity_of(
    result: Mapping[str, Any],
    rules_by_id: Mapping[str, Mapping[str, Any]],
) -> tuple[str, float | None]:
    """Return a normalized severity label and the best CVSS score found."""
    properties: list[Mapping[str, Any]] = []
    result_props = result.get("properties")
    if isinstance(result_props, dict):
        properties.append(result_props)
    rule = rules_by_id.get(str(result.get("ruleId")))
    if isinstance(rule, dict) and isinstance(rule.get("properties"), dict):
        properties.append(rule["properties"])

    label = ""
    score: float | None = None
    for props in properties:
        for key in ("severity", "impact", "level"):
            value = props.get(key)
            if isinstance(value, str) and value.upper() in BLOCKING_LABELS:
                label = value.upper()
        for key in ("security-severity", "cvss", "cvss_score", "score"):
            candidate = _score(props.get(key))
            if candidate is not None and (score is None or candidate > score):
                score = candidate

    if not label and str(result.get("level", "")).lower() == "error":
        label = "HIGH"
    return label, score


def blocking_findings(sarif: Mapping[str, Any]) -> list[str]:
    rows: list[str] = []
    runs = sarif.get("runs")
    if not isinstance(runs, list):
        return rows
    for run in runs:
        if not isinstance(run, dict):
            continue
        rules = _rules_by_id(run)
        results = run.get("results")
        if not isinstance(results, list):
            continue
        for result in results:
            if not isinstance(result, dict):
                continue
            label, score = severity_of(result, rules)
            blocking = label in BLOCKING_LABELS or (
                score is not None and score >= CVSS_BLOCK_THRESHOLD
            )
            if not blocking:
                continue
            rule_id = str(result.get("ruleId", "unknown"))
            message = str(result.get("message", {}).get("text", "")).split("\n")[0]
            message = message.replace("|", "\\|")
            rows.append(
                f"| `{rule_id}` | {label or '–'} | "
                f"{score if score is not None else '–'} | {message} |"
            )
    return rows


def render(rows: list[str]) -> str:
    lines = [
        "## OSV severity gate",
        "",
        f"Blocking threshold: HIGH/CRITICAL or CVSS >= {CVSS_BLOCK_THRESHOLD}.",
        "",
    ]
    if not rows:
        lines.append("No High/Critical dependency vulnerabilities.")
        return "\n".join(lines) + "\n"
    lines.extend(
        [
            "| Advisory | Severity | CVSS | Summary |",
            "| :--- | :--- | ---: | :--- |",
            *rows,
            "",
            f"**{len(rows)} High/Critical vulnerability(ies) block this change.**",
        ]
    )
    return "\n".join(lines) + "\n"


def evaluate(path: Path) -> list[str]:
    payload = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(payload, dict):
        raise ValueError(f"Unexpected SARIF payload in {path}")
    return blocking_findings(payload)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("sarif", type=Path, help="Path to osv.sarif.")
    parser.add_argument(
        "--summary",
        type=Path,
        help="Write the Markdown report here (also printed to stdout).",
    )
    args = parser.parse_args(argv)

    try:
        sarif_path = Path(path_guard.resolve_trusted_path(args.sarif, flag="sarif"))
        summary_path = (
            None
            if args.summary is None
            else Path(path_guard.resolve_trusted_path(args.summary, flag="--summary"))
        )
    except ValueError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 2

    try:
        rows = evaluate(sarif_path)
    except (OSError, ValueError, json.JSONDecodeError) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 2

    report = render(rows)
    sys.stdout.write(report)
    if summary_path is not None:
        with summary_path.open("a", encoding="utf-8") as handle:
            handle.write(report)
    return 1 if rows else 0


if __name__ == "__main__":
    raise SystemExit(main())
