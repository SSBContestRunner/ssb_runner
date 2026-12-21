#!/usr/bin/env python3
"""Enforce the unified CI execution plan and write the merge verdict.

CI Gate never infers a pass from a subset of successful jobs. It compares the
trusted task list from the policy snapshot with the plan, validates the bound
SHA and event, and checks every managed task result, including required tasks
that failed, were cancelled, were unexpectedly skipped or never reported.
"""

from __future__ import annotations

import argparse
import json
import os
import sys
from pathlib import Path
from typing import Any

VALID_RESULTS = {"success", "failure", "cancelled", "skipped"}
# GitHub Actions reports "abandoned" for a reusable-workflow caller job or a
# child job that fails to acquire a hosted runner and produces no logs/outputs.
VALID_GROUP_RESULTS = VALID_RESULTS | {"abandoned"}
VALID_TASK_RESULTS = VALID_RESULTS | {"abandoned"}
NON_SUCCESS_RESULTS = frozenset({"failure", "cancelled", "abandoned"})
# Only macOS jobs with an explicit in-run fallback retry may explain an
# abandoned group invocation via a fallback manifest.
RETRYABLE_TASKS = frozenset({"compile_macos", "validate_packaging_macos"})


def normalize_result(value: Any) -> str:
    """Map an untrusted status to a fixed literal before writing a report.

    Result strings come from workflow contexts and JSON manifests. CI Gate only
    ever needs the finite ruled vocabulary in summaries and blockers; keeping
    the raw value out of rendered reports avoids treating arbitrary context
    data as report content.
    """
    if isinstance(value, str):
        if value == "success":
            return "success"
        if value == "failure":
            return "failure"
        if value == "cancelled":
            return "cancelled"
        if value == "skipped":
            return "skipped"
        if value == "abandoned":
            return "abandoned"
        if not value.strip():
            return "missing"
    return "invalid"


ALLOWED_CLASSIFICATIONS = {"docs_only", "code", "full"}


def _load_json(path: Path) -> tuple[Any | None, str | None]:
    try:
        return json.loads(path.read_text(encoding="utf-8")), None
    except OSError as error:
        return None, f"cannot read {path}: {error}"
    except json.JSONDecodeError as error:
        return None, f"cannot parse {path}: {error}"


def _env_value(name: str) -> str:
    return os.environ.get(name, "").strip()


def _as_dict(value: Any) -> dict[str, Any] | None:
    return value if isinstance(value, dict) else None


def _policy_tasks(policy: Any) -> dict[str, Any] | None:
    root = _as_dict(policy)
    if root is None:
        return None
    tasks = root.get("tasks")
    return _as_dict(tasks)


def _plan_tasks(plan: Any) -> dict[str, Any] | None:
    root = _as_dict(plan)
    if root is None:
        return None
    tasks = root.get("tasks")
    return _as_dict(tasks)


