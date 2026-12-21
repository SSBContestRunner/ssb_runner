"""Regression tests for the CI Gate verdict logic."""

from __future__ import annotations

import contextlib
import io
import json
import os
import tempfile
import unittest
from pathlib import Path
from typing import Any
from unittest import mock

import change_plan
import ci_gate

REPO_ROOT = Path(__file__).resolve().parents[2]
POLICY_PATH = REPO_ROOT / ".github/ci/change-filters.yml"
EXPECTED_SHA = "1" * 40
POLICY_SHA = "2" * 64
_DEFAULT_POLICY = object()


class GateTest(unittest.TestCase):
    def setUp(self) -> None:
        self.policy, _raw_sha = change_plan.load_policy_file(POLICY_PATH)
        self.policy = dict(self.policy)
        self.policy["sha256"] = POLICY_SHA

    def make_plan(
        self,
        execute: set[str] | None = None,
        *,
        classification: str = "code",
        fallback: bool = False,
        fallback_reason: str | None = None,
        event: str = "pull_request",
        sha: str = EXPECTED_SHA,
        with_dependencies: bool = True,
        task_overrides: dict[str, dict[str, Any]] | None = None,
    ) -> dict[str, Any]:
        tasks: dict[str, Any] = {}
        selected = set(execute or set())
        if with_dependencies:
            changed = True
            while changed:
                changed = False
                for task_id in list(selected):
                    for dependency in self.policy["tasks"][task_id]["depends_on"]:
                        if dependency not in selected:
                            selected.add(dependency)
                            changed = True
        for task_id, task in self.policy["tasks"].items():
            runs = task_id in selected
            record: dict[str, Any] = {
                "id": task_id,
                "name": task["name"],
                "workflow": task["workflow"],
                "job": task["job"],
                "group": task["group"],
                "blocking": task["blocking"],
                "report_only": not task["blocking"],
                "depends_on": list(task["depends_on"]),
                "applicable": True,
                "execute": runs,
                "skip_allowed": not runs,
                "reason": "code_change"
                if runs
                else "docs_only"
                if classification == "docs_only"
                else "planned_skip",
            }
            if task_overrides and task_id in task_overrides:
                record.update(task_overrides[task_id])
            tasks[task_id] = record
        return {
            "schema_version": 1,
            "valid": True,
            "rule_version": self.policy["version"],
            "policy_sha256": POLICY_SHA,
            "event": event,
            "target_branch": "main",
            "trusted_sha": "3" * 40,
            "target_sha": "4" * 40,
            "base_sha": "5" * 40,
            "head_sha": sha,
            "pr_head_sha": "6" * 40,
            "checked_out_sha": sha,
            "verify_sha": sha,
            "merge_bases": [],
            "compare_ranges": [],
            "classification": classification,
            "classification_reason": "test plan",
            "blocking_paths": [],
            "build_input_paths": [],
            "fallback": fallback,
            "fallback_reason": fallback_reason,
            "submodule_changed": False,
            "changed_file_count": 0,
            "changed_paths": [],
            "tasks": tasks,
        }

    def make_env(
        self,
        plan: dict[str, Any],
        actual: dict[str, str | None] | None = None,
        *,
        group_result: str | None = None,
        group_tasks: dict[str, str] | None = None,
    ) -> dict[str, str]:
        overrides = actual or {}
        env: dict[str, str] = {}
        grouped: dict[str, dict[str, dict[str, Any]]] = {}
        for task_id, task in plan["tasks"].items():
            group = task.get("group")
            if group:
                grouped.setdefault(group, {})[task_id] = task
                continue
            if task_id in overrides:
                value = overrides[task_id]
                if value is not None:
                    env[f"RESULT_{task_id.upper()}"] = value
                continue
            env[f"RESULT_{task_id.upper()}"] = (
                "success" if task.get("execute") else "skipped"
            )
        for group_name, group_plan in grouped.items():
            group_actual: dict[str, str] = {}
            for task_id, task in group_plan.items():
                if (
                    group_name == "packaging"
                    and group_tasks is not None
                    and task_id in group_tasks
                ):
                    group_actual[task_id] = group_tasks[task_id]
                    continue
                if task_id in overrides:
                    value = overrides[task_id]
                    if value is not None:
                        group_actual[task_id] = value
                    continue
                group_actual[task_id] = "success" if task.get("execute") else "skipped"
            all_planned_skip = all(
                task.get("execute") is False for task in group_plan.values()
            )
            executed_any = any(value != "skipped" for value in group_actual.values())
            if all_planned_skip and not executed_any:
                env[f"GROUP_RESULT_{group_name.upper()}"] = "skipped"
                continue
            invocation = (
                group_result
                if (group_name == "packaging" and group_result is not None)
                else None
            )
            if invocation is None:
                if any(value == "failure" for value in group_actual.values()):
                    invocation = "failure"
                elif any(value == "cancelled" for value in group_actual.values()):
                    invocation = "cancelled"
                else:
                    invocation = "success"
            env[f"GROUP_RESULT_{group_name.upper()}"] = invocation
            if group_actual:
                env[f"GROUP_TASKS_{group_name.upper()}"] = json.dumps(
                    group_actual, separators=(",", ":")
                )
        return env

    def evaluate(
        self,
        plan: dict[str, Any] | None,
        *,
        env: dict[str, str] | None = None,
        policy: object = _DEFAULT_POLICY,
        event: str = "pull_request",
        expected_sha: str = EXPECTED_SHA,
        detection_result: str = "success",
    ) -> dict[str, Any]:
        if env is None and plan is not None:
            env = self.make_env(plan)
        selected_policy = self.policy if policy is _DEFAULT_POLICY else policy
        with mock.patch.dict(os.environ, env or {}, clear=True):
            return ci_gate.evaluate_gate(
                plan=plan,
                policy=selected_policy,  # type: ignore[arg-type]
                event=event,
                expected_sha=expected_sha,
                detection_result=detection_result,
            )

    def test_docs_only_plan_with_all_skipped_results_passes(self) -> None:
        plan = self.make_plan(set(), classification="docs_only")
        evaluation = self.evaluate(plan)
        self.assertEqual(evaluation["result"], "pass", evaluation["blockers"])
        self.assertEqual(evaluation["blockers"], [])
        self.assertEqual({row["actual"] for row in evaluation["rows"]}, {"skipped"})

    def test_required_failure_cancelled_skipped_or_missing_blocks(self) -> None:
        for value in ("failure", "cancelled", "skipped", None, "bogus"):
            with self.subTest(result=value):
                plan = self.make_plan({"static_analysis"})
                env = self.make_env(plan, {"static_analysis": value})
                evaluation = self.evaluate(plan, env=env)
                self.assertEqual(evaluation["result"], "blocked")
                self.assertTrue(
                    any("static_analysis" in item for item in evaluation["blockers"]),
                    evaluation["blockers"],
                )

    def test_code_plan_with_all_required_success_passes(self) -> None:
        plan = self.make_plan(
            {
                "static_analysis",
                "test_and_coverage",
                "web_build",
                "compile_windows",
                "compile_linux",
                "compile_macos",
                "packaging_contract",
                "validate_packaging_windows",
                "validate_packaging_linux",
                "validate_packaging_macos",
            }
        )
        plan["tasks"]["code_quality"]["execute"] = False
        evaluation = self.evaluate(plan)
        self.assertEqual(evaluation["result"], "pass", evaluation["blockers"])

    def test_explicitly_allowed_task_skip_passes(self) -> None:
        plan = self.make_plan(
            {"static_analysis", "test_and_coverage"},
            task_overrides={
                "compile_macos": {
                    "applicable": True,
                    "execute": False,
                    "skip_allowed": True,
                    "reason": "path_filter_no_match",
                },
                "validate_packaging_macos": {
                    "applicable": True,
                    "execute": False,
                    "skip_allowed": True,
                    "reason": "path_filter_no_match",
                },
            },
        )
        evaluation = self.evaluate(plan)
        self.assertEqual(evaluation["result"], "pass", evaluation["blockers"])

    def test_planned_skip_that_executes_blocks_for_any_task(self) -> None:
        for task_id in ("static_analysis", "code_quality"):
            for result in ("success", "failure"):
                with self.subTest(task=task_id, result=result):
                    plan = self.make_plan(set())
                    env = self.make_env(plan, {task_id: result})
                    evaluation = self.evaluate(plan, env=env)
                    self.assertEqual(evaluation["result"], "blocked")
                    self.assertTrue(
                        any(
                            task_id in item and "planned to skip" in item
                            for item in evaluation["blockers"]
                        ),
                        evaluation["blockers"],
                    )

    def test_report_only_failure_or_cancel_does_not_block(self) -> None:
        for result in ("failure", "cancelled"):
            with self.subTest(result=result):
                plan = self.make_plan(
                    {"static_analysis", "test_and_coverage", "code_quality"}
                )
                env = self.make_env(plan, {"code_quality": result})
                evaluation = self.evaluate(plan, env=env)
                self.assertEqual(evaluation["result"], "pass", evaluation["blockers"])
                self.assertTrue(
                    any(
                        "code_quality" in item
                        for item in evaluation["report_only_failures"]
                    )
                )
                row = next(
                    row for row in evaluation["rows"] if row["id"] == "code_quality"
                )
                self.assertEqual(row["verdict"], "reported")

    def test_detection_failure_blocks_even_with_skipped_tasks(self) -> None:
        plan = self.make_plan(set(), classification="docs_only")
        evaluation = self.evaluate(plan, detection_result="failure")
        self.assertEqual(evaluation["result"], "blocked")
        self.assertTrue(
            any("Change Detection" in item for item in evaluation["blockers"])
        )
        evaluation = self.evaluate(plan, detection_result="cancelled")
        self.assertEqual(evaluation["result"], "blocked")

    def test_missing_invalid_or_mismatched_plan_blocks(self) -> None:
        valid = self.make_plan(set(), classification="docs_only")
        self.assertEqual(
            self.evaluate(None)["result"],
            "blocked",
        )
        invalid = dict(valid, valid=False, error="bad policy")
        self.assertEqual(self.evaluate(invalid)["result"], "blocked")
        self.assertEqual(
            self.evaluate(valid, policy=None)["result"],
            "blocked",
        )
        mismatch_sha = dict(valid, verify_sha="f" * 40)
        evaluation = self.evaluate(
            mismatch_sha,
            env=self.make_env(valid),
        )
        self.assertEqual(evaluation["result"], "blocked")
        self.assertTrue(any("verify_sha" in item for item in evaluation["blockers"]))
        mismatch_checkout = dict(valid, checked_out_sha="f" * 40)
        self.assertEqual(
            self.evaluate(mismatch_checkout, env=self.make_env(valid))["result"],
            "blocked",
        )
        wrong_event = self.evaluate(
            valid, env=self.make_env(valid), event="merge_group"
        )
        self.assertEqual(wrong_event["result"], "blocked")

    def test_merge_group_and_push_head_must_match_expected_sha(self) -> None:
        plan = self.make_plan(set(), classification="code", event="merge_group")
        plan["head_sha"] = "f" * 40
        env = self.make_env(plan)
        evaluation = self.evaluate(
            plan,
            env=env,
            event="merge_group",
        )
        self.assertEqual(evaluation["result"], "blocked")
        self.assertTrue(
            any("merge_group candidate" in item for item in evaluation["blockers"])
        )
        push_plan = self.make_plan(set(), classification="code", event="push")
        push_plan["head_sha"] = "f" * 40
        evaluation = self.evaluate(
            push_plan,
            env=self.make_env(push_plan),
            event="push",
        )
        self.assertEqual(evaluation["result"], "blocked")
        self.assertTrue(
            any("push after SHA" in item for item in evaluation["blockers"])
        )

    def test_incomplete_task_list_and_metadata_divergence_block(self) -> None:
        base = self.make_plan(set(), classification="docs_only")
        missing = json.loads(json.dumps(base))
        del missing["tasks"]["static_analysis"]
        evaluation = self.evaluate(missing, env=self.make_env(base))
        self.assertEqual(evaluation["result"], "blocked")
        self.assertTrue(
            any("missing trusted tasks" in item for item in evaluation["blockers"])
        )

        extra = json.loads(json.dumps(base))
        extra["tasks"]["rogue"] = dict(extra["tasks"]["static_analysis"], id="rogue")
        evaluation = self.evaluate(extra, env=self.make_env(base))
        self.assertEqual(evaluation["result"], "blocked")
        self.assertTrue(
            any("unregistered tasks" in item for item in evaluation["blockers"])
        )

        downgraded = json.loads(json.dumps(base))
        downgraded["tasks"]["static_analysis"]["blocking"] = False
        evaluation = self.evaluate(downgraded, env=self.make_env(base))
        self.assertEqual(evaluation["result"], "blocked")
        self.assertTrue(
            any(
                "blocking" in item and "diverges" in item
                for item in evaluation["blockers"]
            )
        )

        dependency = json.loads(json.dumps(base))
        dependency["tasks"]["web_build"]["execute"] = True
        dependency["tasks"]["web_build"]["applicable"] = True
        dependency["tasks"]["web_build"]["skip_allowed"] = False
        dependency["tasks"]["web_build"]["depends_on"] = [
            "static_analysis",
            "test_and_coverage",
        ]
        evaluation = self.evaluate(dependency, env=self.make_env(base))
        self.assertEqual(evaluation["result"], "blocked")
        self.assertTrue(
            any("without dependency" in item for item in evaluation["blockers"])
        )

    def test_docs_only_with_executed_task_and_unsafe_fallback_block(self) -> None:
        docs = self.make_plan({"static_analysis"}, classification="docs_only")
        evaluation = self.evaluate(docs)
        self.assertEqual(evaluation["result"], "blocked")
        self.assertTrue(
            any(
                "docs_only plan still executes" in item
                for item in evaluation["blockers"]
            )
        )

        fallback = self.make_plan(
            set(),
            classification="code",
            fallback=True,
            fallback_reason="empty_diff",
        )
        fallback["tasks"]["static_analysis"]["applicable"] = True
        fallback["tasks"]["compile_macos"]["applicable"] = True
        fallback["tasks"]["compile_macos"]["reason"] = "planned_skip"
        env = self.make_env(self.make_plan(set(), classification="docs_only"))
        evaluation = self.evaluate(fallback, env=env)
        self.assertEqual(evaluation["result"], "blocked")
        self.assertTrue(
            any(
                "fallback plan skipped applicable tasks" in item
                for item in evaluation["blockers"]
            )
        )

    def test_policy_digest_and_rule_version_must_match(self) -> None:
        plan = self.make_plan(set(), classification="docs_only")
        env = self.make_env(plan)
        bad_policy = dict(self.policy, sha256="f" * 64)
        evaluation = self.evaluate(plan, env=env, policy=bad_policy)
        self.assertEqual(evaluation["result"], "blocked")
        self.assertTrue(any("policy_sha256" in item for item in evaluation["blockers"]))
        plan_wrong_version = dict(plan, rule_version=99)
        evaluation = self.evaluate(plan_wrong_version, env=env)
        self.assertEqual(evaluation["result"], "blocked")
        self.assertTrue(any("rule_version" in item for item in evaluation["blockers"]))

    def test_group_manifest_and_invocation_are_cross_checked(self) -> None:
        plan = self.make_plan(
            {
                "static_analysis",
                "test_and_coverage",
                "packaging_contract",
                "validate_packaging_windows",
                "validate_packaging_linux",
            }
        )
        env = self.make_env(plan)
        self.assertEqual(self.evaluate(plan, env=env)["result"], "pass")

        # Missing task in manifest.
        manifest = json.loads(env["GROUP_TASKS_PACKAGING"])
        del manifest["validate_packaging_linux"]
        missing_env = dict(env)
        missing_env["GROUP_TASKS_PACKAGING"] = json.dumps(manifest)
        evaluation = self.evaluate(plan, env=missing_env)
        self.assertEqual(evaluation["result"], "blocked")
        self.assertTrue(
            any("manifest is missing tasks" in item for item in evaluation["blockers"])
        )

        # Invocation says success but manifest contains a failed task.
        manifest = json.loads(env["GROUP_TASKS_PACKAGING"])
        manifest["validate_packaging_windows"] = "failure"
        mismatch_env = dict(env)
        mismatch_env["GROUP_TASKS_PACKAGING"] = json.dumps(manifest)
        evaluation = self.evaluate(plan, env=mismatch_env)
        self.assertEqual(evaluation["result"], "blocked")
        self.assertTrue(
            any(
                "reported success but its manifest contains failed" in item
                for item in evaluation["blockers"]
            )
        )

        # Invocation says failure although every returned task succeeded.
        false_failure = dict(env)
        false_failure["GROUP_RESULT_PACKAGING"] = "failure"
        evaluation = self.evaluate(plan, env=false_failure)
        self.assertEqual(evaluation["result"], "blocked")
        self.assertTrue(
            any(
                "reported failure but its manifest contains no failed" in item
                for item in evaluation["blockers"]
            )
        )

        # Group skipped although one task was planned to run.
        skipped_env = dict(env)
        skipped_env["GROUP_RESULT_PACKAGING"] = "skipped"
        skipped_env.pop("GROUP_TASKS_PACKAGING", None)
        evaluation = self.evaluate(plan, env=skipped_env)
        self.assertEqual(evaluation["result"], "blocked")
        self.assertTrue(
            any(
                "was skipped although its plan requires" in item
                for item in evaluation["blockers"]
            )
        )

        # Group cancelled while blocking tasks were planned: block and name tasks.
        cancelled_manifest = json.loads(env["GROUP_TASKS_PACKAGING"])
        cancelled_manifest["validate_packaging_windows"] = "cancelled"
        cancelled_env = dict(env)
        cancelled_env["GROUP_RESULT_PACKAGING"] = "cancelled"
        cancelled_env["GROUP_TASKS_PACKAGING"] = json.dumps(cancelled_manifest)
        evaluation = self.evaluate(plan, env=cancelled_env)
        self.assertEqual(evaluation["result"], "blocked")
        self.assertTrue(
            any("validate_packaging_windows" in item for item in evaluation["blockers"])
        )

    def test_abandoned_group_invocation_is_normalized_and_blocked(self) -> None:
        self.assertEqual(ci_gate.normalize_result("abandoned"), "abandoned")
        plan = self.make_plan(
            {
                "static_analysis",
                "test_and_coverage",
                "packaging_contract",
                "validate_packaging_windows",
                "validate_packaging_linux",
            }
        )
        env = self.make_env(plan)

        # Abandoned caller without a manifest (e.g. unacquired macOS job).
        no_manifest_env = dict(env)
        no_manifest_env["GROUP_RESULT_PACKAGING"] = "abandoned"
        no_manifest_env.pop("GROUP_TASKS_PACKAGING", None)
        evaluation = self.evaluate(plan, env=no_manifest_env)
        self.assertEqual(evaluation["result"], "blocked")
        self.assertIn(
            "group 'packaging' invocation was abandoned",
            evaluation["blockers"],
        )
        self.assertFalse(
            any("unknown invocation result" in item for item in evaluation["blockers"]),
            evaluation["blockers"],
        )
        rows = {row["id"]: row for row in evaluation["rows"]}
        self.assertEqual(rows["packaging_contract"]["actual"], "cancelled")
        self.assertEqual(rows["validate_packaging_windows"]["actual"], "cancelled")
        self.assertEqual(rows["validate_packaging_linux"]["actual"], "cancelled")
        self.assertEqual(rows["validate_packaging_macos"]["actual"], "skipped")

        # Abandoned caller with a manifest containing a cancelled blocking task.
        cancelled_manifest = json.loads(env["GROUP_TASKS_PACKAGING"])
        cancelled_manifest["validate_packaging_windows"] = "cancelled"
        with_cancelled_env = dict(env)
        with_cancelled_env["GROUP_RESULT_PACKAGING"] = "abandoned"
        with_cancelled_env["GROUP_TASKS_PACKAGING"] = json.dumps(cancelled_manifest)
        evaluation = self.evaluate(plan, env=with_cancelled_env)
        self.assertEqual(evaluation["result"], "blocked")
        self.assertTrue(
            any(
                "validate_packaging_windows" in item for item in evaluation["blockers"]
            ),
            evaluation["blockers"],
        )

        # Abandoned caller with an all-success manifest contradicts itself.
        all_success_env = dict(env)
        all_success_env["GROUP_RESULT_PACKAGING"] = "abandoned"
        evaluation = self.evaluate(plan, env=all_success_env)
        self.assertEqual(evaluation["result"], "blocked")
        self.assertIn(
            "group 'packaging' reported abandoned but its manifest contains "
            "no failed or cancelled task",
            evaluation["blockers"],
        )

    def test_abandoned_group_with_fallback_manifest(self) -> None:
        plan = self.make_plan(
            {
                "static_analysis",
                "test_and_coverage",
                "compile_windows",
                "compile_linux",
                "compile_macos",
            }
        )
        base_env = self.make_env(plan)
        base_env["GROUP_RESULT_COMPILE"] = "abandoned"
        base_env.pop("GROUP_TASKS_COMPILE", None)

        with tempfile.TemporaryDirectory() as directory:
            fallback_path = Path(directory) / "compile" / "results.json"
            fallback_path.parent.mkdir(parents=True, exist_ok=True)
            env = dict(base_env, CI_GROUP_RESULTS_DIR=directory)

            # 1. Valid macOS retry recovery passes CI Gate.
            fallback_path.write_text(
                json.dumps(
                    {
                        "tasks": {
                            "compile_windows": "success",
                            "compile_linux": "success",
                            "compile_macos": "success",
                        },
                        "recovered": ["compile_macos"],
                    }
                ),
                encoding="utf-8",
            )
            evaluation = self.evaluate(plan, env=env)
            self.assertEqual(evaluation["result"], "pass", evaluation["blockers"])
            rows = {row["id"]: row for row in evaluation["rows"]}
            self.assertEqual(rows["compile_macos"]["actual"], "success")

            # 2. Failed retry keeps exact per-task statuses and blocks.
            fallback_path.write_text(
                json.dumps(
                    {
                        "tasks": {
                            "compile_windows": "success",
                            "compile_linux": "success",
                            "compile_macos": "cancelled",
                        },
                        "recovered": [],
                    }
                ),
                encoding="utf-8",
            )
            evaluation = self.evaluate(plan, env=env)
            self.assertEqual(evaluation["result"], "blocked")
            rows = {row["id"]: row for row in evaluation["rows"]}
            self.assertEqual(rows["compile_windows"]["actual"], "success")
            self.assertEqual(rows["compile_linux"]["actual"], "success")
            self.assertEqual(rows["compile_macos"]["actual"], "cancelled")

            # 3. Non-retryable task listed in recovered blocks.
            fallback_path.write_text(
                json.dumps(
                    {
                        "tasks": {
                            "compile_windows": "success",
                            "compile_linux": "success",
                            "compile_macos": "success",
                        },
                        "recovered": ["compile_linux"],
                    }
                ),
                encoding="utf-8",
            )
            evaluation = self.evaluate(plan, env=env)
            self.assertEqual(evaluation["result"], "blocked")
            self.assertTrue(
                any("non-retryable" in item for item in evaluation["blockers"]),
                evaluation["blockers"],
            )

            # 4. Recovered macOS does not hide another task failure.
            fallback_path.write_text(
                json.dumps(
                    {
                        "tasks": {
                            "compile_windows": "failure",
                            "compile_linux": "success",
                            "compile_macos": "success",
                        },
                        "recovered": ["compile_macos"],
                    }
                ),
                encoding="utf-8",
            )
            evaluation = self.evaluate(plan, env=env)
            self.assertEqual(evaluation["result"], "blocked")
            self.assertTrue(
                any("compile_windows" in item for item in evaluation["blockers"]),
                evaluation["blockers"],
            )

    def test_abandoned_task_in_fallback_manifest_blocks_without_invalid_error(
        self,
    ) -> None:
        plan = self.make_plan(
            {
                "packaging_contract",
                "validate_packaging_windows",
                "validate_packaging_linux",
                "validate_packaging_macos",
            }
        )
        base_env = self.make_env(plan)
        base_env["GROUP_RESULT_PACKAGING"] = "abandoned"
        base_env.pop("GROUP_TASKS_PACKAGING", None)

        with tempfile.TemporaryDirectory() as directory:
            fallback_path = Path(directory) / "packaging" / "results.json"
            fallback_path.parent.mkdir(parents=True, exist_ok=True)
            fallback_path.write_text(
                json.dumps(
                    {
                        "tasks": {
                            "packaging_contract": "success",
                            "validate_packaging_windows": "success",
                            "validate_packaging_linux": "success",
                            "validate_packaging_macos": "abandoned",
                        },
                        "recovered": [],
                    }
                ),
                encoding="utf-8",
            )
            evaluation = self.evaluate(
                plan, env=dict(base_env, CI_GROUP_RESULTS_DIR=directory)
            )
        self.assertEqual(evaluation["result"], "blocked")
        rows = {row["id"]: row for row in evaluation["rows"]}
        self.assertEqual(rows["validate_packaging_macos"]["actual"], "abandoned")
        self.assertEqual(rows["validate_packaging_macos"]["verdict"], "blocked")
        self.assertFalse(
            any("invalid result" in item for item in evaluation["blockers"]),
            evaluation["blockers"],
        )

    def test_abandoned_group_with_matching_outputs_and_fallback_passes(self) -> None:
        plan = self.make_plan(
            {
                "packaging_contract",
                "validate_packaging_windows",
                "validate_packaging_linux",
                "validate_packaging_macos",
            }
        )
        manifest = {
            "packaging_contract": "success",
            "validate_packaging_windows": "success",
            "validate_packaging_linux": "success",
            "validate_packaging_macos": "success",
        }
        base_env = self.make_env(plan)
        base_env["GROUP_RESULT_PACKAGING"] = "abandoned"
        base_env["GROUP_TASKS_PACKAGING"] = json.dumps(manifest)

        with tempfile.TemporaryDirectory() as directory:
            fallback_path = Path(directory) / "packaging" / "results.json"
            fallback_path.parent.mkdir(parents=True, exist_ok=True)
            fallback_path.write_text(
                json.dumps(
                    {
                        "tasks": manifest,
                        "recovered": ["validate_packaging_macos"],
                    }
                ),
                encoding="utf-8",
            )
            evaluation = self.evaluate(
                plan, env=dict(base_env, CI_GROUP_RESULTS_DIR=directory)
            )
        self.assertEqual(evaluation["result"], "pass", evaluation["blockers"])
        rows = {row["id"]: row for row in evaluation["rows"]}
        self.assertEqual(rows["validate_packaging_macos"]["actual"], "success")

    def test_cancelled_group_with_fallback_manifest_passes(self) -> None:
        plan = self.make_plan(
            {
                "static_analysis",
                "test_and_coverage",
                "compile_windows",
                "compile_linux",
                "compile_macos",
            }
        )
        base_env = self.make_env(plan)
        base_env["GROUP_RESULT_COMPILE"] = "cancelled"
        base_env.pop("GROUP_TASKS_COMPILE", None)

        with tempfile.TemporaryDirectory() as directory:
            fallback_path = Path(directory) / "compile" / "results.json"
            fallback_path.parent.mkdir(parents=True, exist_ok=True)
            fallback_path.write_text(
                json.dumps(
                    {
                        "tasks": {
                            "compile_windows": "success",
                            "compile_linux": "success",
                            "compile_macos": "success",
                        },
                        "recovered": ["compile_macos"],
                    }
                ),
                encoding="utf-8",
            )
            evaluation = self.evaluate(
                plan, env=dict(base_env, CI_GROUP_RESULTS_DIR=directory)
            )
        self.assertEqual(evaluation["result"], "pass", evaluation["blockers"])

    def test_abandoned_group_with_disagreeing_fallback_manifest_blocks(self) -> None:
        plan = self.make_plan(
            {
                "packaging_contract",
                "validate_packaging_windows",
                "validate_packaging_linux",
                "validate_packaging_macos",
            }
        )
        base_env = self.make_env(plan)
        base_env["GROUP_RESULT_PACKAGING"] = "abandoned"
        base_env["GROUP_TASKS_PACKAGING"] = json.dumps(
            {
                "packaging_contract": "success",
                "validate_packaging_windows": "success",
                "validate_packaging_linux": "success",
                "validate_packaging_macos": "failure",
            }
        )

        with tempfile.TemporaryDirectory() as directory:
            fallback_path = Path(directory) / "packaging" / "results.json"
            fallback_path.parent.mkdir(parents=True, exist_ok=True)
            fallback_path.write_text(
                json.dumps(
                    {
                        "tasks": {
                            "packaging_contract": "success",
                            "validate_packaging_windows": "success",
                            "validate_packaging_linux": "success",
                            "validate_packaging_macos": "success",
                        },
                        "recovered": ["validate_packaging_macos"],
                    }
                ),
                encoding="utf-8",
            )
            evaluation = self.evaluate(
                plan, env=dict(base_env, CI_GROUP_RESULTS_DIR=directory)
            )
        self.assertEqual(evaluation["result"], "blocked")
        self.assertIn(
            "group 'packaging' fallback task manifest disagrees with workflow outputs",
            evaluation["blockers"],
        )

    def test_report_only_abandoned_task_is_reported_without_blocking(self) -> None:
        plan = self.make_plan(
            {"static_analysis", "test_and_coverage", "code_quality"}
        )
        env = self.make_env(plan, {"code_quality": "abandoned"})
        env["GROUP_RESULT_QUALITY"] = "abandoned"
        evaluation = self.evaluate(plan, env=env)
        self.assertEqual(evaluation["result"], "pass", evaluation["blockers"])
        rows = {row["id"]: row for row in evaluation["rows"]}
        self.assertEqual(rows["code_quality"]["actual"], "abandoned")
        self.assertEqual(rows["code_quality"]["verdict"], "reported")
        self.assertTrue(
            any("code_quality" in item for item in evaluation["report_only_failures"]),
            evaluation["report_only_failures"],
        )

    def test_group_skipped_is_allowed_when_all_group_tasks_skip(self) -> None:
        plan = self.make_plan(
            {"static_analysis", "test_and_coverage"},
        )
        env = self.make_env(plan)
        self.assertEqual(env["GROUP_RESULT_PACKAGING"], "skipped")
        evaluation = self.evaluate(plan, env=env)
        self.assertEqual(evaluation["result"], "pass", evaluation["blockers"])

    def test_cli_writes_summary_and_result_and_sets_exit_code(self) -> None:
        plan = self.make_plan({"static_analysis"})
        policy = self.policy
        env = self.make_env(plan, {"static_analysis": "failure"})
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            plan_path = root / "plan.json"
            policy_path = root / "policy.json"
            summary_path = root / "summary.md"
            result_path = root / "result.json"
            plan_path.write_text(json.dumps(plan), encoding="utf-8")
            policy_path.write_text(json.dumps(policy), encoding="utf-8")
            with (
                mock.patch.dict(
                    os.environ, dict(env, GITHUB_STEP_SUMMARY=""), clear=True
                ),
                contextlib.redirect_stdout(io.StringIO()),
                contextlib.redirect_stderr(io.StringIO()),
            ):
                code = ci_gate.main(
                    [
                        "gate",
                        "--plan",
                        str(plan_path),
                        "--policy",
                        str(policy_path),
                        "--event",
                        "pull_request",
                        "--expected-sha",
                        EXPECTED_SHA,
                        "--detection-result",
                        "success",
                        "--summary-file",
                        str(summary_path),
                        "--result-file",
                        str(result_path),
                    ]
                )
            self.assertEqual(code, 1)
            summary = summary_path.read_text(encoding="utf-8")
            self.assertIn("BLOCKED", summary)
            self.assertIn("static_analysis", summary)
            result = json.loads(result_path.read_text(encoding="utf-8"))
            self.assertEqual(result["result"], "blocked")

            ok_plan = self.make_plan(set(), classification="docs_only")
            plan_path.write_text(json.dumps(ok_plan), encoding="utf-8")
            with (
                mock.patch.dict(
                    os.environ,
                    dict(self.make_env(ok_plan), GITHUB_STEP_SUMMARY=""),
                    clear=True,
                ),
                contextlib.redirect_stdout(io.StringIO()),
            ):
                code = ci_gate.main(
                    [
                        "gate",
                        "--plan",
                        str(plan_path),
                        "--policy",
                        str(policy_path),
                        "--event",
                        "pull_request",
                        "--expected-sha",
                        EXPECTED_SHA,
                        "--detection-result",
                        "success",
                        "--summary-file",
                        str(summary_path),
                    ]
                )
            self.assertEqual(code, 0)
            self.assertIn("PASS", summary_path.read_text(encoding="utf-8"))

    def test_summary_shows_classification_fallback_and_plan(self) -> None:
        plan = self.make_plan(
            set(),
            classification="code",
            fallback=True,
            fallback_reason="empty_diff",
        )
        plan["classification_reason"] = "conservative_fallback: empty_diff"
        evaluation = self.evaluate(plan)
        summary = ci_gate.render_gate_summary(
            plan=plan,
            event="pull_request",
            expected_sha=EXPECTED_SHA,
            detection_result="success",
            evaluation=evaluation,
        )
        self.assertIn("conservative_fallback: empty_diff", summary)
        self.assertIn("`true` (empty_diff)", summary)
        self.assertIn("Plan and Actual Results", summary)
        self.assertIn("static_analysis", summary)


if __name__ == "__main__":
    unittest.main()
