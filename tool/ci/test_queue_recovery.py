"""Exercise the actual workflow recovery steps without contacting GitHub."""

import json
import os
import shutil
import subprocess
import sys
import tempfile
import textwrap
import unittest
from pathlib import Path

WORKFLOWS = Path(__file__).resolve().parents[2] / ".github/workflows"


def script(file: str, start: str, end: str) -> str:
    source = (WORKFLOWS / file).read_text(encoding="utf-8")
    return textwrap.dedent(source.split(start, 1)[1].split(end, 1)[0])


class QueueRecoveryTest(unittest.TestCase):
    def test_cleanup_uses_documented_endpoint(self) -> None:
        cleanup = (WORKFLOWS / "merge-queue-cleanup.yml").read_text(encoding="utf-8")
        self.assertIn("/actions/workflows/ci.yml/runs", cleanup)
        self.assertIn('{run_id}/cancel"', cleanup)
        self.assertNotIn("/cancellation", cleanup)
        self.assertNotIn("exc.code in {404, 409}", cleanup)

    @unittest.skipUnless(shutil.which("jq") and shutil.which("bash"), "needs jq/bash")
    def test_gate_checks_runner_and_retry_identity(self) -> None:
        for group, name, task in [
            ("compile", "Compile / Compile (macos)", "compile_macos"),
            (
                "packaging",
                "Packaging Verification / Validate packaging (macos)",
                "validate_packaging_macos",
            ),
        ]:
            with self.subTest(group=group):
                self.check_group(group, name, task)

    def check_group(self, group: str, name: str, task: str) -> None:
        verify = script(
            "ci.yml", "- name: Verify runner acquisition", "- name: Enforce CI Gate"
        ).split("run: |", 1)[1]
        fake_api = """
        gh() {
          case "$2" in
            */actions/runs/42/jobs*) echo "$JOBS" ;;
            */check-runs/123/annotations) echo "$ANNOTATIONS" ;;
            *) return 1 ;;
          esac
        }
        """
        primary = dict(
            name=name,
            id=123,
            conclusion="cancelled",
            runner_id=0,
            steps=[],
            run_attempt=1,
        )
        retry = dict(name=name + " retry", conclusion="success", run_attempt=1)
        with tempfile.TemporaryDirectory() as directory:
            file = Path(directory) / group / "results.json"
            file.parent.mkdir()
            env = dict(
                PATH=os.environ["PATH"],
                GITHUB_RUN_ATTEMPT="1",
                TASK_IDS=task,
                GITHUB_REPOSITORY="example/project",
                GITHUB_RUN_ID="42",
                GITHUB_SHA="candidate",
                CI_GROUP_RESULTS_DIR=directory,
                ANNOTATIONS=json.dumps(
                    [{"message": "The job was not acquired by Runner of type hosted"}]
                ),
            )

            producer = script(
                group + ".yml", "results=$(python3 - <<'PY'", "\n          PY"
            )
            env["TASK_" + task.upper()] = "abandoned"
            env["TASK_" + task.upper() + "_RETRY"] = "success"
            subprocess.run(
                [sys.executable, "-c", producer],
                env=env,
                cwd=directory,
                capture_output=True,
                check=True,
            )
            report = Path(directory) / "ci-group-results/results.json"
            manifest = json.loads(report.read_text(encoding="utf-8"))
            # Preserve the original Gate's two fields for staged upgrades.
            self.assertEqual(manifest["tasks"], {task: "success"})
            self.assertEqual(manifest["recovered"], [task])

            def accepted() -> bool:
                file.write_text(json.dumps(manifest), encoding="utf-8")
                env["JOBS"] = json.dumps({"jobs": [primary, retry]})
                return (
                    subprocess.run(
                        ["bash", "-c", fake_api + verify],
                        env=env,
                        capture_output=True,
                        check=False,
                    ).returncode
                    == 0
                )

            self.assertTrue(accepted(), group)
            for key in ("sha", "run_id", "attempt", "schema_version", "recovered"):
                original = manifest[key]
                manifest[key] = "wrong"
                self.assertFalse(accepted(), key)
                manifest[key] = original
            retry["conclusion"] = "failure"
            self.assertFalse(accepted())
            retry["conclusion"] = "success"
            primary["runner_id"] = 1
            self.assertFalse(accepted())
            primary["runner_id"] = 0
            env["ANNOTATIONS"] = "[]"
            self.assertFalse(accepted())
