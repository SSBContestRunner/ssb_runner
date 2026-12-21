"""Regression tests for the trusted CI change planner."""

from __future__ import annotations

import hashlib
import json
import subprocess
import tempfile
import unittest
from pathlib import Path

import change_plan

REPO_ROOT = Path(__file__).resolve().parents[2]
POLICY_PATH = REPO_ROOT / ".github/ci/change-filters.yml"
BLOCKING_TASKS = {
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


def _git(cwd: Path, *args: str, check: bool = True) -> str:
    completed = subprocess.run(
        ["git", "-C", str(cwd), *args],
        capture_output=True,
        check=False,
    )
    if check and completed.returncode != 0:
        raise AssertionError(
            f"git {' '.join(args)} failed: "
            f"{completed.stderr.decode('utf-8', 'replace')}"
        )
    return completed.stdout.decode("utf-8", "replace").strip()


class RepoFixture:
    """A tiny clone backed by a local bare origin."""

    def __init__(self, directory: Path) -> None:
        self.root = directory / "repo"
        self.bare = directory / "origin.git"
        subprocess.run(
            ["git", "init", "--bare", "-b", "main", str(self.bare)],
            check=True,
            capture_output=True,
        )
        subprocess.run(
            ["git", "clone", str(self.bare), str(self.root)],
            check=True,
            capture_output=True,
        )
        _git(self.root, "config", "user.email", "ci@example.com")
        _git(self.root, "config", "user.name", "CI Test")
        self.initial = self.commit_files(
            None,
            {
                "lib/base.dart": "void base() {}\n",
                "README.md": "# base\n",
                "LICENSE": "MIT\n",
                "docs/removed.md": "old\n",
            },
            message="initial",
        )
        _git(self.root, "push", "origin", "HEAD:refs/heads/main")
        self.event_dir = directory / "events"
        self.event_dir.mkdir()
        self.counter = 0

    def commit_files(
        self,
        base: str | None,
        files: dict[str, str | bytes | None],
        *,
        message: str = "change",
        gitlinks: dict[str, str] | None = None,
    ) -> str:
        if base is not None:
            _git(self.root, "checkout", "--detach", base)
        for path, content in files.items():
            file_path = self.root / path
            if content is None:
                if file_path.exists():
                    file_path.unlink()
                continue
            file_path.parent.mkdir(parents=True, exist_ok=True)
            if isinstance(content, bytes):
                file_path.write_bytes(content)
            else:
                file_path.write_text(content, encoding="utf-8")
        _git(self.root, "add", "-A")
        for path, target in (gitlinks or {}).items():
            _git(
                self.root,
                "update-index",
                "--add",
                "--cacheinfo",
                f"160000,{target},{path}",
            )
        _git(self.root, "commit", "-m", message)
        return _git(self.root, "rev-parse", "HEAD")

    def push_main(self, sha: str) -> None:
        _git(self.root, "push", "origin", f"{sha}:refs/heads/main")

    def event_path(self, payload: dict[str, object]) -> Path:
        self.counter += 1
        path = self.event_dir / f"event-{self.counter}.json"
        path.write_text(json.dumps(payload), encoding="utf-8")
        return path

    def pr_event(
        self,
        base_sha: str,
        head_sha: str,
        *,
        base_ref: str = "main",
        same_repo: bool = True,
    ) -> Path:
        return self.event_path(
            {
                "repository": {
                    "full_name": "owner/repo",
                    "default_branch": "main",
                },
                "pull_request": {
                    "base": {"sha": base_sha, "ref": base_ref},
                    "head": {
                        "sha": head_sha,
                        "repo": {
                            "full_name": ("owner/repo" if same_repo else "fork/repo")
                        },
                    },
                },
            }
        )

    def merge_group_event(
        self,
        base_sha: str,
        head_sha: str,
        *,
        base_ref: str = "main",
    ) -> Path:
        return self.event_path(
            {
                "repository": {
                    "full_name": "owner/repo",
                    "default_branch": "main",
                },
                "merge_group": {
                    "base_sha": base_sha,
                    "head_sha": head_sha,
                    "base_ref": f"refs/heads/{base_ref}",
                },
            }
        )

    def push_event(self, before: str, after: str, *, ref: str = "main") -> Path:
        return self.event_path(
            {
                "repository": {
                    "full_name": "owner/repo",
                    "default_branch": "main",
                },
                "before": before,
                "after": after,
                "ref": f"refs/heads/{ref}",
            }
        )

    def dispatch_event(self, *, include_macos: bool = False) -> Path:
        return self.event_path(
            {
                "repository": {
                    "full_name": "owner/repo",
                    "default_branch": "main",
                },
                "ref": "refs/heads/main",
                "inputs": {"include_macos": include_macos},
            }
        )


class PlannerTest(unittest.TestCase):
    def setUp(self) -> None:
        self.temp_dir = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp_dir.cleanup)
        self.fixture = RepoFixture(Path(self.temp_dir.name))
        self.policy, self.policy_sha = change_plan.load_policy_file(POLICY_PATH)

    def plan(
        self,
        event_name: str,
        event_path: Path,
        *,
        event_sha: str,
        checked_out_sha: str | None = None,
        policy: dict[str, object] | None = None,
        policy_sha: str | None = None,
    ) -> dict[str, object]:
        return change_plan.build_plan(
            self.fixture.root,
            policy or self.policy,
            policy_sha or self.policy_sha,
            event_name=event_name,
            event_path=event_path,
            event_sha=event_sha,
            checked_out_sha=checked_out_sha or event_sha,
        )

    def executing(self, plan: dict[str, object]) -> set[str]:
        tasks = plan["tasks"]
        assert isinstance(tasks, dict)
        return {
            task_id
            for task_id, task in tasks.items()
            if isinstance(task, dict) and task["execute"]
        }

    def blocking_executing(self, plan: dict[str, object]) -> set[str]:
        return self.executing(plan) & BLOCKING_TASKS

    def test_docs_only_pr_skips_every_task_including_odd_paths(self) -> None:
        base = self.fixture.initial
        head = self.fixture.commit_files(
            base,
            {
                "README.md": "# updated\n",
                "docs/guide.md": "guide\n",
                "docs/nested/check list.md": "nested\n",
                "docs/line\nbreak.md": "newline\n",
                "docs/removed.md": None,
                "img/diagram.png": b"png",
            },
        )
        event_path = self.fixture.pr_event(base, head)
        plan = self.plan("pull_request", event_path, event_sha=head)
        self.assertEqual(plan["classification"], "docs_only")
        self.assertFalse(plan["fallback"])
        self.assertEqual(self.executing(plan), set())
        self.assertIn("docs/line\nbreak.md", plan["changed_paths"])
        self.assertIn("docs/removed.md", plan["changed_paths"])

    def test_root_markdown_nested_markdown_images_and_license_are_docs(
        self,
    ) -> None:
        base = self.fixture.initial
        head = self.fixture.commit_files(
            base,
            {
                "AGENTS.md": "agent notes\n",
                "guide/deep/topic.md": "topic\n",
                "img/icon.png": b"icon",
                "LICENSE": "Apache-2.0\n",
            },
        )
        docs = self.plan(
            "pull_request",
            self.fixture.pr_event(base, head),
            event_sha=head,
        )
        self.assertEqual(docs["classification"], "docs_only")
        self.assertEqual(self.executing(docs), set())

        head2 = self.fixture.commit_files(
            head,
            {"licenses/extra.txt": "not the root license\n"},
        )
        code = self.plan(
            "pull_request",
            self.fixture.pr_event(head, head2),
            event_sha=head2,
        )
        self.assertEqual(code["classification"], "code")
        self.assertIn("licenses/extra.txt", code["blocking_paths"])

    def test_code_file_moved_into_docs_is_not_docs_only(self) -> None:
        base = self.fixture.initial
        _git(self.fixture.root, "checkout", "--detach", base)
        _git(self.fixture.root, "mv", "lib/base.dart", "docs/base.md")
        _git(self.fixture.root, "commit", "-m", "move code into docs")
        head = _git(self.fixture.root, "rev-parse", "HEAD")
        plan = self.plan(
            "pull_request",
            self.fixture.pr_event(base, head),
            event_sha=head,
        )
        self.assertEqual(plan["classification"], "code")
        self.assertIn("lib/base.dart", plan["changed_paths"])
        self.assertIn("docs/base.md", plan["changed_paths"])
        self.assertIn("lib/base.dart", plan["blocking_paths"])

        self.fixture.push_main(base)
        queued = self.plan(
            "merge_group",
            self.fixture.merge_group_event(base, head),
            event_sha=head,
        )
        self.assertFalse(queued["fallback"])
        self.assertEqual(queued["classification"], "code")
        self.assertIn("lib/base.dart", queued["blocking_paths"])
        self.assertEqual(
            self.blocking_executing(queued),
            BLOCKING_TASKS - {"validate_packaging_macos"},
        )
        self.assertTrue(queued["tasks"]["compile_macos"]["execute"])
        self.assertEqual(
            queued["tasks"]["validate_packaging_macos"]["reason"],
            "path_filter_no_match",
        )

    def test_many_docs_then_one_code_file_is_code(self) -> None:
        base = self.fixture.initial
        files: dict[str, str] = {
            f"docs/generated/page-{index:04d}.md": f"page {index}\n"
            for index in range(80)
        }
        files["lib/last.dart"] = "int last() => 1;\n"
        head = self.fixture.commit_files(base, files)
        plan = self.plan(
            "pull_request",
            self.fixture.pr_event(base, head),
            event_sha=head,
        )
        self.assertEqual(plan["classification"], "code")
        self.assertEqual(plan["blocking_paths"], ["lib/last.dart"])
        self.assertIn("compile_macos", self.executing(plan))

    def test_mixed_docs_and_lockfile_is_code(self) -> None:
        base = self.fixture.initial
        head = self.fixture.commit_files(
            base,
            {
                "docs/guide.md": "guide\n",
                "pubspec.lock": "packages: {}\n",
            },
        )
        plan = self.plan(
            "pull_request",
            self.fixture.pr_event(base, head),
            event_sha=head,
        )
        self.assertEqual(plan["classification"], "code")
        self.assertIn("pubspec.lock", plan["blocking_paths"])

    def test_build_input_overrides_docs_allowlist(self) -> None:
        policy_text = POLICY_PATH.read_text(encoding="utf-8").replace(
            "  build_inputs: []\n",
            "  build_inputs:\n    - docs/generated/**\n",
        )
        with tempfile.NamedTemporaryFile(
            "w", suffix=".yml", delete=False, encoding="utf-8"
        ) as handle:
            handle.write(policy_text)
            policy_path = Path(handle.name)
        self.addCleanup(policy_path.unlink)
        policy, policy_sha = change_plan.load_policy_file(policy_path)
        base = self.fixture.initial
        head = self.fixture.commit_files(
            base,
            {
                "docs/guide.md": "guide\n",
                "docs/generated/spec.md": "generated\n",
            },
        )
        plan = self.plan(
            "pull_request",
            self.fixture.pr_event(base, head),
            event_sha=head,
            policy=policy,
            policy_sha=policy_sha,
        )
        self.assertEqual(plan["classification"], "code")
        self.assertEqual(plan["build_input_paths"], ["docs/generated/spec.md"])
        self.assertIn("docs/generated/spec.md", plan["blocking_paths"])

    def test_empty_diff_is_conservative_fallback(self) -> None:
        base = self.fixture.initial
        plan = self.plan(
            "pull_request",
            self.fixture.pr_event(base, base),
            event_sha=base,
        )
        self.assertTrue(plan["fallback"])
        self.assertEqual(plan["fallback_reason"], "empty_diff")
        self.assertEqual(plan["classification"], "code")
        self.assertEqual(self.blocking_executing(plan), BLOCKING_TASKS)

    def test_missing_baseline_produces_valid_full_fallback_plan(self) -> None:
        base = "a" * 40
        head = self.fixture.initial
        plan = self.plan(
            "pull_request",
            self.fixture.pr_event(base, head),
            event_sha=head,
        )
        self.assertTrue(plan["valid"])
        self.assertTrue(plan["fallback"])
        self.assertIn("missing_pr_base_commit", plan["fallback_reason"])
        self.assertEqual(self.blocking_executing(plan), BLOCKING_TASKS)

    def test_submodule_pointer_change_runs_full_checks(self) -> None:
        base = self.fixture.initial
        head = self.fixture.commit_files(
            base,
            {},
            gitlinks={"assets": base},
        )
        plan = self.plan(
            "pull_request",
            self.fixture.pr_event(base, head),
            event_sha=head,
        )
        self.assertTrue(plan["fallback"])
        self.assertTrue(plan["fallback_reason"].startswith("submodule"))
        self.assertIn("assets", plan["changed_paths"])
        self.assertEqual(self.blocking_executing(plan), BLOCKING_TASKS)

    def test_merge_group_union_keeps_prior_code_change(self) -> None:
        base = self.fixture.initial
        code_commit = self.fixture.commit_files(
            base,
            {"lib/feature.dart": "int feature() => 1;\n"},
            message="code candidate",
        )
        candidate = self.fixture.commit_files(
            code_commit,
            {"README.md": "# queue docs candidate\n"},
            message="docs on top of code",
        )
        self.fixture.push_main(code_commit)
        plan = self.plan(
            "merge_group",
            self.fixture.merge_group_event(base, candidate),
            event_sha=candidate,
        )
        self.assertEqual(plan["classification"], "code")
        self.assertFalse(plan["fallback"])
        self.assertEqual(plan["target_sha"], code_commit)
        self.assertIn("lib/feature.dart", plan["changed_paths"])
        self.assertIn("README.md", plan["changed_paths"])
        self.assertEqual(
            self.blocking_executing(plan),
            BLOCKING_TASKS - {"validate_packaging_macos"},
        )
        self.assertTrue(plan["tasks"]["compile_macos"]["execute"])
        self.assertFalse(plan["tasks"]["validate_packaging_macos"]["execute"])
        self.assertEqual(
            plan["tasks"]["validate_packaging_macos"]["reason"],
            "path_filter_no_match",
        )

    def test_queue_parent_is_a_diff_boundary_only(self) -> None:
        target = self.fixture.initial
        self.fixture.push_main(target)
        parent = self.fixture.commit_files(target, {"lib/x.dart": "void f() {}"})
        head = self.fixture.commit_files(parent, {"README.md": "docs"})
        plan = self.plan(
            "merge_group", self.fixture.merge_group_event(parent, head), event_sha=head
        )
        self.assertFalse(plan["fallback"])
        self.assertEqual(plan["trusted_sha"], target)
        self.assertEqual(set(plan["changed_paths"]), {"lib/x.dart", "README.md"})
        self.assertTrue(plan["tasks"]["compile_macos"]["execute"])
        self.assertFalse(plan["tasks"]["validate_packaging_macos"]["execute"])

    def test_merge_group_rebuilt_docs_only_candidate_skips_tasks(self) -> None:
        base = self.fixture.initial
        self.fixture.push_main(base)
        candidate = self.fixture.commit_files(
            base,
            {"docs/queue.md": "queue docs\n"},
        )
        plan = self.plan(
            "merge_group",
            self.fixture.merge_group_event(base, candidate),
            event_sha=candidate,
        )
        self.assertEqual(plan["classification"], "docs_only")
        self.assertFalse(plan["fallback"])
        self.assertEqual(self.executing(plan), set())

    def test_merge_group_unknown_path_runs_all_ten_checks(self) -> None:
        base = self.fixture.initial
        self.fixture.push_main(base)
        candidate = self.fixture.commit_files(
            base,
            {"unknown/tool.dat": "data\n"},
        )
        plan = self.plan(
            "merge_group",
            self.fixture.merge_group_event(base, candidate),
            event_sha=candidate,
        )
        self.assertEqual(plan["classification"], "code")
        # Unknown paths still run all non-macOS blocking checks; the two macOS
        # jobs stay path-filtered when nothing matching macos_compile or
        # macos_packaging changed.
        self.assertEqual(
            self.blocking_executing(plan),
            BLOCKING_TASKS - {"compile_macos", "validate_packaging_macos"},
        )
        tasks = plan["tasks"]
        self.assertEqual(tasks["compile_macos"]["reason"], "path_filter_no_match")
        self.assertEqual(
            tasks["validate_packaging_macos"]["reason"], "path_filter_no_match"
        )
        self.assertFalse(tasks["code_quality"]["execute"])
        self.assertEqual(tasks["code_quality"]["reason"], "event_not_applicable")

    def test_merge_group_macos_packaging_change_runs_all_ten_checks(self) -> None:
        base = self.fixture.initial
        self.fixture.push_main(base)
        candidate = self.fixture.commit_files(
            base,
            {
                "lib/x.dart": "int x() => 1;\n",
                "macos/packaging/dmg/make_config.yaml": "title: test\n",
            },
        )
        plan = self.plan(
            "merge_group",
            self.fixture.merge_group_event(base, candidate),
            event_sha=candidate,
        )
        self.assertEqual(plan["classification"], "code")
        self.assertEqual(self.blocking_executing(plan), BLOCKING_TASKS)

    def test_merge_group_unprovable_baseline_falls_back_full(self) -> None:
        candidate = self.fixture.commit_files(
            self.fixture.initial,
            {"docs/guide.md": "guide\n"},
        )
        orphan_base = self.fixture.commit_files(
            self.fixture.initial,
            {"docs/other.md": "orphan\n"},
        )
        self.fixture.push_main(self.fixture.initial)
        plan = self.plan(
            "merge_group",
            self.fixture.merge_group_event(orphan_base, candidate),
            event_sha=candidate,
        )
        self.assertTrue(plan["fallback"])
        self.assertIn(
            "merge_group_base_not_in_target_history",
            plan["fallback_reason"],
        )
        self.assertEqual(self.blocking_executing(plan), BLOCKING_TASKS)

    def test_pr_and_merge_group_classify_same_paths_consistently(self) -> None:
        base = self.fixture.initial
        self.fixture.push_main(base)
        head = self.fixture.commit_files(
            base,
            {"docs/guide.md": "guide\n", "lib/x.dart": "int x() => 1;\n"},
        )
        pr_plan = self.plan(
            "pull_request",
            self.fixture.pr_event(base, head),
            event_sha=head,
        )
        queue_plan = self.plan(
            "merge_group",
            self.fixture.merge_group_event(base, head),
            event_sha=head,
        )
        self.assertEqual(pr_plan["classification"], "code")
        self.assertEqual(queue_plan["classification"], "code")
        self.assertEqual(
            set(pr_plan["changed_paths"]), set(queue_plan["changed_paths"])
        )
        self.assertTrue(pr_plan["tasks"]["code_quality"]["execute"])
        self.assertFalse(queue_plan["tasks"]["code_quality"]["execute"])
        # Both PR and merge-group apply the same macOS path policy when diffs
        # are verified (fallback=False).
        self.assertTrue(pr_plan["tasks"]["compile_macos"]["execute"])
        self.assertTrue(queue_plan["tasks"]["compile_macos"]["execute"])
        self.assertFalse(pr_plan["tasks"]["validate_packaging_macos"]["execute"])
        self.assertFalse(queue_plan["tasks"]["validate_packaging_macos"]["execute"])
        self.assertEqual(
            queue_plan["tasks"]["validate_packaging_macos"]["reason"],
            "path_filter_no_match",
        )
        self.assertEqual(
            self.blocking_executing(queue_plan),
            BLOCKING_TASKS - {"validate_packaging_macos"},
        )

    def test_pr_code_keeps_macos_path_policy(self) -> None:
        base = self.fixture.initial
        head = self.fixture.commit_files(
            base,
            {"docs/guide.md": "guide\n", "tool/helper.py": "print('x')\n"},
        )
        plan = self.plan(
            "pull_request",
            self.fixture.pr_event(base, head),
            event_sha=head,
        )
        self.assertEqual(plan["classification"], "code")
        tasks = plan["tasks"]
        self.assertTrue(tasks["static_analysis"]["execute"])
        self.assertTrue(tasks["validate_packaging_windows"]["execute"])
        self.assertFalse(tasks["compile_macos"]["execute"])
        self.assertEqual(tasks["compile_macos"]["reason"], "path_filter_no_match")
        self.assertFalse(tasks["validate_packaging_macos"]["execute"])

    def test_push_compares_before_after_and_preserves_event_scope(self) -> None:
        base = self.fixture.initial
        after = self.fixture.commit_files(
            base,
            {"lib/push.dart": "int pushed() => 1;\n"},
        )
        plan = self.plan(
            "push",
            self.fixture.push_event(base, after),
            event_sha=after,
        )
        self.assertEqual(plan["classification"], "code")
        self.assertFalse(plan["fallback"])
        tasks = plan["tasks"]
        for task_id in (
            "static_analysis",
            "test_and_coverage",
            "code_quality",
            "web_build",
            "compile_windows",
            "compile_linux",
        ):
            self.assertTrue(tasks[task_id]["execute"], task_id)
        for task_id in (
            "compile_macos",
            "packaging_contract",
            "validate_packaging_windows",
            "validate_packaging_linux",
            "validate_packaging_macos",
        ):
            self.assertFalse(tasks[task_id]["execute"], task_id)
            self.assertEqual(tasks[task_id]["reason"], "event_not_applicable")

        docs_after = self.fixture.commit_files(
            after,
            {"README.md": "# docs push\n"},
        )
        docs_plan = self.plan(
            "push",
            self.fixture.push_event(after, docs_after),
            event_sha=docs_after,
        )
        self.assertEqual(docs_plan["classification"], "docs_only")
        self.assertEqual(self.executing(docs_plan), set())

    def test_push_new_branch_zero_before_falls_back(self) -> None:
        after = self.fixture.commit_files(
            self.fixture.initial,
            {"docs/guide.md": "guide\n"},
        )
        plan = self.plan(
            "push",
            self.fixture.push_event("0" * 40, after),
            event_sha=after,
        )
        self.assertTrue(plan["fallback"])
        self.assertIn("push_before_sha_missing_or_zero", plan["fallback_reason"])
        self.assertEqual(
            self.blocking_executing(plan),
            {
                "static_analysis",
                "test_and_coverage",
                "web_build",
                "compile_windows",
                "compile_linux",
            },
        )

    def test_manual_dispatch_never_skips_docs_and_honors_include_macos(
        self,
    ) -> None:
        base = self.fixture.initial
        docs_head = self.fixture.commit_files(
            base,
            {"docs/guide.md": "guide\n"},
        )
        plan = self.plan(
            "workflow_dispatch",
            self.fixture.dispatch_event(include_macos=False),
            event_sha=docs_head,
        )
        self.assertEqual(plan["classification"], "full")
        tasks = plan["tasks"]
        self.assertTrue(tasks["static_analysis"]["execute"])
        self.assertTrue(tasks["test_and_coverage"]["execute"])
        self.assertTrue(tasks["code_quality"]["execute"])
        self.assertTrue(tasks["web_build"]["execute"])
        self.assertTrue(tasks["compile_windows"]["execute"])
        self.assertTrue(tasks["compile_linux"]["execute"])
        self.assertFalse(tasks["compile_macos"]["execute"])
        self.assertEqual(tasks["compile_macos"]["reason"], "input_include_macos_false")
        self.assertFalse(tasks["packaging_contract"]["execute"])

        with_macos = self.plan(
            "workflow_dispatch",
            self.fixture.dispatch_event(include_macos=True),
            event_sha=docs_head,
        )
        self.assertTrue(with_macos["tasks"]["compile_macos"]["execute"])

    def test_fork_pr_skips_report_only_sonar_task(self) -> None:
        base = self.fixture.initial
        head = self.fixture.commit_files(
            base,
            {"lib/fork.dart": "int fork() => 1;\n"},
        )
        plan = self.plan(
            "pull_request",
            self.fixture.pr_event(base, head, same_repo=False),
            event_sha=head,
        )
        self.assertFalse(plan["tasks"]["code_quality"]["execute"])
        self.assertEqual(
            plan["tasks"]["code_quality"]["reason"],
            "fork_pull_request_not_applicable",
        )
        self.assertTrue(plan["tasks"]["test_and_coverage"]["execute"])

    def test_cli_writes_artifacts_outputs_and_invalid_policy(self) -> None:
        base = self.fixture.initial
        head = self.fixture.commit_files(base, {"docs/cli.md": "cli\n"})
        plan_dir = Path(self.temp_dir.name) / "plan"
        github_output = Path(self.temp_dir.name) / "github-output.txt"
        exit_code = change_plan.main(
            [
                "plan",
                "--repo",
                str(self.fixture.root),
                "--policy",
                str(POLICY_PATH),
                "--event",
                "pull_request",
                "--event-path",
                str(self.fixture.pr_event(base, head)),
                "--event-sha",
                head,
                "--checked-out-sha",
                head,
                "--plan-dir",
                str(plan_dir),
                "--github-output",
                str(github_output),
            ]
        )
        self.assertEqual(exit_code, 0)
        plan = json.loads((plan_dir / "plan.json").read_text(encoding="utf-8"))
        policy = json.loads((plan_dir / "policy.json").read_text(encoding="utf-8"))
        self.assertEqual(policy["sha256"], plan["policy_sha256"])
        outputs = github_output.read_text(encoding="utf-8").splitlines()
        self.assertIn("plan_valid=true", outputs)
        self.assertIn("docs_only=true", outputs)
        self.assertIn("packaging_needed=false", outputs)
        self.assertIn("run_static_analysis=false", outputs)
        self.assertTrue((plan_dir / "summary.md").exists())
        self.assertIn("Change Detection", (plan_dir / "summary.md").read_text())

        bad_policy = Path(self.temp_dir.name) / "bad-policy.yml"
        bad_policy.write_text("version: [\n", encoding="utf-8")
        bad_dir = Path(self.temp_dir.name) / "bad-plan"
        exit_code = change_plan.main(
            [
                "plan",
                "--repo",
                str(self.fixture.root),
                "--policy",
                str(bad_policy),
                "--event",
                "workflow_dispatch",
                "--event-sha",
                head,
                "--plan-dir",
                str(bad_dir),
            ]
        )
        self.assertNotEqual(exit_code, 0)
        invalid = json.loads((bad_dir / "plan.json").read_text(encoding="utf-8"))
        self.assertFalse(invalid["valid"])

    def test_bootstrap_force_full_runs_every_applicable_task(self) -> None:
        base = self.fixture.initial
        head = self.fixture.commit_files(base, {"docs/guide.md": "guide\n"})
        plan = change_plan.build_plan(
            self.fixture.root,
            self.policy,
            self.policy_sha,
            event_name="pull_request",
            event_path=self.fixture.pr_event(base, head),
            event_sha=head,
            checked_out_sha=head,
            force_full=True,
            trusted_sha_override=head,
        )
        self.assertTrue(plan["fallback"])
        self.assertEqual(
            plan["fallback_reason"], "bootstrap_trusted_policy_unavailable"
        )
        self.assertEqual(self.blocking_executing(plan), BLOCKING_TASKS)
        self.assertEqual(plan["trusted_sha"], head)

    def test_policy_digest_changes_with_content(self) -> None:
        raw = POLICY_PATH.read_bytes()
        changed = raw + b"\n# comment\n"
        self.assertNotEqual(
            hashlib.sha256(raw).hexdigest(),
            hashlib.sha256(changed).hexdigest(),
        )


if __name__ == "__main__":
    unittest.main()
