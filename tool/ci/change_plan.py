#!/usr/bin/env python3
"""Plan CI work for pull requests, merge groups and branch pushes.

The scheduler is deliberately conservative: only a non-empty, fully parsed diff
whose every path is documentation (and none is a build input) may skip code
checks. A missing baseline, incomplete history, submodule change or git failure
produces a valid conservative plan that runs every applicable check; a missing
or malformed trusted policy fails planning so CI Gate blocks the merge.

This module only uses the Python standard library so Change Detection can run
on a plain ubuntu-latest runner without installing Flutter or the Dart SDK.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import subprocess
import sys
from pathlib import Path
from typing import Any

ALLOWED_EVENTS = {
    "pull_request",
    "merge_group",
    "push",
    "workflow_dispatch",
    "schedule",
}
EVENT_ALIASES = {"workflow_call": "workflow_call"}
ZERO_SHA_RE = re.compile(r"^0+$")


class PolicyError(ValueError):
    """The trusted policy is missing or invalid."""


class GitError(RuntimeError):
    """A required git operation failed."""


# --- Minimal YAML subset parser -------------------------------------------------


def _strip_comment(raw: str) -> str:
    in_single = False
    in_double = False
    escaped = False
    for index, char in enumerate(raw):
        if escaped:
            escaped = False
            continue
        if in_double and char == "\\":
            escaped = True
            continue
        if char == "'" and not in_double:
            in_single = not in_single
        elif char == '"' and not in_single:
            in_double = not in_double
        elif char == "#" and not in_single and not in_double:
            return raw[:index]
    return raw


def _parse_scalar(raw: str) -> Any:
    value = raw.strip()
    if value == "":
        return None
    if value.startswith("'") and value.endswith("'") and len(value) >= 2:
        return value[1:-1].replace("''", "'")
    if value.startswith('"') and value.endswith('"') and len(value) >= 2:
        try:
            return json.loads(value)
        except json.JSONDecodeError as error:
            raise PolicyError(f"invalid double-quoted scalar {value!r}") from error
    if value.startswith("[") and value.endswith("]"):
        body = value[1:-1].strip()
        if not body:
            return []
        items: list[Any] = []
        current = ""
        quote: str | None = None
        escaped = False
        for char in body:
            if quote is not None:
                current += char
                if escaped:
                    escaped = False
                elif char == "\\" and quote == '"':
                    escaped = True
                elif char == quote:
                    quote = None
                continue
            if char in {"'", '"'}:
                quote = char
                current += char
            elif char == ",":
                items.append(_parse_scalar(current))
                current = ""
            else:
                current += char
        if quote is not None:
            raise PolicyError(f"unterminated quote in inline list {value!r}")
        items.append(_parse_scalar(current))
        return items
    if value == "true":
        return True
    if value == "false":
        return False
    if value in {"null", "~"}:
        return None
    if re.fullmatch(r"-?\d+", value):
        return int(value)
    return value


def _split_key_value(content: str) -> tuple[str, str]:
    quote: str | None = None
    escaped = False
    for index, char in enumerate(content):
        if quote is not None:
            if escaped:
                escaped = False
            elif char == "\\" and quote == '"':
                escaped = True
            elif char == quote:
                quote = None
            continue
        if char in {"'", '"'}:
            quote = char
        elif char == ":":
            key = content[:index].strip()
            if not key:
                raise PolicyError(f"empty mapping key in line {content!r}")
            return key, content[index + 1 :].strip()
    raise PolicyError(f"expected 'key: value' in line {content!r}")


def _parse_block(
    lines: list[tuple[int, str, int]], index: int, indent: int
) -> tuple[Any, int]:
    if index >= len(lines):
        return None, index
    is_list = lines[index][1] == "-" or lines[index][1].startswith("- ")
    if is_list:
        items: list[Any] = []
        while index < len(lines):
            line_indent, content, _lineno = lines[index]
            if line_indent < indent:
                break
            if line_indent != indent:
                raise PolicyError("inconsistent list indentation")
            if not (content == "-" or content.startswith("- ")):
                break
            item_text = content[1:].strip()
            index += 1
            if item_text:
                if ":" in item_text and not item_text.startswith(("'", '"')):
                    raise PolicyError(
                        "list-of-mappings syntax is not supported by the "
                        "change-filter parser"
                    )
                items.append(_parse_scalar(item_text))
            elif index < len(lines) and lines[index][0] > indent:
                child, index = _parse_block(lines, index, lines[index][0])
                items.append(child)
            else:
                items.append(None)
        return items, index

    mapping: dict[str, Any] = {}
    while index < len(lines):
        line_indent, content, lineno = lines[index]
        if line_indent < indent:
            break
        if line_indent != indent:
            raise PolicyError(f"inconsistent mapping indentation at line {lineno}")
        if content == "-" or content.startswith("- "):
            break
        key, value_text = _split_key_value(content)
        if key in mapping:
            raise PolicyError(f"duplicate key {key!r} at line {lineno}")
        index += 1
        if value_text:
            mapping[key] = _parse_scalar(value_text)
        elif index < len(lines) and lines[index][0] > indent:
            child, index = _parse_block(lines, index, lines[index][0])
            mapping[key] = child
        else:
            mapping[key] = None
    return mapping, index


def parse_yaml_subset(text: str) -> Any:
    """Parse the small YAML subset used by `.github/ci/change-filters.yml`."""
    raw_lines = text.replace("\r\n", "\n").split("\n")
    lines: list[tuple[int, str, int]] = []
    for lineno, raw in enumerate(raw_lines, 1):
        if "\t" in raw[: len(raw) - len(raw.lstrip())]:
            raise PolicyError(f"tabs are not allowed in indentation (line {lineno})")
        without_comment = _strip_comment(raw).rstrip()
        if not without_comment.strip():
            continue
        indent = len(without_comment) - len(without_comment.lstrip(" "))
        lines.append((indent, without_comment.strip(), lineno))
    if not lines:
        raise PolicyError("empty policy file")
    top_indent = lines[0][0]
    if top_indent != 0:
        raise PolicyError("policy must start at column 0")
    parsed, index = _parse_block(lines, 0, top_indent)
    if index != len(lines):
        raise PolicyError(f"unexpected content at line {lines[index][2]}")
    return parsed


# --- Policy loading -------------------------------------------------------------


def _require_mapping(value: Any, where: str) -> dict[str, Any]:
    if not isinstance(value, dict):
        raise PolicyError(f"{where} must be a mapping")
    return value


def _require_string(value: Any, where: str) -> str:
    if not isinstance(value, str) or not value.strip():
        raise PolicyError(f"{where} must be a non-empty string")
    return value


def _require_string_list(
    value: Any, where: str, *, allow_empty: bool = True
) -> list[str]:
    if not isinstance(value, list):
        raise PolicyError(f"{where} must be a list")
    if not value and not allow_empty:
        raise PolicyError(f"{where} must not be empty")
    result: list[str] = []
    for index, item in enumerate(value):
        result.append(_require_string(item, f"{where}[{index}]"))
    return result


def _normalize_policy(raw: Any) -> dict[str, Any]:
    root = _require_mapping(raw, "policy")
    version = root.get("version")
    if not isinstance(version, int) or isinstance(version, bool) or version < 1:
        raise PolicyError("policy.version must be a positive integer")
    docs_raw = _require_mapping(root.get("docs"), "policy.docs")
    docs = {
        "paths": _require_string_list(
            docs_raw.get("paths"), "policy.docs.paths", allow_empty=False
        ),
        "build_inputs": _require_string_list(
            docs_raw.get("build_inputs", []), "policy.docs.build_inputs"
        ),
    }
    path_sets_raw = root.get("path_sets", {})
    path_sets_map = _require_mapping(path_sets_raw, "policy.path_sets")
    path_sets: dict[str, list[str]] = {}
    for name, patterns in path_sets_map.items():
        path_sets[_require_string(name, "policy.path_sets key")] = _require_string_list(
            patterns, f"policy.path_sets.{name}", allow_empty=False
        )
    tasks_raw = _require_mapping(root.get("tasks"), "policy.tasks")
    if not tasks_raw:
        raise PolicyError("policy.tasks must not be empty")
    tasks: dict[str, Any] = {}
    for task_id, task_value in tasks_raw.items():
        task_id = _require_string(task_id, "task id")
        if not re.fullmatch(r"[a-z0-9_]+", task_id):
            raise PolicyError(f"task id {task_id!r} must use lowercase snake_case")
        task_map = _require_mapping(task_value, f"policy.tasks.{task_id}")
        name = _require_string(task_map.get("name"), f"{task_id}.name")
        workflow = _require_string(task_map.get("workflow"), f"{task_id}.workflow")
        job = _require_string(task_map.get("job"), f"{task_id}.job")
        blocking = task_map.get("blocking")
        if not isinstance(blocking, bool):
            raise PolicyError(f"{task_id}.blocking must be a boolean")
        events = _require_string_list(
            task_map.get("events"), f"{task_id}.events", allow_empty=False
        )
        unknown_events = sorted(set(events) - ALLOWED_EVENTS)
        if unknown_events:
            raise PolicyError(
                f"{task_id}.events has unsupported events: {unknown_events}"
            )
        if len(set(events)) != len(events):
            raise PolicyError(f"{task_id}.events contains duplicates")
        branches: dict[str, list[str]] = {}
        branches_raw = task_map.get("branches", {})
        if branches_raw is not None:
            branches_map = _require_mapping(branches_raw, f"{task_id}.branches")
            for event_name, patterns in branches_map.items():
                if event_name not in events:
                    raise PolicyError(
                        f"{task_id}.branches references non-applicable event "
                        f"{event_name!r}"
                    )
                branches[event_name] = _require_string_list(
                    patterns,
                    f"{task_id}.branches.{event_name}",
                    allow_empty=False,
                )
        depends_on = _require_string_list(
            task_map.get("depends_on", []), f"{task_id}.depends_on"
        )
        path_set = task_map.get("path_set")
        if path_set is not None:
            path_set = _require_string(path_set, f"{task_id}.path_set")
            if path_set not in path_sets:
                raise PolicyError(
                    f"{task_id}.path_set references unknown path set {path_set!r}"
                )
        path_set_events = _require_string_list(
            task_map.get("path_set_events", []),
            f"{task_id}.path_set_events",
        )
        if path_set is None and path_set_events:
            raise PolicyError(f"{task_id}.path_set_events requires task.path_set")
        for event_name in path_set_events:
            if event_name not in events:
                raise PolicyError(
                    f"{task_id}.path_set_events references non-applicable event "
                    f"{event_name!r}"
                )
        requires_input = task_map.get("requires_input")
        if requires_input is not None:
            requires_input = _require_string(
                requires_input, f"{task_id}.requires_input"
            )
        same_repo_pr = task_map.get("same_repo_pr", False)
        if not isinstance(same_repo_pr, bool):
            raise PolicyError(f"{task_id}.same_repo_pr must be a boolean")
        skip_on_docs = task_map.get("skip_on_docs", True)
        if not isinstance(skip_on_docs, bool):
            raise PolicyError(f"{task_id}.skip_on_docs must be a boolean")
        group = task_map.get("group")
        if group is not None:
            group = _require_string(group, f"{task_id}.group")
        tasks[task_id] = {
            "id": task_id,
            "name": name,
            "workflow": workflow,
            "job": job,
            "blocking": blocking,
            "events": events,
            "branches": branches,
            "depends_on": depends_on,
            "path_set": path_set,
            "path_set_events": path_set_events,
            "requires_input": requires_input,
            "same_repo_pr": same_repo_pr,
            "skip_on_docs": skip_on_docs,
            "group": group,
        }

    for task_id, task in tasks.items():
        for dependency in task["depends_on"]:
            if dependency not in tasks:
                raise PolicyError(
                    f"{task_id}.depends_on references unknown task {dependency!r}"
                )
            if dependency == task_id:
                raise PolicyError(f"{task_id} depends on itself")
    _check_task_cycles(tasks)

    group_workflows: dict[str, str] = {}
    for _task_id, task in tasks.items():
        group = task["group"]
        if group is None:
            continue
        previous = group_workflows.setdefault(group, task["workflow"])
        if previous != task["workflow"]:
            raise PolicyError(
                f"group {group!r} mixes workflows {previous!r} and {task['workflow']!r}"
            )
    return {
        "version": version,
        "docs": docs,
        "path_sets": path_sets,
        "tasks": tasks,
    }


def _check_task_cycles(tasks: dict[str, Any]) -> None:
    visiting: set[str] = set()
    visited: set[str] = set()

    def visit(task_id: str) -> None:
        if task_id in visited:
            return
        if task_id in visiting:
            raise PolicyError(f"dependency cycle involving {task_id!r}")
        visiting.add(task_id)
        for dependency in tasks[task_id]["depends_on"]:
            visit(dependency)
        visiting.remove(task_id)
        visited.add(task_id)

    for task_id in tasks:
        visit(task_id)


def load_policy_file(path: Path) -> tuple[dict[str, Any], str]:
    try:
        raw_text = path.read_text(encoding="utf-8")
    except OSError as error:
        raise PolicyError(f"cannot read policy {path}: {error}") from error
    parsed = parse_yaml_subset(raw_text)
    return _normalize_policy(parsed), hashlib.sha256(raw_text.encode()).hexdigest()


# --- Glob matching --------------------------------------------------------------


def glob_to_regex(pattern: str) -> re.Pattern[str]:
    regex = ["^"]
    index = 0
    while index < len(pattern):
        if pattern.startswith("**/", index):
            regex.append("(?:.*/)?")
            index += 3
        elif pattern.startswith("**", index):
            regex.append(".*")
            index += 2
        elif pattern[index] == "*":
            regex.append("[^/]*")
            index += 1
        elif pattern[index] == "?":
            regex.append("[^/]")
            index += 1
        else:
            regex.append(re.escape(pattern[index]))
            index += 1
    regex.append("$")
    return re.compile("".join(regex))


def matches_any(path: str, patterns: list[str]) -> bool:
    return any(glob_to_regex(pattern).fullmatch(path) for pattern in patterns)


# --- Git helpers ----------------------------------------------------------------


def _run_git(
    repo: Path, *args: str, check: bool = True
) -> subprocess.CompletedProcess[bytes]:
    try:
        completed = subprocess.run(
            ["git", "-C", str(repo), *args],
            capture_output=True,
            check=False,
        )
    except OSError as error:
        raise GitError(f"cannot execute git: {error}") from error
    if check and completed.returncode != 0:
        message = completed.stderr.decode("utf-8", "replace").strip()
        raise GitError(f"git {' '.join(args)} failed: {message}")
    return completed


def _is_shallow(repo: Path) -> bool:
    completed = _run_git(repo, "rev-parse", "--is-shallow-repository", check=False)
    return (
        completed.returncode == 0
        and completed.stdout.decode("utf-8", "replace").strip() == "true"
    )


def _unshallow(repo: Path, allow_fetch: bool) -> bool:
    if not allow_fetch or not _is_shallow(repo):
        return False
    completed = _run_git(
        repo, "fetch", "--no-tags", "--unshallow", "origin", check=False
    )
    return completed.returncode == 0


def ensure_commit(repo: Path, sha: str, allow_fetch: bool) -> tuple[bool, bool]:
    """Return (exists, fetched_any)."""
    if not sha or ZERO_SHA_RE.fullmatch(sha):
        return False, False
    completed = _run_git(repo, "cat-file", "-e", f"{sha}^{{commit}}", check=False)
    if completed.returncode == 0:
        return True, False
    if not allow_fetch:
        return False, False
    fetched = False
    for args in (
        ("fetch", "--no-tags", "origin", sha),
        ("fetch", "--no-tags", "--depth=1", "origin", sha),
    ):
        attempt = _run_git(repo, *args, check=False)
        if attempt.returncode == 0:
            fetched = True
            break
    if not fetched:
        return False, False
    exists = _run_git(repo, "cat-file", "-e", f"{sha}^{{commit}}", check=False)
    return exists.returncode == 0, fetched


def merge_base(repo: Path, left: str, right: str, allow_fetch: bool) -> str:
    for _attempt in range(2):
        completed = _run_git(repo, "merge-base", left, right, check=False)
        if completed.returncode == 0:
            result = completed.stdout.decode("utf-8", "replace").strip()
            if result:
                return result
        if _unshallow(repo, allow_fetch):
            continue
        break
    raise GitError(f"cannot find merge-base for {left} and {right}")


def is_ancestor(repo: Path, ancestor: str, descendant: str, allow_fetch: bool) -> bool:
    for _attempt in range(2):
        completed = _run_git(
            repo,
            "merge-base",
            "--is-ancestor",
            ancestor,
            descendant,
            check=False,
        )
        if completed.returncode == 0:
            return True
        if completed.returncode == 1:
            if _is_shallow(repo) and allow_fetch and _unshallow(repo, allow_fetch):
                continue
            return False
        if _unshallow(repo, allow_fetch):
            continue
        break
    raise GitError(f"cannot test ancestry of {ancestor} from {descendant}")


def resolve_branch_sha(repo: Path, branch: str, allow_fetch: bool) -> str:
    completed = _run_git(
        repo,
        "ls-remote",
        "--heads",
        "origin",
        f"refs/heads/{branch}",
        check=False,
    )
    if completed.returncode == 0:
        output = completed.stdout.decode("utf-8", "replace").strip()
        if output:
            return output.splitlines()[0].split()[0]
    local = _run_git(
        repo,
        "rev-parse",
        "--verify",
        f"refs/remotes/origin/{branch}",
        check=False,
    )
    if local.returncode == 0:
        result = local.stdout.decode("utf-8", "replace").strip()
        if result:
            return result
    if allow_fetch:
        fetched = _run_git(
            repo,
            "fetch",
            "--no-tags",
            "origin",
            f"refs/heads/{branch}",
            check=False,
        )
        if fetched.returncode == 0:
            resolved = _run_git(repo, "rev-parse", "FETCH_HEAD", check=False)
            if resolved.returncode == 0:
                result = resolved.stdout.decode("utf-8", "replace").strip()
                if result:
                    return result
    raise GitError(f"cannot resolve target branch {branch!r}")


def diff_paths(
    repo: Path, left: str, right: str, allow_fetch: bool
) -> tuple[list[str], bool]:
    for _attempt in range(2):
        completed = _run_git(
            repo,
            "diff",
            "--raw",
            "-z",
            "--no-renames",
            "--no-ext-diff",
            "--diff-filter=ACDMRTUXB",
            left,
            right,
            "--",
            check=False,
        )
        if completed.returncode == 0:
            return _parse_raw_diff(completed.stdout)
        left_ok, _ = ensure_commit(repo, left, allow_fetch)
        right_ok, _ = ensure_commit(repo, right, allow_fetch)
        if left_ok and right_ok and _unshallow(repo, allow_fetch):
            continue
        break
    message = completed.stderr.decode("utf-8", "replace").strip()
    raise GitError(f"git diff failed: {message}")


def _parse_raw_diff(raw: bytes) -> tuple[list[str], bool]:
    if not raw:
        return [], False
    tokens = raw.split(b"\0")
    index = 0
    paths: list[str] = []
    seen: set[str] = set()
    submodule_changed = False
    while index < len(tokens):
        token = tokens[index]
        if token == b"":
            index += 1
            continue
        if not token.startswith(b":"):
            raise GitError("unexpected git raw diff record")
        meta = token[1:].decode("ascii", "replace").split(" ")
        if len(meta) < 5:
            raise GitError("malformed git raw diff metadata")
        old_mode, new_mode = meta[0], meta[1]
        if old_mode == "160000" or new_mode == "160000":
            submodule_changed = True
        index += 1
        if index >= len(tokens) or tokens[index] == b"":
            raise GitError("git raw diff record has no path")
        path = tokens[index].decode("utf-8", "replace")
        if path not in seen:
            seen.add(path)
            paths.append(path)
        index += 1
    return paths, submodule_changed


# --- Planning -------------------------------------------------------------------


def _strip_ref(ref: str) -> str:
    for prefix in ("refs/heads/", "refs/remotes/origin/"):
        if ref.startswith(prefix):
            return ref[len(prefix) :]
    return ref


def _parse_bool(value: Any, default: bool) -> bool:
    if isinstance(value, bool):
        return value
    if isinstance(value, str):
        lowered = value.strip().lower()
        if lowered in {"true", "1", "yes"}:
            return True
        if lowered in {"false", "0", "no", ""}:
            return False
    if value is None:
        return default
    return bool(value)


def _branch_allowed(task: dict[str, Any], event_name: str, target_branch: str) -> bool:
    patterns = task["branches"].get(event_name)
    if not patterns:
        return True
    return matches_any(target_branch, patterns)


def _event_context(
    event_name: str,
    payload: dict[str, Any],
    event_sha: str,
    ref_argument: str,
) -> dict[str, Any]:
    repository = payload.get("repository")
    if not isinstance(repository, dict):
        repository = {}
    default_branch = repository.get("default_branch") or "main"
    context: dict[str, Any] = {
        "event": event_name,
        "event_sha": event_sha,
        "payload": payload,
        "target_branch": default_branch,
        "base_sha": "",
        "head_sha": "",
        "before": "",
        "after": "",
        "pr_head_sha": None,
        "same_repo_pr": True,
        "inputs": {},
        "full_event": event_name in {"workflow_dispatch", "schedule"},
    }
    if event_name == "pull_request":
        pull_request = payload.get("pull_request") or {}
        base = pull_request.get("base") or {}
        head = pull_request.get("head") or {}
        context["base_sha"] = str(base.get("sha") or "")
        context["head_sha"] = str(head.get("sha") or "")
        context["pr_head_sha"] = context["head_sha"] or None
        context["target_branch"] = str(base.get("ref") or default_branch)
        head_repo = head.get("repo") or {}
        context["same_repo_pr"] = not head_repo.get("full_name") or head_repo.get(
            "full_name"
        ) == repository.get("full_name")
        context["inputs"] = payload.get("inputs") or {}
    elif event_name == "merge_group":
        merge_group = payload.get("merge_group") or {}
        context["base_sha"] = str(merge_group.get("base_sha") or "")
        context["head_sha"] = str(merge_group.get("head_sha") or "")
        context["target_branch"] = _strip_ref(
            str(
                merge_group.get("base_ref")
                or _strip_ref(str(payload.get("ref") or ""))
                or default_branch
            )
        )
        context["inputs"] = payload.get("inputs") or {}
    elif event_name == "push":
        context["before"] = str(payload.get("before") or "")
        context["after"] = str(payload.get("after") or event_sha)
        context["base_sha"] = context["before"]
        context["head_sha"] = context["after"]
        ref = str(payload.get("ref") or ref_argument or "")
        context["target_branch"] = (
            _strip_ref(ref) if ref.startswith("refs/heads/") else default_branch
        )
        context["inputs"] = payload.get("inputs") or {}
    else:
        ref = str(payload.get("ref") or ref_argument or f"refs/heads/{default_branch}")
        context["target_branch"] = _strip_ref(ref)
        context["head_sha"] = event_sha
        context["base_sha"] = str(payload.get("before") or "")
        context["inputs"] = (
            payload.get("inputs") if isinstance(payload.get("inputs"), dict) else {}
        )
    return context


def _comparison_for_event(
    repo: Path,
    policy: dict[str, Any],
    context: dict[str, Any],
    event_sha: str,
    allow_fetch: bool,
) -> dict[str, Any]:
    """Compute changed paths and comparison metadata with conservative fallback."""
    event_name = context["event"]
    result: dict[str, Any] = {
        "paths": [],
        "submodule_changed": False,
        "fallback": False,
        "fallback_reason": None,
        "merge_bases": [],
        "target_sha": "",
        "ranges": [],
    }
    if event_name in {"workflow_dispatch", "schedule"}:
        return result

    if event_name == "pull_request":
        base_sha = context["base_sha"]
        head_sha = context["head_sha"]
        if not base_sha or not head_sha:
            result["fallback"] = True
            result["fallback_reason"] = "missing_pr_base_or_head_sha"
            return result
        if not ensure_commit(repo, base_sha, allow_fetch)[0]:
            result["fallback"] = True
            result["fallback_reason"] = "missing_pr_base_commit"
            return result
        if not ensure_commit(repo, head_sha, allow_fetch)[0]:
            result["fallback"] = True
            result["fallback_reason"] = "missing_pr_head_commit"
            return result
        try:
            base_point = merge_base(repo, base_sha, head_sha, allow_fetch)
            paths, submodule = diff_paths(repo, base_point, head_sha, allow_fetch)
        except GitError as error:
            result["fallback"] = True
            result["fallback_reason"] = f"pr_diff_failed: {error}"
            return result
        result["paths"] = paths
        result["submodule_changed"] = submodule
        result["merge_bases"] = [base_point]
        result["target_sha"] = base_sha
        result["ranges"] = [
            {"from": base_point, "to": head_sha, "label": "pr_merge_base"}
        ]
        return result

    if event_name == "merge_group":
        base_sha = context["base_sha"]
        head_sha = context["head_sha"]
        target_branch = context["target_branch"]
        if not base_sha or not head_sha:
            result["fallback"] = True
            result["fallback_reason"] = "missing_merge_group_base_or_head_sha"
            return result
        try:
            target_sha = context.get("pinned_target") or resolve_branch_sha(
                repo, target_branch, allow_fetch
            )
        except GitError as error:
            result["fallback"] = True
            result["fallback_reason"] = f"target_branch_unresolved: {error}"
            return result
        result["target_sha"] = target_sha
        for label, sha in (
            ("merge_group_base", base_sha),
            ("merge_group_head", head_sha),
            ("target_branch", target_sha),
        ):
            if not ensure_commit(repo, sha, allow_fetch)[0]:
                result["fallback"] = True
                result["fallback_reason"] = f"missing_{label}_commit"
                return result
        try:
            base_in_target = is_ancestor(repo, base_sha, target_sha, allow_fetch)
            base_in_head = is_ancestor(repo, base_sha, head_sha, allow_fetch)
            # A stacked queue parent may extend main without being merged yet.
            stacked = (
                not base_in_target
                and base_in_head
                and is_ancestor(repo, target_sha, base_sha, allow_fetch)
            )
        except GitError as error:
            result["fallback"] = True
            result["fallback_reason"] = f"merge_group_ancestry_failed: {error}"
            return result
        if not base_in_target and not stacked:
            result["fallback"] = True
            result["fallback_reason"] = "merge_group_base_not_in_target_history"
            return result
        if not base_in_head:
            result["fallback"] = True
            result["fallback_reason"] = "merge_group_base_not_ancestor_of_candidate"
            return result
        try:
            group_base = merge_base(repo, base_sha, head_sha, allow_fetch)
            target_base = merge_base(repo, target_sha, head_sha, allow_fetch)
            group_paths, group_submodule = diff_paths(
                repo, group_base, head_sha, allow_fetch
            )
            cumulative_paths: list[str] = []
            cumulative_submodule = False
            if target_base != group_base:
                cumulative_paths, cumulative_submodule = diff_paths(
                    repo, target_base, head_sha, allow_fetch
                )
            else:
                cumulative_paths, cumulative_submodule = (
                    group_paths,
                    group_submodule,
                )
        except GitError as error:
            result["fallback"] = True
            result["fallback_reason"] = f"merge_group_diff_failed: {error}"
            return result
        merged = list(group_paths)
        seen = set(merged)
        for path in cumulative_paths:
            if path not in seen:
                seen.add(path)
                merged.append(path)
        result["paths"] = merged
        result["submodule_changed"] = group_submodule or cumulative_submodule
        merge_bases = [group_base]
        if target_base not in merge_bases:
            merge_bases.append(target_base)
        result["merge_bases"] = merge_bases
        result["ranges"] = [
            {
                "from": group_base,
                "to": head_sha,
                "label": "merge_group_baseline",
            }
        ]
        if target_base != group_base:
            result["ranges"].append(
                {
                    "from": target_base,
                    "to": head_sha,
                    "label": "target_branch_common_base",
                }
            )
        return result

    if event_name == "push":
        before = context["before"]
        after = context["after"]
        if not before or ZERO_SHA_RE.fullmatch(before):
            result["fallback"] = True
            result["fallback_reason"] = "push_before_sha_missing_or_zero"
            return result
        if not after or ZERO_SHA_RE.fullmatch(after):
            result["fallback"] = True
            result["fallback_reason"] = "push_after_sha_missing_or_zero"
            return result
        for label, sha in (("push_before", before), ("push_after", after)):
            if not ensure_commit(repo, sha, allow_fetch)[0]:
                result["fallback"] = True
                result["fallback_reason"] = f"missing_{label}_commit"
                return result
        try:
            paths, submodule = diff_paths(repo, before, after, allow_fetch)
        except GitError as error:
            result["fallback"] = True
            result["fallback_reason"] = f"push_diff_failed: {error}"
            return result
        result["paths"] = paths
        result["submodule_changed"] = submodule
        result["target_sha"] = after
        result["ranges"] = [{"from": before, "to": after, "label": "push_before_after"}]
        return result

    result["fallback"] = True
    result["fallback_reason"] = f"unsupported_event_{event_name}"
    return result


def _classify(
    policy: dict[str, Any],
    comparison: dict[str, Any],
    event_name: str,
) -> dict[str, Any]:
    if event_name in {"workflow_dispatch", "schedule"}:
        return {
            "classification": "full",
            "reason": f"{event_name}_always_runs_full_checks",
            "blocking_paths": [],
            "build_input_paths": [],
        }
    if comparison["fallback"]:
        return {
            "classification": "code",
            "reason": "conservative_fallback: " + str(comparison["fallback_reason"]),
            "blocking_paths": [],
            "build_input_paths": [],
        }
    paths = comparison["paths"]
    if not paths:
        return {
            "classification": "code",
            "reason": "empty_diff_is_not_documentation_only",
            "blocking_paths": [],
            "build_input_paths": [],
        }
    if comparison["submodule_changed"]:
        return {
            "classification": "code",
            "reason": "submodule_pointer_changed",
            "blocking_paths": [],
            "build_input_paths": [],
        }
    docs_patterns = policy["docs"]["paths"]
    build_inputs = policy["docs"]["build_inputs"]
    build_matches = [path for path in paths if matches_any(path, build_inputs)]
    non_doc = [
        path
        for path in paths
        if not matches_any(path, docs_patterns) or matches_any(path, build_inputs)
    ]
    if non_doc or build_matches:
        return {
            "classification": "code",
            "reason": "non_documentation_changes",
            "blocking_paths": sorted(non_doc),
            "build_input_paths": sorted(build_matches),
        }
    return {
        "classification": "docs_only",
        "reason": "all_changed_paths_are_documentation",
        "blocking_paths": [],
        "build_input_paths": [],
    }


def _task_record(
    task: dict[str, Any],
    *,
    applicable: bool,
    execute: bool,
    reason: str,
) -> dict[str, Any]:
    return {
        "id": task["id"],
        "name": task["name"],
        "workflow": task["workflow"],
        "job": task["job"],
        "group": task["group"],
        "blocking": task["blocking"],
        "report_only": not task["blocking"],
        "depends_on": list(task["depends_on"]),
        "applicable": applicable,
        "execute": execute,
        "skip_allowed": not execute,
        "reason": reason,
    }


def _build_tasks(
    policy: dict[str, Any],
    *,
    event_name: str,
    target_branch: str,
    classification: str,
    fallback: bool,
    paths: list[str],
    same_repo_pr: bool,
    include_macos: bool,
) -> dict[str, Any]:
    records: dict[str, Any] = {}
    tasks = policy["tasks"]
    for task_id, task in tasks.items():
        if event_name not in task["events"]:
            records[task_id] = _task_record(
                task,
                applicable=False,
                execute=False,
                reason="event_not_applicable",
            )
            continue
        if not _branch_allowed(task, event_name, target_branch):
            records[task_id] = _task_record(
                task,
                applicable=False,
                execute=False,
                reason="branch_not_applicable",
            )
            continue
        if task["same_repo_pr"] and event_name == "pull_request" and not same_repo_pr:
            records[task_id] = _task_record(
                task,
                applicable=False,
                execute=False,
                reason="fork_pull_request_not_applicable",
            )
            continue
        requires_input = task["requires_input"]
        if (
            requires_input == "include_macos"
            and event_name == "workflow_dispatch"
            and not include_macos
        ):
            records[task_id] = _task_record(
                task,
                applicable=True,
                execute=False,
                reason="input_include_macos_false",
            )
            continue
        if classification == "docs_only" and task["skip_on_docs"]:
            records[task_id] = _task_record(
                task,
                applicable=True,
                execute=False,
                reason="docs_only",
            )
            continue
        path_set = task["path_set"]
        if (
            path_set is not None
            and not fallback
            and event_name in task["path_set_events"]
        ):
            patterns = policy["path_sets"][path_set]
            if not any(matches_any(path, patterns) for path in paths):
                records[task_id] = _task_record(
                    task,
                    applicable=True,
                    execute=False,
                    reason="path_filter_no_match",
                )
                continue
            reason = "path_filter_match"
        elif fallback:
            reason = "fallback_full"
        elif classification == "full":
            reason = "full_event"
        else:
            reason = "code_change"
        records[task_id] = _task_record(
            task,
            applicable=True,
            execute=True,
            reason=reason,
        )

    changed = True
    while changed:
        changed = False
        for task_id, record in records.items():
            if not record["execute"]:
                continue
            for dependency in record["depends_on"]:
                dependency_record = records[dependency]
                if dependency_record["execute"]:
                    continue
                if not dependency_record["applicable"]:
                    raise PolicyError(
                        f"{task_id} is planned but dependency {dependency} is "
                        "not applicable for this event"
                    )
                dependency_record["execute"] = True
                dependency_record["skip_allowed"] = False
                dependency_record["reason"] = "required_by_dependent"
                changed = True
    return records


def build_plan(
    repo: Path,
    policy: dict[str, Any],
    policy_sha256: str,
    *,
    event_name: str,
    event_path: Path | None,
    event_sha: str,
    checked_out_sha: str,
    ref_argument: str = "",
    allow_fetch: bool = False,
    force_full: bool = False,
    trusted_sha_override: str | None = None,
) -> dict[str, Any]:
    payload: dict[str, Any] = {}
    if event_path is not None and event_path.exists():
        try:
            parsed = json.loads(event_path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError) as error:
            raise PolicyError(f"cannot parse event payload: {error}") from error
        if isinstance(parsed, dict):
            payload = parsed
    context = _event_context(event_name, payload, event_sha, ref_argument)
    if event_name == "merge_group" and trusted_sha_override:
        context["pinned_target"] = trusted_sha_override
    if force_full:
        comparison = {
            "paths": [],
            "submodule_changed": False,
            "fallback": True,
            "fallback_reason": "bootstrap_trusted_policy_unavailable",
            "merge_bases": [],
            "target_sha": context["base_sha"] or event_sha,
            "ranges": [],
        }
    else:
        comparison = _comparison_for_event(
            repo, policy, context, event_sha, allow_fetch
        )
    if comparison["submodule_changed"] and not comparison["fallback"]:
        comparison["fallback"] = True
        comparison["fallback_reason"] = "submodule_pointer_changed"
    classification = _classify(policy, comparison, event_name)
    if (
        not comparison["fallback"]
        and event_name not in {"workflow_dispatch", "schedule"}
        and not comparison["paths"]
    ):
        comparison["fallback"] = True
        comparison["fallback_reason"] = "empty_diff"
        classification = _classify(policy, comparison, event_name)
    include_macos = _parse_bool(
        context["inputs"].get("include_macos")
        if isinstance(context["inputs"], dict)
        else None,
        False,
    )
    tasks = _build_tasks(
        policy,
        event_name=event_name,
        target_branch=context["target_branch"],
        classification=classification["classification"],
        fallback=bool(comparison["fallback"]),
        paths=comparison["paths"],
        same_repo_pr=bool(context["same_repo_pr"]),
        include_macos=include_macos,
    )
    trusted_sha = ""
    if event_name == "merge_group":
        trusted_sha = comparison["target_sha"]
    elif event_name == "pull_request":
        trusted_sha = context["base_sha"]
    elif event_name == "push":
        trusted_sha = context["before"]
    else:
        trusted_sha = event_sha
    if not trusted_sha or ZERO_SHA_RE.fullmatch(trusted_sha):
        trusted_sha = event_sha
    if trusted_sha_override:
        trusted_sha = trusted_sha_override
    base_sha = context["base_sha"] or event_sha
    head_sha = context["head_sha"] or event_sha
    plan = {
        "schema_version": 1,
        "valid": True,
        "rule_version": policy["version"],
        "policy_sha256": policy_sha256,
        "event": event_name,
        "target_branch": context["target_branch"],
        "trusted_sha": trusted_sha,
        "target_sha": comparison["target_sha"] or base_sha,
        "base_sha": base_sha,
        "head_sha": head_sha,
        "pr_head_sha": context["pr_head_sha"],
        "checked_out_sha": checked_out_sha or event_sha,
        "verify_sha": event_sha,
        "merge_bases": comparison["merge_bases"],
        "compare_ranges": comparison["ranges"],
        "classification": classification["classification"],
        "classification_reason": classification["reason"],
        "blocking_paths": classification["blocking_paths"],
        "build_input_paths": classification["build_input_paths"],
        "fallback": bool(comparison["fallback"]),
        "fallback_reason": comparison["fallback_reason"],
        "submodule_changed": bool(comparison["submodule_changed"]),
        "changed_file_count": len(comparison["paths"]),
        "changed_paths": comparison["paths"],
        "tasks": tasks,
    }
    return plan


# --- Output helpers --------------------------------------------------------------


def render_plan_summary(plan: dict[str, Any]) -> str:
    lines = [
        "## Change Detection",
        "",
        "| Field | Value |",
        "| :--- | :--- |",
        f"| Event | `{plan['event']}` |",
        f"| Target branch | `{plan['target_branch']}` |",
        f"| Classification | `{plan['classification']}` |",
        f"| Reason | {plan['classification_reason']} |",
        f"| Fallback | `{str(plan['fallback']).lower()}`"
        + (f" ({plan['fallback_reason']})" if plan.get("fallback_reason") else "")
        + " |",
        f"| Trusted SHA | `{plan['trusted_sha']}` |",
        f"| Target SHA | `{plan['target_sha']}` |",
        f"| Base SHA | `{plan['base_sha']}` |",
        f"| Head SHA | `{plan['head_sha']}` |",
        f"| Verified SHA | `{plan['verify_sha']}` |",
        f"| Changed files | {plan['changed_file_count']} |",
        "",
        "### Execution Plan",
        "",
        "| Task | Workflow | Blocking | Planned | Reason |",
        "| :--- | :--- | :--- | :--- | :--- |",
    ]
    for task_id, task in plan["tasks"].items():
        planned = "run" if task["execute"] else "skip"
        blocking = "yes" if task["blocking"] else "no"
        lines.append(
            f"| `{task_id}` | `{task['workflow']}` | {blocking} | "
            f"{planned} | {task['reason']} |"
        )
    if plan["changed_paths"]:
        lines.extend(["", "### Changed Paths", ""])
        preview = plan["changed_paths"][:30]
        for path in preview:
            lines.append(f"- `{path}`")
        if len(plan["changed_paths"]) > len(preview):
            lines.append(f"- … and {len(plan['changed_paths']) - len(preview)} more")
    return "\n".join(lines) + "\n"


def write_outputs(plan: dict[str, Any], github_output: Path) -> None:
    lines = [
        f"plan_valid={'true' if plan['valid'] else 'false'}",
        f"docs_only={'true' if plan['classification'] == 'docs_only' else 'false'}",
        f"code={'false' if plan['classification'] == 'docs_only' else 'true'}",
        f"classification={plan['classification']}",
        f"fallback={'true' if plan['fallback'] else 'false'}",
        f"trusted_sha={plan['trusted_sha']}",
    ]
    groups = sorted(
        {task["group"] for task in plan["tasks"].values() if task.get("group")}
    )
    for group in groups:
        needed = any(
            task["execute"]
            for task in plan["tasks"].values()
            if task.get("group") == group
        )
        lines.append(f"{group}_needed={'true' if needed else 'false'}")
    for task_id, task in plan["tasks"].items():
        lines.append(f"run_{task_id}={'true' if task['execute'] else 'false'}")
    with github_output.open("a", encoding="utf-8") as handle:
        handle.write("\n".join(lines) + "\n")


def _write_plan_artifacts(
    plan: dict[str, Any],
    policy: dict[str, Any],
    plan_dir: Path,
    github_output: Path | None,
) -> None:
    plan_dir.mkdir(parents=True, exist_ok=True)
    (plan_dir / "plan.json").write_text(
        json.dumps(plan, indent=2, sort_keys=False) + "\n",
        encoding="utf-8",
    )
    policy_out = dict(policy)
    policy_out["sha256"] = plan.get("policy_sha256", "")
    (plan_dir / "policy.json").write_text(
        json.dumps(policy_out, indent=2, sort_keys=False) + "\n",
        encoding="utf-8",
    )
    summary = render_plan_summary(plan)
    (plan_dir / "summary.md").write_text(summary, encoding="utf-8")
    if github_output is not None:
        write_outputs(plan, github_output)
    sys.stdout.write(summary)


def _invalid_plan_artifact(
    policy: dict[str, Any] | None,
    plan_dir: Path,
    message: str,
) -> None:
    plan_dir.mkdir(parents=True, exist_ok=True)
    plan = {
        "schema_version": 1,
        "valid": False,
        "error": message,
        "tasks": {},
    }
    (plan_dir / "plan.json").write_text(
        json.dumps(plan, indent=2) + "\n", encoding="utf-8"
    )
    if policy is not None:
        (plan_dir / "policy.json").write_text(
            json.dumps(policy, indent=2) + "\n", encoding="utf-8"
        )


def run_plan_command(args: argparse.Namespace) -> int:
    repo = Path(args.repo).resolve()
    policy_path = Path(args.policy)
    plan_dir = Path(args.plan_dir)
    try:
        policy, policy_sha = load_policy_file(policy_path)
    except PolicyError as error:
        _invalid_plan_artifact(None, plan_dir, str(error))
        print(f"change_plan: {error}", file=sys.stderr)
        return 2
    try:
        plan = build_plan(
            repo,
            policy,
            policy_sha,
            event_name=args.event,
            event_path=Path(args.event_path) if args.event_path else None,
            event_sha=args.event_sha,
            checked_out_sha=args.checked_out_sha or args.event_sha,
            ref_argument=args.ref,
            allow_fetch=bool(args.allow_fetch),
            force_full=bool(args.force_full),
            trusted_sha_override=args.trusted_sha,
        )
    except (PolicyError, GitError) as error:
        _invalid_plan_artifact(policy, plan_dir, str(error))
        print(f"change_plan: {error}", file=sys.stderr)
        return 2
    github_output = Path(args.github_output) if args.github_output else None
    _write_plan_artifacts(plan, policy, plan_dir, github_output)
    return 0


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description=__doc__)
    subparsers = parser.add_subparsers(dest="command", required=True)
    plan_parser = subparsers.add_parser("plan", help="Build a CI plan.")
    plan_parser.add_argument("--repo", required=True)
    plan_parser.add_argument("--policy", required=True)
    plan_parser.add_argument(
        "--event",
        required=True,
        choices=[
            "pull_request",
            "merge_group",
            "push",
            "workflow_dispatch",
            "schedule",
        ],
    )
    plan_parser.add_argument("--event-path")
    plan_parser.add_argument("--event-sha", required=True)
    plan_parser.add_argument("--checked-out-sha")
    plan_parser.add_argument("--ref", default="")
    plan_parser.add_argument("--plan-dir", required=True)
    plan_parser.add_argument("--github-output")
    plan_parser.add_argument(
        "--allow-fetch",
        action="store_true",
        help="Fetch missing commits/history from origin when needed.",
    )
    plan_parser.add_argument(
        "--force-full",
        action="store_true",
        help=(
            "Bootstrap only: force every applicable task to run when the "
            "trusted revision has no policy yet."
        ),
    )
    plan_parser.add_argument(
        "--trusted-sha",
        help="Override the trusted revision recorded in the plan.",
    )
    plan_parser.set_defaults(handler=run_plan_command)
    return parser


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    return int(args.handler(args))


if __name__ == "__main__":
    sys.exit(main())
