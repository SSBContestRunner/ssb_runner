"""Compare the app's recorded cold-start time against a committed baseline.

The startup bootstrap logs one `boot timeline` line per launch. It carries
`main_to_first_frame_ms` (Dart entry to first frame) and, on runners that
record the native timeline, `process_to_first_frame_ms` (process start to the
first frame). The strict release gate blocks a regression above 10%
(docs/design/quality_gates_strict.md §10).

The baseline is a small JSON object keyed by ``<platform>:<metric>`` when
``--platform`` is given, so a Windows run cannot overwrite the macOS value it
never measured; without ``--platform`` the bare metric name is used, which keeps
a baseline seeded before the scoping readable. Pass ``--write-baseline`` to
refresh the entry from a measured log.
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path

import path_guard

MAX_INCREASE_PERCENT = 10.0

_TIMELINE = re.compile(r'msg="boot timeline"')
_FIELD = re.compile(r"\b(process_to_first_frame_ms|main_to_first_frame_ms)=(\d+)")


def baseline_key(metric: str, platform: str | None = None) -> str:
    """Baseline key for ``metric`` on ``platform``.

    Each platform reports its own metric on its own hardware: Windows logs the
    process-wide ``process_to_first_frame_ms``, macOS and Linux the Dart-only
    ``main_to_first_frame_ms``. Scoping the key keeps those samples apart, so
    seeding one platform in CI never replaces another.
    """
    if platform is None or not platform.strip():
        return metric
    return f"{platform.strip()}:{metric}"


def parse_boot_ms(text: str) -> tuple[str, int] | None:
    """Return the first cold-start sample in ``text`` as (metric, millis).

    The process-wide metric is preferred because it covers the native runner
    as well; the Dart-only metric is the fallback on runners whose native
    timeline is unavailable.
    """
    preferred: int | None = None
    fallback: int | None = None
    for line in text.splitlines():
        if not _TIMELINE.search(line):
            continue
        for key, value in _FIELD.findall(line):
            point = int(value)
            if key == "process_to_first_frame_ms" and preferred is None:
                preferred = point
            elif key == "main_to_first_frame_ms" and fallback is None:
                fallback = point
    if preferred is not None:
        return "process_to_first_frame_ms", preferred
    if fallback is not None:
        return "main_to_first_frame_ms", fallback
    return None


def compare(
    current_ms: int,
    baseline_ms: int,
    *,
    max_increase_percent: float = MAX_INCREASE_PERCENT,
) -> float | None:
    """Return the growth percentage when it exceeds the budget, else None."""
    if baseline_ms <= 0:
        return None
    increase = (current_ms - baseline_ms) * 100 / baseline_ms
    return increase if increase > max_increase_percent else None


def load_baseline(path: Path) -> dict[str, int]:
    payload = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(payload, dict):
        raise ValueError(f"Unexpected baseline payload in {path}")
    return {str(key): int(value) for key, value in payload.items()}


def render(
    key: str,
    current_ms: int,
    baseline_ms: int,
    increase: float | None,
    *,
    max_increase_percent: float,
) -> str:
    lines = [
        "## Cold-start regression",
        "",
        f"Cold start may grow by at most {max_increase_percent:.1f}% against "
        "the baseline.",
        "",
        "| Metric | Baseline (ms) | Current (ms) | Growth |",
        "| :--- | ---: | ---: | ---: |",
    ]
    growth = "n/a" if increase is None else f"{increase:+.2f}%"
    lines.append(f"| `{key}` | {baseline_ms} | {current_ms} | {growth} |")
    lines.append("")
    if increase is not None:
        lines.append(f"**Cold start exceeded the {max_increase_percent:.1f}% budget.**")
    else:
        lines.append("Cold start stays within the budget.")
    return "\n".join(lines) + "\n"


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--log",
        type=Path,
        required=True,
        help="Application log that contains the boot timeline line.",
    )
    parser.add_argument(
        "--baseline",
        type=Path,
        required=True,
        help="JSON baseline keyed by <platform>:<metric> or by bare metric.",
    )
    parser.add_argument(
        "--platform",
        help=(
            "Scope the baseline key to this platform (macos, linux, windows); "
            "omit it to read the legacy bare-metric key."
        ),
    )
    parser.add_argument(
        "--max-increase-percent",
        type=float,
        default=MAX_INCREASE_PERCENT,
    )
    parser.add_argument(
        "--write-baseline",
        action="store_true",
        help="Record the measured cold start as the new baseline.",
    )
    parser.add_argument(
        "--summary",
        type=Path,
        help="Append the Markdown report to this file (also printed).",
    )
    args = parser.parse_args(argv)

    try:
        log_path = Path(path_guard.resolve_trusted_path(args.log, flag="--log"))
        baseline_path = Path(
            path_guard.resolve_trusted_path(args.baseline, flag="--baseline")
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
        text = log_path.read_text(encoding="utf-8", errors="replace")
    except OSError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1

    sample = parse_boot_ms(text)
    if sample is None:
        print(
            "ERROR: no `boot timeline` line found in the log",
            file=sys.stderr,
        )
        return 1
    metric, current_ms = sample
    key = baseline_key(metric, args.platform)

    if args.write_baseline:
        try:
            baseline = load_baseline(baseline_path) if baseline_path.exists() else {}
        except (OSError, ValueError) as exc:
            print(f"ERROR: {exc}", file=sys.stderr)
            return 1
        baseline[key] = current_ms
        baseline_path.write_text(
            json.dumps(baseline, indent=2, sort_keys=True) + "\n",
            encoding="utf-8",
        )
        print(f"Baseline written to {baseline_path}: {baseline}")
        return 0

    try:
        baseline = load_baseline(baseline_path)
    except (OSError, ValueError) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1

    recorded = baseline.get(key)
    if recorded is None:
        print(
            f"::notice::No {key} baseline yet; run check_cold_start.py "
            "--write-baseline once to record it."
        )
        return 0

    increase = compare(
        current_ms,
        recorded,
        max_increase_percent=args.max_increase_percent,
    )
    report = render(
        key,
        current_ms,
        recorded,
        increase,
        max_increase_percent=args.max_increase_percent,
    )
    sys.stdout.write(report)
    if summary_path is not None:
        with summary_path.open("a", encoding="utf-8") as handle:
            handle.write(report)
    return 1 if increase is not None else 0


if __name__ == "__main__":
    raise SystemExit(main())