def _validate_plan(
    plan: dict[str, Any] | None,
    policy: dict[str, Any] | None,
    expected_event: str,
    expected_sha: str,
    detection_result: str,
) -> list[str]:
    blockers: list[str] = []
    if detection_result != "success":
        blockers.append(
            f"Change Detection did not succeed (result={detection_result or 'missing'})"
        )
    if plan is None:
        blockers.append("execution plan is missing or unreadable")
        return blockers
    if not plan.get("valid", False):
        detail = plan.get("error") or "plan marked invalid"
        blockers.append(f"execution plan is not valid: {detail}")
        return blockers
    if plan.get("schema_version") != 1:
        blockers.append(
            f"unsupported plan schema version {plan.get('schema_version')!r}"
        )
    if plan.get("event") != expected_event:
        blockers.append(
            f"plan event {plan.get('event')!r} does not match {expected_event!r}"
        )
    verify_sha = str(plan.get("verify_sha") or "")
    checked_out_sha = str(plan.get("checked_out_sha") or "")
    if verify_sha != expected_sha:
        blockers.append(
            f"plan verify_sha {verify_sha!r} does not match expected {expected_sha!r}"
        )
    if checked_out_sha != expected_sha:
        blockers.append(
            "plan checked_out_sha "
            f"{checked_out_sha!r} does not match expected {expected_sha!r}"
        )
    if expected_event == "merge_group":
        head_sha = str(plan.get("head_sha") or "")
        if head_sha != expected_sha:
            blockers.append(
                f"merge_group candidate head_sha {head_sha!r} does not match "
                f"verified SHA {expected_sha!r}"
            )
    if expected_event == "push":
        head_sha = str(plan.get("head_sha") or "")
        if head_sha != expected_sha:
            blockers.append(
                f"push after SHA {head_sha!r} does not match verified SHA "
                f"{expected_sha!r}"
            )
    if policy is None:
        blockers.append("trusted policy snapshot is missing or unreadable")
        return blockers
    if not str(plan.get("trusted_sha") or ""):
        blockers.append("plan does not record a trusted policy revision")
    policy_sha = str(policy.get("sha256") or "")
    plan_policy_sha = str(plan.get("policy_sha256") or "")
    if not policy_sha or not plan_policy_sha:
        blockers.append("plan or policy snapshot is missing policy_sha256")
    elif policy_sha != plan_policy_sha:
        blockers.append("plan policy_sha256 does not match the trusted policy")
    if plan.get("rule_version") != policy.get("version"):
        blockers.append(
            f"plan rule_version {plan.get('rule_version')!r} does not match "
            f"policy version {policy.get('version')!r}"
        )
    classification = plan.get("classification")
    if classification not in ALLOWED_CLASSIFICATIONS:
        blockers.append(f"plan classification {classification!r} is not recognized")
    reason = plan.get("classification_reason")
    if not isinstance(reason, str) or not reason.strip():
        blockers.append("plan has no classification reason")
    if not isinstance(plan.get("fallback"), bool):
        blockers.append("plan fallback flag is not a boolean")
    fallback_reason = plan.get("fallback_reason")
    if fallback_reason is not None and not isinstance(fallback_reason, str):
        blockers.append("plan fallback_reason is not a string")

    policy_tasks = _policy_tasks(policy)
    plan_tasks = _plan_tasks(plan)
    if policy_tasks is None or not policy_tasks:
        blockers.append("trusted policy has no task list")
        return blockers
    if plan_tasks is None:
        blockers.append("plan has no task list")
        return blockers
    missing = sorted(set(policy_tasks) - set(plan_tasks))
    extra = sorted(set(plan_tasks) - set(policy_tasks))
    if missing:
        blockers.append("plan is missing trusted tasks: " + ", ".join(missing))
    if extra:
        blockers.append("plan contains unregistered tasks: " + ", ".join(extra))

    for task_id, policy_task in policy_tasks.items():
        plan_task = plan_tasks.get(task_id)
        if not isinstance(policy_task, dict) or not isinstance(plan_task, dict):
            blockers.append(f"task {task_id!r} metadata is malformed")
            continue
        for field in ("name", "workflow", "job", "group", "blocking"):
            if plan_task.get(field) != policy_task.get(field):
                blockers.append(
                    f"task {task_id!r} field {field!r} diverges from the trusted policy"
                )
        if plan_task.get("depends_on") != policy_task.get("depends_on", []):
            blockers.append(
                f"task {task_id!r} depends_on diverges from the trusted policy"
            )
        if not isinstance(plan_task.get("execute"), bool):
            blockers.append(f"task {task_id!r} execute flag is not a boolean")
        if not isinstance(plan_task.get("applicable"), bool):
            blockers.append(f"task {task_id!r} applicable flag is not a boolean")
        if plan_task.get("execute") is True and (plan_task.get("applicable") is False):
            blockers.append(
                f"task {task_id!r} is planned to run but marked not applicable"
            )
        if not isinstance(plan_task.get("skip_allowed"), bool):
            blockers.append(f"task {task_id!r} skip_allowed flag is not a boolean")
        if (
            not isinstance(plan_task.get("reason"), str)
            or not plan_task.get("reason", "").strip()
        ):
            blockers.append(f"task {task_id!r} has no plan reason")

    if classification == "docs_only":
        executing = [
            task_id
            for task_id, task in plan_tasks.items()
            if isinstance(task, dict) and task.get("execute") is True
        ]
        if executing:
            blockers.append(
                "docs_only plan still executes tasks: " + ", ".join(executing)
            )
    if plan.get("fallback") is True:
        not_full = []
        for task_id, task in plan_tasks.items():
            if not isinstance(task, dict):
                continue
            if (
                task.get("applicable") is True
                and task.get("execute") is not True
                and task.get("reason") != "input_include_macos_false"
            ):
                not_full.append(task_id)
        if not_full:
            blockers.append(
                "conservative fallback plan skipped applicable tasks: "
                + ", ".join(sorted(not_full))
            )

    for task_id, task in plan_tasks.items():
        if not isinstance(task, dict) or task.get("execute") is not True:
            continue
        for dependency in task.get("depends_on", []):
            dependency_task = plan_tasks.get(dependency)
            if (
                not isinstance(dependency_task, dict)
                or dependency_task.get("execute") is not True
            ):
                blockers.append(
                    f"task {task_id!r} is planned without dependency {dependency!r}"
                )
    return blockers


