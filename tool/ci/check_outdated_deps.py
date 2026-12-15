"""Fail when a direct dependency is two or more major versions behind.

``flutter pub outdated --json`` reports every resolved package together with the
``latest`` version. A direct dependency that lags by two major versions is an
upgrade the project has not scheduled, so it blocks the strict dependency gate
(docs/design/quality_gates_strict.md §10).
"""

from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys
from collections.abc import Mapping
from pathlib import Path
from typing import Any

import path_guard

MAX_MAJOR_LAG = 2
_VERSION_RE = re.compile(r"^(\d+)\.(\d+)\.(\d+)")


def load_outdated(path: Path) -> dict[str, Any]:
    """Parse a ``flutter pub outdated --json`` payload from ``path``."""
    raw = path.read_text(encoding="utf-8")
    try:
        payload = json.loads(raw)
    except json.JSONDecodeError as exc:
        raise ValueError(f"Invalid JSON in {path}: {exc}") from exc
    if not isinstance(payload, dict):
        raise ValueError(f"Unexpected JSON payload in {path}")
    return payload


def run_outdated(repo: Path) -> dict[str, Any]:
    """Execute ``flutter pub outdated --json`` inside ``repo``."""
    completed = subprocess.run(
        ["flutter", "pub", "outdated", "--json"],
        cwd=repo,
        capture_output=True,
        text=True,
        check=False,
    )
    if completed.returncode != 0:
        raise RuntimeError(
            "flutter pub outdated failed: "
            f"{completed.stderr.strip() or completed.stdout.strip()}"
        )
    try:
        payload = json.loads(completed.stdout)
    except json.JSONDecodeError as exc:
        raise ValueError(f"Invalid JSON from flutter pub outdated: {exc}") from exc
    if not isinstance(payload, dict):
        raise ValueError("Unexpected payload from flutter pub outdated")
    return payload


def major_of(version: str) -> int | None:
    match = _VERSION_RE.match(version.strip())
    if match is None:
        return None
    return int(match.group(1))


def direct_dependencies(payload: Mapping[str, Any]) -> list[dict[str, Any]]:
    packages = payload.get("packages")
    if not isinstance(packages, list):
        return []
    direct: list[dict[str, Any]] = []
    for package in packages:
        if not isinstance(package, dict):
            continue
        kind = str(package.get("kind", ""))
        if kind.startswith("direct") or kind in {"dev", "direct_dev"}:
            direct.append(package)
    return direct


def violations(
    payload: Mapping[str, Any],
    *,
    max_major_lag: int = MAX_MAJOR_LAG,
) -> list[str]:
    """Return one human-readable row per dependency that lags too far."""
    rows: list[str] = []
    for package in direct_dependencies(payload):
        name = str(package.get("package", "?"))
        current = package.get("current")
        latest = package.get("latest")
        if not isinstance(current, dict) or not isinstance(latest, dict):
            continue
        current_version = str(current.get("version", ""))
        latest_version = str(latest.get("version", ""))
        current_major = major_of(current_version)
        latest_major = major_of(latest_version)
        if current_major is None or latest_major is None:
            continue
        lag = latest_major - current_major
        if lag >= max_major_lag:
            rows.append(f"| `{name}` | {current_version} | {latest_version} | {lag} |")
    return rows


def render(rows: list[str], *, max_major_lag: int) -> str:
    lines = [
        "## Dependency freshness",
        "",
        f"Direct dependencies may lag by at most {max_major_lag - 1} major version(s).",
        "",
    ]
    if not rows:
        lines.append("Every direct dependency is within the freshness window.")
        return "\n".join(lines) + "\n"
    lines.extend(
        [
            "| Package | Current | Latest | Major lag |",
            "| :--- | :--- | :--- | ---: |",
            *rows,
            "",
            f"**{len(rows)} direct dependency(ies) lag by "
            f"{max_major_lag}+ major versions.**",
        ]
    )
    return "\n".join(lines) + "\n"


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--input",
        type=Path,
        help="Read a saved `flutter pub outdated --json` payload instead of running it.",
    )
    parser.add_argument(
        "--repo",
        type=Path,
        default=Path("."),
        help="Repository root used when --input is omitted.",
    )
    parser.add_argument(
        "--summary",
        type=Path,
        help="Write the Markdown report to this file (also printed to stdout).",
    )
    parser.add_argument(
        "--max-major-lag",
        type=int,
        default=MAX_MAJOR_LAG,
        help="Maximum allowed major-version lag (default: 2).",
    )
    args = parser.parse_args(argv)

    try:
        input_path = (
            None
            if args.input is None
            else Path(path_guard.resolve_trusted_path(args.input, flag="--input"))
        )
        repo_path = Path(
            path_guard.resolve_trusted_path(
                args.repo,
                flag="--repo",
                allow_root=True,
            )
        )
        summary_path = (
            None
            if args.summary is None
            else Path(path_guard.resolve_trusted_path(args.summary, flag="--summary"))
        )
    except ValueError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1

    try:
        payload = (
            load_outdated(input_path)
            if input_path is not None
            else run_outdated(repo_path)
        )
    except (OSError, ValueError, RuntimeError) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1

    rows = violations(payload, max_major_lag=args.max_major_lag)
    report = render(rows, max_major_lag=args.max_major_lag)
    sys.stdout.write(report)
    if summary_path is not None:
        with summary_path.open("a", encoding="utf-8") as handle:
            handle.write(report)
    return 1 if rows else 0


if __name__ == "__main__":
    raise SystemExit(main())
