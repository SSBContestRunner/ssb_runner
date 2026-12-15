"""Confine CLI-supplied paths to a fixed set of trusted roots.

``pythonsecurity:S8707`` treats ``argparse`` results as attacker-controlled, so a
path that reaches a file sink is normalized with ``os.path.realpath`` and then
required to stay strictly under one of three roots: the current working
directory, the system temp directory (plus ``RUNNER_TEMP`` when the CI runner
sets it, which is where the step summary lives), or ``tool/ci`` itself, where the
committed baselines sit. ``$HOME`` is deliberately not a root: the cold-start log
lives there, so the smoke scripts copy it into the temp directory instead of
granting the whole home directory to the gate. A filesystem root is never a root
either, even when the process runs with ``cwd=/``
(docs/design/sonar_issues_remediation_design.md §3.2).
"""

from __future__ import annotations

import os
import tempfile
from collections.abc import Iterable
from pathlib import Path

# Directory holding this module and the committed baselines; the containerised
# Linux smoke test mounts it at /tool-ci, so the baseline stays a trusted path.
TOOL_DIR = Path(__file__).resolve().parent


def trusted_roots(extra: Iterable[str | os.PathLike[str]] = ()) -> tuple[str, ...]:
    """Resolved directories a guarded path may live under."""
    candidates: list[str | os.PathLike[str]] = [
        os.getcwd(),
        tempfile.gettempdir(),
        TOOL_DIR,
    ]
    runner_temp = os.environ.get("RUNNER_TEMP", "").strip()
    if runner_temp:
        candidates.append(runner_temp)
    candidates.extend(extra)

    roots: list[str] = []
    for candidate in candidates:
        resolved = os.path.realpath(os.fspath(candidate))
        # A filesystem root is its own dirname and would trust every path, which
        # is exactly the boundary we want to keep; the containerised smoke test
        # runs with cwd=/ and then only /tmp and /tool-ci remain.
        if os.path.dirname(resolved) == resolved:
            continue
        if resolved not in roots:
            roots.append(resolved)
    return tuple(roots)


def resolve_trusted_path(
    raw: str | os.PathLike[str],
    *,
    flag: str,
    allow_root: bool = False,
) -> str:
    """Resolve ``raw`` and require it to stay under one trusted root.

    Every comparison appends ``os.sep`` to the root, so a path that merely
    shares a prefix with a root (``<root>-sibling``) is rejected rather than
    accepted by a bare ``startswith``. The root itself names a directory, which
    is only meaningful to the callers that measure one, hence ``allow_root``.
    """
    raw_path = os.fspath(raw)
    resolved = os.path.realpath(raw_path)
    roots = trusted_roots()
    for root in roots:
        if resolved == root:
            if allow_root:
                return resolved
            continue
        if resolved.startswith(root + os.sep):
            return resolved
    raise ValueError(
        f"{flag} path {raw_path!r} resolves to {resolved!r}, outside the "
        f"trusted roots: {', '.join(roots)}"
    )