def _load_group_fallback_manifest(
    group: str,
) -> tuple[dict[str, Any] | None, list[str], str | None]:
    base_dir = _env_value("CI_GROUP_RESULTS_DIR")
    if not base_dir:
        return None, [], None
    path = Path(base_dir) / group / "results.json"
    if not path.is_file():
        return None, [], None
    data, error = _load_json(path)
    if error is not None or not isinstance(data, dict):
        return None, [], "invalid fallback manifest"
    tasks = data.get("tasks")
    if not isinstance(tasks, dict):
        return None, [], "invalid fallback manifest"
    raw_recovered = data.get("recovered", [])
    if not isinstance(raw_recovered, list) or not all(
        isinstance(item, str) for item in raw_recovered
    ):
        return None, [], "invalid fallback manifest"
    return tasks, list(raw_recovered), None


def _resolve_group_fallback(
    group: str,
    group_task_ids: list[str],
    manifest: dict[str, Any] | None,
    blockers: list[str],
) -> tuple[dict[str, Any] | None, set[str]]:
    fallback_tasks, recovered, fallback_error = _load_group_fallback_manifest(group)
    if fallback_error is not None:
        blockers.append(f"group {group!r} fallback task manifest is invalid")
        return manifest, set()
    if fallback_tasks is None:
        return manifest, set()
    invalid_recovered = [
        task_id
        for task_id in recovered
        if task_id not in group_task_ids or task_id not in RETRYABLE_TASKS
    ]
    if invalid_recovered:
        blockers.append(
            f"group {group!r} fallback manifest listed non-retryable task(s): "
            + ", ".join(sorted(invalid_recovered))
        )
        return (manifest if manifest is not None else fallback_tasks), set()
    if manifest is not None and manifest != fallback_tasks:
        blockers.append(
            f"group {group!r} fallback task manifest disagrees with workflow outputs"
        )
        return manifest, set()
    resolved_manifest = manifest if manifest is not None else fallback_tasks
    return resolved_manifest, set(recovered)


def _check_group_invocation_consistency(
    group: str,
    invocation: str,
    actual: dict[str, str],
    recovered_tasks: set[str],
    blockers: list[str],
) -> None:
    statuses = set(actual.values())
    if invocation == "success" and statuses & NON_SUCCESS_RESULTS:
        blockers.append(
            f"group {group!r} reported success but its manifest contains "
            "failed or cancelled tasks"
        )
    if invocation == "failure" and "failure" not in statuses:
        blockers.append(
            f"group {group!r} reported failure but its manifest contains no failed task"
        )
    if invocation in {"abandoned", "cancelled"}:
        explained_by_retry = bool(recovered_tasks) and all(
            actual.get(task_id) == "success" for task_id in recovered_tasks
        )
        if not explained_by_retry and not statuses & NON_SUCCESS_RESULTS:
            blockers.append(
                f"group {group!r} reported {invocation} but its manifest contains "
                "no failed or cancelled task"
            )


