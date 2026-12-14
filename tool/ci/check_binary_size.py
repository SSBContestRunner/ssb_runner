"""Compare a platform build artifact against its committed size baseline.

The strict release gate blocks a binary that grows by more than 3% between two
builds while the app is otherwise unchanged (docs/design/quality_gates_strict.md
§10). The baseline is a JSON file mapping artifact names to byte totals; pass
``--write-baseline`` to refresh it from the current build.
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

import path_guard

MAX_INCREASE_PERCENT = 3.0


def total_size(path: Path) -> int:
    """Bytes of ``path``: the file size, or the sum of a directory tree."""
    if path.is_file():
        return path.stat().st_size
    if not path.exists():
        raise FileNotFoundError(path)
    return sum(entry.stat().st_size for entry in path.rglob("*") if entry.is_file())


def collect_sizes(targets: list[tuple[str, Path]]) -> dict[str, int]:
    return {name: total_size(path) for name, path in targets}


def load_baseline(path: Path) -> dict[str, int]:
    payload = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(payload, dict):
        raise ValueError(f"Unexpected baseline payload in {path}")
    return {str(key): int(value) for key, value in payload.items()}


def compare(
    current: dict[str, int],
    baseline: dict[str, int],
    *,
    max_increase_percent: float = MAX_INCREASE_PERCENT,
) -> list[str]:
    """Return one row per artifact that exceeds the growth budget."""
    rows: list[str] = []
    for name, size in sorted(current.items()):
        base = baseline.get(name)
        if base is None or base <= 0:
            continue
        increase = (size - base) * 100 / base
        if increase > max_increase_percent:
            rows.append(f"| `{name}` | {base} | {size} | {increase:+.2f}% |")
    return rows


def render(rows: list[str], *, max_increase_percent: float) -> str:
    lines = [
        "## Binary size regression",
        "",
        f"Artifacts may grow by at most {max_increase_percent:.1f}% against "
        "the baseline.",
        "",
    ]
    if not rows:
        lines.append("Every artifact stays within the size budget.")
        return "\n".join(lines) + "\n"
    lines.extend(
        [
            "| Artifact | Baseline (bytes) | Current (bytes) | Growth |",
            "| :--- | ---: | ---: | ---: |",
            *rows,
            "",
            f"**{len(rows)} artifact(s) exceeded the "
            f"{max_increase_percent:.1f}% budget.**",
        ]
    )
    return "\n".join(lines) + "\n"


def _parse_target(value: str) -> tuple[str, Path]:
    if "=" not in value:
        raise argparse.ArgumentTypeError(f"Expected NAME=PATH, got {value!r}")
    name, path = value.split("=", 1)
    return name.strip(), Path(path)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--artifact",
        action="append",
        type=_parse_target,
        default=[],
        metavar="NAME=PATH",
        help="Artifact name and file/directory to measure. Repeatable.",
    )
    parser.add_argument(
        "--baseline",
        type=Path,
        required=True,
        help="JSON baseline written by a previous run.",
    )
    parser.add_argument(
        "--max-increase-percent",
        type=float,
        default=MAX_INCREASE_PERCENT,
    )
    parser.add_argument(
        "--write-baseline",
        action="store_true",
        help="Overwrite the baseline with the measured sizes instead of comparing.",
    )
    parser.add_argument(
        "--summary",
        type=Path,
        help="Write the Markdown report to this file (also printed to stdout).",
    )
    args = parser.parse_args(argv)

    if not args.artifact:
        print("ERROR: at least one --artifact NAME=PATH is required", file=sys.stderr)
        return 1

    try:
        targets = [
            (
                name,
                Path(
                    path_guard.resolve_trusted_path(
                        path,
                        flag=f"--artifact {name}",
                        allow_root=True,
                    )
                ),
            )
            for name, path in args.artifact
        ]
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
        current = collect_sizes(targets)
        if args.write_baseline:
            baseline_path.write_text(
                json.dumps(current, indent=2, sort_keys=True) + "\n",
                encoding="utf-8",
            )
            print(f"Baseline written to {baseline_path}: {current}")
            return 0
        baseline = load_baseline(baseline_path)
    except (OSError, ValueError) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 1

    rows = compare(
        current,
        baseline,
        max_increase_percent=args.max_increase_percent,
    )
    report = render(rows, max_increase_percent=args.max_increase_percent)
    sys.stdout.write(report)
    if summary_path is not None:
        with summary_path.open("a", encoding="utf-8") as handle:
            handle.write(report)
    return 1 if rows else 0


if __name__ == "__main__":
    raise SystemExit(main())