def _group_results(
    group: str,
    group_task_ids: list[str],
    plan_tasks: dict[str, Any],
    blockers: list[str],
) -> dict[str, str]:
    invocation = normalize_result(_env_value(f"GROUP_RESULT_{group.upper()}"))
    manifest_raw = _env_value(f"GROUP_TASKS_{group.upper()}")
    actual: dict[str, str] = {}
    recovered_tasks: set[str] = set()
    if not invocation:
        blockers.append(f"missing invocation result for group {group!r}")
        return actual
    if invocation not in VALID_GROUP_RESULTS:
        blockers.append(f"group {group!r} has unknown invocation result {invocation!r}")
        return actual
    all_planned_skip = all(
        isinstance(plan_tasks.get(task_id), dict)
        and plan_tasks[task_id].get("execute") is False
        for task_id in group_task_ids
    )
    if invocation == "skipped":
        if not all_planned_skip:
            blockers.append(
                f"group {group!r} was skipped although its plan requires execution"
            )
        for task_id in group_task_ids:
            actual[task_id] = "skipped"
        return actual

    manifest: dict[str, Any] | None = None
    if manifest_raw:
        try:
            parsed = json.loads(manifest_raw)
        except json.JSONDecodeError:
            blockers.append(f"group {group!r} returned an invalid task manifest")
        else:
            manifest = parsed if isinstance(parsed, dict) else None
            if manifest is None:
                blockers.append(f"group {group!r} returned a non-object task manifest")
    if invocation in {"abandoned", "cancelled"}:
        manifest, recovered_tasks = _resolve_group_fallback(
            group, group_task_ids, manifest, blockers
        )
    if manifest is None:
        if invocation in {"cancelled", "abandoned"}:
            blockers.append(f"group {group!r} invocation was {invocation}")
            for task_id in group_task_ids:
                plan_task = plan_tasks.get(task_id)
                planned_execute = (
                    isinstance(plan_task, dict) and plan_task.get("execute") is True
                )
                actual[task_id] = "cancelled" if planned_execute else "skipped"
            return actual
        blockers.append(f"group {group!r} did not return its task result manifest")
        return actual

    missing = [task_id for task_id in group_task_ids if task_id not in manifest]
    if missing:
        blockers.append(
            f"group {group!r} manifest is missing tasks: " + ", ".join(missing)
        )
    extra = sorted(set(manifest) - set(group_task_ids))
    if extra:
        blockers.append(
            f"group {group!r} manifest contains {len(extra)} unknown task(s)"
        )
    for task_id in group_task_ids:
        if task_id not in manifest:
            continue
        value = manifest[task_id]
        if not isinstance(value, str) or value not in VALID_TASK_RESULTS:
            blockers.append(
                f"group {group!r} reported an invalid result for {task_id!r}"
            )
            continue
        actual[task_id] = normalize_result(value)
    _check_group_invocation_consistency(
        group, invocation, actual, recovered_tasks, blockers
    )
    return actual


def evaluate_gate(
    *,
    plan: dict[str, Any] | None,
    policy: dict[str, Any] | None,
    event: str,
    expected_sha: str,
    detection_result: str,
) -> dict[str, Any]:
    blockers = _validate_plan(plan, policy, event, expected_sha, detection_result)
    policy_tasks = _policy_tasks(policy)
    plan_tasks = _plan_tasks(plan)
    actual_results: dict[str, str] = {}
    task_rows: list[dict[str, Any]] = []
    report_only_failures: list[str] = []

    if policy_tasks is None or plan_tasks is None:
        return {
            "result": "blocked",
            "blockers": blockers,
            "rows": task_rows,
            "report_only_failures": report_only_failures,
        }

    grouped: dict[str, list[str]] = {}
    for task_id, policy_task in policy_tasks.items():
        if isinstance(policy_task, dict) and policy_task.get("group"):
            grouped.setdefault(str(policy_task["group"]), []).append(task_id)
    for group, task_ids in grouped.items():
        actual_results.update(_group_results(group, task_ids, plan_tasks, blockers))

    for task_id, policy_task in policy_tasks.items():
        if not isinstance(policy_task, dict):
            continue
        if task_id in actual_results:
            continue
        if policy_task.get("group"):
            continue
        env_name = f"RESULT_{task_id.upper()}"
        value = _env_value(env_name)
        if not value:
            blockers.append(f"missing result for task {task_id!r}")
            actual_results[task_id] = "missing"
        elif value not in VALID_RESULTS:
            blockers.append(f"task {task_id!r} reported invalid result {value!r}")
            actual_results[task_id] = "missing"
        else:
            actual_results[task_id] = value

    for task_id, policy_task in policy_tasks.items():
        if not isinstance(policy_task, dict):
            continue
        plan_task = plan_tasks.get(task_id)
        if not isinstance(plan_task, dict):
            continue
        planned_execute = plan_task.get("execute") is True
        blocking = bool(policy_task.get("blocking", True))
        actual = actual_results.get(task_id, "missing")
        verdict = "pass"
        detail = str(plan_task.get("reason") or "")
        if actual == "missing":
            verdict = "blocked"
        elif planned_execute:
            if actual == "success":
                verdict = "pass"
            elif actual == "skipped":
                verdict = "blocked" if blocking else "reported"
                if blocking:
                    blockers.append(
                        f"required task {policy_task.get('name', task_id)!r} "
                        f"({task_id}) was skipped"
                    )
            elif actual in NON_SUCCESS_RESULTS:
                if blocking:
                    verdict = "blocked"
                    blockers.append(
                        f"required task {policy_task.get('name', task_id)!r} "
                        f"({task_id}) {actual}"
                    )
                else:
                    verdict = "reported"
                    report_only_failures.append(
                        f"{policy_task.get('name', task_id)} ({task_id}) "
                        f"{actual} (report-only)"
                    )
            else:
                verdict = "blocked"
        else:
            if actual == "skipped":
                verdict = "pass"
            else:
                verdict = "blocked"
                blockers.append(
                    f"task {policy_task.get('name', task_id)!r} ({task_id}) "
                    "was planned to skip but reported "
                    f"{actual!r}"
                )
        task_rows.append(
            {
                "id": task_id,
                "name": policy_task.get("name", task_id),
                "workflow": policy_task.get("workflow", ""),
                "blocking": blocking,
                "planned": "run" if planned_execute else "skip",
                "actual": actual,
                "verdict": verdict,
                "reason": detail,
            }
        )

    deduped: list[str] = []
    for blocker in blockers:
        if blocker not in deduped:
            deduped.append(blocker)
    return {
        "result": "pass" if not deduped else "blocked",
        "blockers": deduped,
        "rows": task_rows,
        "report_only_failures": report_only_failures,
    }


def render_gate_summary(
    *,
    plan: dict[str, Any] | None,
    event: str,
    expected_sha: str,
    detection_result: str,
    evaluation: dict[str, Any],
) -> str:
    passed = evaluation["result"] == "pass"
    lines = [
        "## CI Gate",
        "",
        f"**Result:** {'PASS' if passed else 'BLOCKED'}",
        "",
        "| Field | Value |",
        "| :--- | :--- |",
        f"| Event | `{event}` |",
        f"| Verified SHA | `{expected_sha}` |",
        f"| Change Detection | `{detection_result or 'missing'}` |",
    ]
    if plan is not None:
        lines.extend(
            [
                f"| Target branch | `{plan.get('target_branch', '')}` |",
                f"| Classification | `{plan.get('classification', '')}` |",
                f"| Reason | {plan.get('classification_reason', '')} |",
                f"| Fallback | `{str(plan.get('fallback', '')).lower()}`"
                + (
                    f" ({plan.get('fallback_reason')})"
                    if plan.get("fallback_reason")
                    else ""
                )
                + " |",
                f"| Trusted SHA | `{plan.get('trusted_sha', '')}` |",
                f"| Target SHA | `{plan.get('target_sha', '')}` |",
                f"| Base SHA | `{plan.get('base_sha', '')}` |",
                f"| Head SHA | `{plan.get('head_sha', '')}` |",
                f"| PR head SHA | `{plan.get('pr_head_sha') or ''}` |",
                f"| Checked out SHA | `{plan.get('checked_out_sha', '')}` |",
                f"| Changed files | {plan.get('changed_file_count', 0)} |",
            ]
        )
    lines.extend(
        [
            "",
            "### Plan and Actual Results",
            "",
            "| Task | Name | Blocking | Planned | Actual | Verdict | Reason |",
            "| :--- | :--- | :--- | :--- | :--- | :--- | :--- |",
        ]
    )
    for row in evaluation["rows"]:
        lines.append(
            f"| `{row['id']}` | {row['name']} | "
            f"{'yes' if row['blocking'] else 'no'} | {row['planned']} | "
            f"{row['actual']} | {row['verdict']} | {row['reason']} |"
        )
    if evaluation["report_only_failures"]:
        lines.extend(
            [
                "",
                "### Report-only Findings",
                "",
                "These tasks do not change the merge requirement, but are "
                "reported separately:",
                "",
            ]
        )
        for item in evaluation["report_only_failures"]:
            lines.append(f"- {item}")
    lines.extend(["", "### Blocking Reasons", ""])
    if evaluation["blockers"]:
        for blocker in evaluation["blockers"]:
            lines.append(f"- {blocker}")
    else:
        lines.append("All required tasks matched the execution plan.")
    return "\n".join(lines) + "\n"


def run_gate_command(args: argparse.Namespace) -> int:
    plan, plan_error = _load_json(Path(args.plan))
    policy, policy_error = _load_json(Path(args.policy))
    plan_dict = plan if isinstance(plan, dict) else None
    policy_dict = policy if isinstance(policy, dict) else None
    evaluation = evaluate_gate(
        plan=plan_dict,
        policy=policy_dict,
        event=args.event,
        expected_sha=args.expected_sha,
        detection_result=normalize_result(args.detection_result),
    )
    if plan_error:
        evaluation["blockers"].append(plan_error)
    if policy_error:
        evaluation["blockers"].append(policy_error)
    if evaluation["blockers"]:
        evaluation["result"] = "blocked"
    summary = render_gate_summary(
        plan=plan_dict,
        event=args.event,
        expected_sha=args.expected_sha,
        detection_result=normalize_result(args.detection_result),
        evaluation=evaluation,
    )
    if args.summary_file:
        summary_path = Path(args.summary_file)
        summary_path.parent.mkdir(parents=True, exist_ok=True)
        summary_path.write_text(summary, encoding="utf-8")
    if args.result_file:
        result_path = Path(args.result_file)
        result_path.parent.mkdir(parents=True, exist_ok=True)
        result_path.write_text(
            json.dumps(evaluation, indent=2) + "\n", encoding="utf-8"
        )
    step_summary = os.environ.get("GITHUB_STEP_SUMMARY", "")
    if step_summary:
        with open(step_summary, "a", encoding="utf-8") as handle:
            handle.write("\n" + summary)
    sys.stdout.write(summary)
    if evaluation["result"] != "pass":
        print("CI Gate blocked the merge.", file=sys.stderr)
        return 1
    return 0


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description=__doc__)
    subparsers = parser.add_subparsers(dest="command", required=True)
    gate = subparsers.add_parser("gate", help="Evaluate CI task results.")
    gate.add_argument("--plan", required=True)
    gate.add_argument("--policy", required=True)
    gate.add_argument("--event", required=True)
    gate.add_argument("--expected-sha", required=True)
    gate.add_argument("--detection-result", required=True)
    gate.add_argument("--summary-file")
    gate.add_argument("--result-file")
    gate.set_defaults(handler=run_gate_command)
    return parser


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    return int(args.handler(args))


if __name__ == "__main__":
    sys.exit(main())
