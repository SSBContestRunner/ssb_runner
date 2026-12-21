"""Unit tests for tool/ci/recover_macos_runner.py."""

from __future__ import annotations

import contextlib
import io
import json
import tempfile
import unittest
from collections.abc import Mapping
from pathlib import Path
from typing import Any
from urllib.error import HTTPError, URLError
from urllib.parse import urlunparse

import recover_macos_runner as rmr

REPO = "SSBContestRunner/ssb_runner"
WORKFLOW_ID = 4242
RUN_ID = 5000
ATTEMPT = 1
BRANCH = "release/v0.5.0"
HEAD_SHA = "abc1234567890"
JOB_ID = 9001
UNACQUIRED_MESSAGE = (
    "The job was not acquired by Runner of type hosted even after multiple attempts"
)


class _FakeOpenerResponse:
    def __init__(
        self,
        payload: Any,
        *,
        status: int = 200,
        headers: Mapping[str, str] | None = None,
    ) -> None:
        if isinstance(payload, bytes):
            self._body = payload
        else:
            self._body = json.dumps(payload).encode("utf-8")
        self.status = status
        self.headers = dict(headers or {})

    def read(self) -> bytes:
        return self._body

    def __enter__(self) -> _FakeOpenerResponse:
        return self

    def __exit__(self, *_args: object) -> None:
        return None


class _FakeApi:
    def __init__(
        self,
        routes: Mapping[str, Any],
        *,
        post_result: Any = None,
    ) -> None:
        self._routes = dict(routes)
        self._post_result = post_result
        self.calls: list[tuple[str, str, dict[str, str]]] = []

    def get(
        self,
        path: str,
        params: Mapping[str, str] | None = None,
    ) -> rmr.ApiResponse:
        query = dict(params or {})
        self.calls.append(("GET", path, query))
        route = self._routes.get(path)
        if route is None:
            raise AssertionError(f"Unexpected GET {path} with {query}")
        result = route(query) if callable(route) else route
        if isinstance(result, Exception):
            raise result
        return result

    def post(
        self,
        path: str,
        payload: Mapping[str, Any] | None = None,
    ) -> rmr.ApiResponse:
        del payload
        self.calls.append(("POST", path, {}))
        result = self._post_result
        if result is None:
            return rmr.ApiResponse(status=rmr.RERUN_CREATED_STATUS, data=None)
        if callable(result):
            result = result(path)
        if isinstance(result, Exception):
            raise result
        return result


def _runs_path(workflow_id: int = WORKFLOW_ID) -> str:
    return f"/repos/{REPO}/actions/workflows/{workflow_id}/runs"


def _run_path(run_id: int = RUN_ID) -> str:
    return f"/repos/{REPO}/actions/runs/{run_id}"


def _jobs_path(run_id: int = RUN_ID, attempt: int = ATTEMPT) -> str:
    return f"/repos/{REPO}/actions/runs/{run_id}/attempts/{attempt}/jobs"


def _annotations_path(job_id: int = JOB_ID) -> str:
    return f"/repos/{REPO}/check-runs/{job_id}/annotations"


def _pull_path(number: int) -> str:
    return f"/repos/{REPO}/pulls/{number}"


def _rerun_path(run_id: int = RUN_ID) -> str:
    return f"/repos/{REPO}/actions/runs/{run_id}/rerun-failed-jobs"


def _job(
    job_id: int,
    name: str,
    *,
    conclusion: str = "success",
    steps: list[dict[str, Any]] | None = None,
    runner_name: str | None = None,
) -> dict[str, Any]:
    job: dict[str, Any] = {
        "id": job_id,
        "name": name,
        "conclusion": conclusion,
        "steps": list(steps or []),
    }
    if runner_name is not None:
        job["runner_name"] = runner_name
    return job


def _unacquired_job(job_id: int, name: str) -> dict[str, Any]:
    return _job(job_id, name, conclusion="cancelled")


def _fingerprint_annotation() -> dict[str, str]:
    return {"message": UNACQUIRED_MESSAGE}


def _runs_response(runs: list[dict[str, Any]]) -> rmr.ApiResponse:
    return rmr.ApiResponse(status=200, data={"workflow_runs": runs})


def _jobs_response(jobs: list[dict[str, Any]]) -> rmr.ApiResponse:
    return rmr.ApiResponse(
        status=200,
        data={"total_count": len(jobs), "jobs": jobs},
    )


def _base_routes(
    jobs: list[dict[str, Any]] | None = None,
    *,
    annotations: Mapping[int, list[dict[str, Any]]] | None = None,
    run_detail: dict[str, Any] | None = None,
    event: str = "push",
    branch: str = BRANCH,
    workflow_id: int = WORKFLOW_ID,
    run_id: int = RUN_ID,
    attempt: int = ATTEMPT,
    newer_run_id: int | None = None,
    extra_runs: list[dict[str, Any]] | None = None,
) -> dict[str, Any]:
    runs = [{"id": run_id, "head_branch": branch, "event": event}]
    if newer_run_id is not None:
        runs.append({"id": newer_run_id, "head_branch": branch, "event": event})
    if extra_runs:
        runs.extend(extra_runs)
    routes: dict[str, Any] = {_runs_path(workflow_id): _runs_response(runs)}
    if jobs is not None:
        routes[_jobs_path(run_id, attempt)] = _jobs_response(jobs)
    for job_id, items in (annotations or {}).items():
        routes[_annotations_path(job_id)] = rmr.ApiResponse(status=200, data=items)
    if run_detail is not None:
        routes[_run_path(run_id)] = rmr.ApiResponse(status=200, data=run_detail)
    return routes


class RecoverMacosRunnerTests(unittest.TestCase):
    def setUp(self) -> None:
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._tmp.cleanup)
        self.root = Path(self._tmp.name)
        self.summary_path = self.root / "summary.md"

    def _env(self, **overrides: str) -> dict[str, str]:
        env = {
            "GITHUB_REPOSITORY": REPO,
            "GITHUB_TOKEN": "test-token",
            "WORKFLOW_CONCLUSION": "failure",
            "WORKFLOW_RUN_ID": str(RUN_ID),
            "WORKFLOW_RUN_ATTEMPT": str(ATTEMPT),
            "WORKFLOW_HEAD_BRANCH": BRANCH,
            "WORKFLOW_HEAD_SHA": HEAD_SHA,
            "WORKFLOW_EVENT": "push",
            "WORKFLOW_ID": str(WORKFLOW_ID),
            "GITHUB_STEP_SUMMARY": str(self.summary_path),
        }
        env.update(overrides)
        return env

    def _invoke(
        self,
        api: Any,
        *,
        env: Mapping[str, str] | None = None,
        sleeps: list[float] | None = None,
        max_attempts: int = 3,
        backoff_seconds: int = 60,
    ) -> tuple[
        int,
        str,
        str,
        list[float],
        list[tuple[str, str, dict[str, str]]],
    ]:
        active_env = dict(env or self._env())
        recorded_sleeps = sleeps if sleeps is not None else []
        stdout = io.StringIO()
        with contextlib.redirect_stdout(stdout):
            code = rmr.run_recovery(
                env=active_env,
                api_client=api,
                sleep_fn=recorded_sleeps.append,
                max_attempts=max_attempts,
                backoff_seconds=backoff_seconds,
            )
        summary = ""
        if self.summary_path.exists():
            summary = self.summary_path.read_text(encoding="utf-8")
        return code, stdout.getvalue(), summary, recorded_sleeps, api.calls

    def test_unacquired_macos_jobs_in_all_workflows_trigger_rerun(self) -> None:
        cases = [
            ("CI", JOB_ID, "Compile (macos)"),
            ("Packaging Verification", JOB_ID + 1, "Validate packaging (macos)"),
            ("Release Desktop", JOB_ID + 2, "Package (macos)"),
        ]
        for index, (workflow_name, job_id, job_name) in enumerate(cases):
            with self.subTest(workflow=workflow_name):
                self.summary_path.unlink(missing_ok=True)
                workflow_id = WORKFLOW_ID + index
                run_id = RUN_ID + index
                jobs = [
                    _job(
                        job_id - 1,
                        "Other job",
                        conclusion="success",
                        steps=[{"name": "Run"}],
                    ),
                    _unacquired_job(job_id, job_name),
                    _job(job_id + 1, "Release", conclusion="skipped"),
                ]
                routes = _base_routes(
                    jobs,
                    annotations={job_id: [_fingerprint_annotation()]},
                    workflow_id=workflow_id,
                    run_id=run_id,
                )
                api = _FakeApi(routes)
                env = self._env(
                    WORKFLOW_ID=str(workflow_id),
                    WORKFLOW_RUN_ID=str(run_id),
                )

                code, out, summary, sleeps, calls = self._invoke(api, env=env)

                self.assertEqual(code, 0)
                self.assertEqual(sleeps, [60])
                self.assertIn(("POST", _rerun_path(run_id), {}), calls)
                self.assertIn(rmr.OUTCOME_RERUN_TRIGGERED, summary)
                self.assertIn(job_name, summary)
                self.assertIn(f"Run ID: `{run_id}`", summary)
                self.assertIn(f"Attempt: `{ATTEMPT}`", summary)
                self.assertEqual(summary, out)

    def test_attempt_limit_short_circuits_without_api_calls(self) -> None:
        api = _FakeApi({})
        env = self._env(WORKFLOW_RUN_ATTEMPT="3")

        code, _out, summary, sleeps, calls = self._invoke(api, env=env)

        self.assertEqual(code, 0)
        self.assertEqual(calls, [])
        self.assertEqual(sleeps, [])
        self.assertIn(rmr.OUTCOME_MAX_ATTEMPTS, summary)

    def test_success_conclusion_is_skipped_without_api_calls(self) -> None:
        api = _FakeApi({})
        env = self._env(WORKFLOW_CONCLUSION="success")

        code, _out, summary, sleeps, calls = self._invoke(api, env=env)

        self.assertEqual(code, 0)
        self.assertEqual(calls, [])
        self.assertEqual(sleeps, [])
        self.assertIn(rmr.OUTCOME_NOT_RECOVERABLE, summary)

    def test_newer_run_on_same_branch_and_event_blocks_rerun(self) -> None:
        routes = _base_routes(
            [_unacquired_job(JOB_ID, "Validate packaging (macos)")],
            annotations={JOB_ID: [_fingerprint_annotation()]},
            newer_run_id=RUN_ID + 1,
        )
        api = _FakeApi(routes)

        code, _out, summary, sleeps, calls = self._invoke(api)

        self.assertEqual(code, 0)
        self.assertEqual(sleeps, [])
        self.assertIn(rmr.OUTCOME_SUPERSEDED, summary)
        self.assertEqual([call[:2] for call in calls], [("GET", _runs_path())])

    def test_newer_run_on_other_branch_or_event_does_not_block(self) -> None:
        routes = _base_routes(
            [_unacquired_job(JOB_ID, "Validate packaging (macos)")],
            annotations={JOB_ID: [_fingerprint_annotation()]},
            extra_runs=[
                {"id": RUN_ID + 1, "head_branch": "main", "event": "push"},
                {
                    "id": RUN_ID + 2,
                    "head_branch": BRANCH,
                    "event": "pull_request",
                },
            ],
        )
        api = _FakeApi(routes)

        code, _out, summary, sleeps, _calls = self._invoke(api)

        self.assertEqual(code, 0)
        self.assertEqual(sleeps, [60])
        self.assertIn(rmr.OUTCOME_RERUN_TRIGGERED, summary)

    def test_pull_request_closed_or_moved_blocks_rerun(self) -> None:
        cases = [
            (
                "closed via pr api",
                {
                    "pull_requests": [
                        {"number": 163, "head": {"sha": HEAD_SHA}},
                    ]
                },
                {"state": "closed", "head": {"sha": HEAD_SHA}},
            ),
            (
                "moved head",
                {
                    "pull_requests": [
                        {"number": 163, "head": {"sha": HEAD_SHA}},
                    ]
                },
                {"state": "open", "head": {"sha": "moved-sha"}},
            ),
            (
                "closed inline",
                {
                    "pull_requests": [
                        {
                            "number": 163,
                            "state": "closed",
                            "head": {"sha": HEAD_SHA},
                        },
                    ]
                },
                None,
            ),
            (
                "no pull request",
                {"pull_requests": []},
                None,
            ),
        ]
        for label, run_detail, pr_detail in cases:
            with self.subTest(case=label):
                self.summary_path.unlink(missing_ok=True)
                routes = _base_routes(
                    event="pull_request",
                    run_detail=run_detail,
                )
                if pr_detail is not None:
                    routes[_pull_path(163)] = rmr.ApiResponse(
                        status=200,
                        data=pr_detail,
                    )
                api = _FakeApi(routes)
                env = self._env(WORKFLOW_EVENT="pull_request")

                code, _out, summary, sleeps, calls = self._invoke(api, env=env)

                self.assertEqual(code, 0)
                self.assertEqual(sleeps, [])
                self.assertIn(rmr.OUTCOME_PR_DRIFT, summary)
                self.assertFalse(any(call[0] == "POST" for call in calls))

    def test_open_pull_request_with_matching_head_allows_rerun(self) -> None:
        routes = _base_routes(
            [_unacquired_job(JOB_ID, "Compile (macos)")],
            annotations={JOB_ID: [_fingerprint_annotation()]},
            event="pull_request",
            run_detail={
                "pull_requests": [
                    {"number": 163, "head": {"sha": HEAD_SHA}},
                ]
            },
        )
        routes[_pull_path(163)] = rmr.ApiResponse(
            status=200,
            data={"state": "open", "head": {"sha": HEAD_SHA}},
        )
        api = _FakeApi(routes)
        env = self._env(WORKFLOW_EVENT="pull_request")

        code, _out, summary, sleeps, calls = self._invoke(api, env=env)

        self.assertEqual(code, 0)
        self.assertEqual(sleeps, [60])
        self.assertIn(rmr.OUTCOME_RERUN_TRIGGERED, summary)
        self.assertIn(("POST", _rerun_path(), {}), calls)

    def test_real_job_failure_blocks_rerun(self) -> None:
        for conclusion in ("failure", "timed_out", "action_required"):
            with self.subTest(conclusion=conclusion):
                self.summary_path.unlink(missing_ok=True)
                jobs = [
                    _job(
                        JOB_ID - 1,
                        "Test & Coverage",
                        conclusion=conclusion,
                        steps=[{"name": "Run tests"}],
                    ),
                    _unacquired_job(JOB_ID, "Validate packaging (macos)"),
                ]
                routes = _base_routes(
                    jobs,
                    annotations={JOB_ID: [_fingerprint_annotation()]},
                )
                api = _FakeApi(routes)

                code, _out, summary, sleeps, calls = self._invoke(api)

                self.assertEqual(code, 0)
                self.assertEqual(sleeps, [])
                self.assertIn(rmr.OUTCOME_REAL_FAILURE, summary)
                self.assertIn("Test & Coverage", summary)
                self.assertFalse(any(call[0] == "POST" for call in calls))
                self.assertNotIn(
                    (
                        "GET",
                        _annotations_path(JOB_ID),
                        {
                            "per_page": "100",
                            "page": "1",
                        },
                    ),
                    calls,
                )

    def test_ci_gate_failure_with_unacquired_macos_job_triggers_rerun(self) -> None:
        jobs = [
            _job(
                JOB_ID - 1,
                "Quality / Test & Coverage",
                conclusion="success",
                steps=[{"name": "Run tests"}],
            ),
            _unacquired_job(JOB_ID, "Compile / Compile (macos)"),
            _job(
                JOB_ID + 1,
                "CI Gate",
                conclusion="failure",
                steps=[{"name": "Enforce CI Gate"}],
            ),
        ]
        api = _FakeApi(
            _base_routes(
                jobs,
                annotations={JOB_ID: [_fingerprint_annotation()]},
            )
        )

        code, _out, summary, sleeps, calls = self._invoke(api)

        self.assertEqual(code, 0)
        self.assertEqual(sleeps, [60])
        self.assertIn(rmr.OUTCOME_RERUN_TRIGGERED, summary)
        self.assertIn("Compile / Compile (macos)", summary)
        self.assertIn(("POST", _rerun_path(), {}), calls)

    def test_standalone_ci_gate_failure_blocks_rerun(self) -> None:
        jobs = [
            _job(
                JOB_ID,
                "CI Gate",
                conclusion="failure",
                steps=[{"name": "Enforce CI Gate"}],
            ),
        ]
        api = _FakeApi(_base_routes(jobs))

        code, _out, summary, sleeps, calls = self._invoke(api)

        self.assertEqual(code, 0)
        self.assertEqual(sleeps, [])
        self.assertIn(rmr.OUTCOME_REAL_FAILURE, summary)
        self.assertIn("CI Gate", summary)
        self.assertFalse(any(call[0] == "POST" for call in calls))

    def test_real_failure_with_ci_gate_and_unacquired_macos_blocks_rerun(self) -> None:
        jobs = [
            _job(
                JOB_ID - 1,
                "Quality / Test & Coverage",
                conclusion="failure",
                steps=[{"name": "Run tests"}],
            ),
            _unacquired_job(
                JOB_ID, "Packaging Verification / Validate packaging (macos)"
            ),
            _job(
                JOB_ID + 1,
                "CI Gate",
                conclusion="failure",
                steps=[{"name": "Enforce CI Gate"}],
            ),
        ]
        api = _FakeApi(
            _base_routes(
                jobs,
                annotations={JOB_ID: [_fingerprint_annotation()]},
            )
        )

        code, _out, summary, sleeps, calls = self._invoke(api)

        self.assertEqual(code, 0)
        self.assertEqual(sleeps, [])
        self.assertIn(rmr.OUTCOME_REAL_FAILURE, summary)
        self.assertIn("Quality / Test & Coverage", summary)
        self.assertIn("CI Gate", summary)
        self.assertFalse(any(call[0] == "POST" for call in calls))
        self.assertNotIn(
            (
                "GET",
                _annotations_path(JOB_ID),
                {
                    "per_page": "100",
                    "page": "1",
                },
            ),
            calls,
        )

    def test_ci_gate_timeout_with_unacquired_macos_blocks_rerun(self) -> None:
        jobs = [
            _unacquired_job(JOB_ID, "Compile / Compile (macos)"),
            _job(
                JOB_ID + 1,
                "CI Gate",
                conclusion="timed_out",
                steps=[{"name": "Enforce CI Gate"}],
            ),
        ]
        api = _FakeApi(
            _base_routes(
                jobs,
                annotations={JOB_ID: [_fingerprint_annotation()]},
            )
        )

        code, _out, summary, sleeps, calls = self._invoke(api)

        self.assertEqual(code, 0)
        self.assertEqual(sleeps, [])
        self.assertIn(rmr.OUTCOME_REAL_FAILURE, summary)
        self.assertIn("CI Gate", summary)
        self.assertFalse(any(call[0] == "POST" for call in calls))

    def test_merge_group_event_is_skipped_without_api_calls(self) -> None:
        api = _FakeApi({})
        env = self._env(WORKFLOW_EVENT="merge_group")

        code, _out, summary, sleeps, calls = self._invoke(api, env=env)

        self.assertEqual(code, 0)
        self.assertEqual(calls, [])
        self.assertEqual(sleeps, [])
        self.assertIn(rmr.OUTCOME_UNRECOVERABLE_EVENT, summary)

    def test_ci_gate_success_after_in_run_retry_skips_rerun(self) -> None:
        jobs = [
            _unacquired_job(JOB_ID, "Compile / Compile (macos)"),
            _job(
                JOB_ID + 1,
                "Compile / Compile (macos) retry",
                conclusion="success",
                steps=[{"name": "Build macOS runner"}],
            ),
            _job(
                JOB_ID + 2,
                "CI Gate",
                conclusion="success",
                steps=[{"name": "Enforce CI Gate"}],
            ),
        ]
        api = _FakeApi(_base_routes(jobs))
        env = self._env(WORKFLOW_CONCLUSION="cancelled")

        code, _out, summary, sleeps, calls = self._invoke(api, env=env)

        self.assertEqual(code, 0)
        self.assertEqual(sleeps, [])
        self.assertIn(rmr.OUTCOME_ALREADY_PASSED, summary)
        self.assertFalse(any(call[0] == "POST" for call in calls))

    def test_cancelled_job_after_start_blocks_rerun(self) -> None:
        cases = [
            (
                "steps",
                _job(
                    JOB_ID,
                    "Compile (macos)",
                    conclusion="cancelled",
                    steps=[{"name": "Checkout"}],
                ),
            ),
            (
                "runner name",
                _job(
                    JOB_ID,
                    "Compile (macos)",
                    conclusion="cancelled",
                    runner_name="macos-latest",
                ),
            ),
        ]
        for label, job in cases:
            with self.subTest(case=label):
                self.summary_path.unlink(missing_ok=True)
                api = _FakeApi(_base_routes([job]))

                code, _out, summary, sleeps, calls = self._invoke(api)

                self.assertEqual(code, 0)
                self.assertEqual(sleeps, [])
                self.assertIn(rmr.OUTCOME_CANCELLED_AFTER_START, summary)
                self.assertIn("Compile (macos)", summary)
                self.assertFalse(any(call[0] == "POST" for call in calls))

    def test_cancelled_job_without_annotation_is_skipped(self) -> None:
        cases = [
            ("empty", []),
            (
                "other notice",
                [
                    {
                        "message": (
                            "Due to capacity constraints, jobs targeting macOS "
                            "arm64 runners may experience longer queue times."
                        )
                    }
                ],
            ),
        ]
        for label, annotation_items in cases:
            with self.subTest(case=label):
                self.summary_path.unlink(missing_ok=True)
                job = _unacquired_job(JOB_ID, "Validate packaging (macos)")
                routes = _base_routes(
                    [job],
                    annotations={JOB_ID: annotation_items},
                )
                api = _FakeApi(routes)

                code, _out, summary, sleeps, calls = self._invoke(api)

                self.assertEqual(code, 0)
                self.assertEqual(sleeps, [])
                self.assertIn(rmr.OUTCOME_MISSING_ANNOTATION, summary)
                self.assertIn("Validate packaging (macos)", summary)
                self.assertFalse(any(call[0] == "POST" for call in calls))

    def test_mixed_cancellation_reasons_blocks_rerun(self) -> None:
        jobs = [
            _unacquired_job(JOB_ID, "Validate packaging (macos)"),
            _unacquired_job(JOB_ID + 1, "Compile (macos)"),
        ]
        routes = _base_routes(
            jobs,
            annotations={
                JOB_ID: [_fingerprint_annotation()],
                JOB_ID + 1: [],
            },
        )
        api = _FakeApi(routes)

        code, _out, summary, sleeps, calls = self._invoke(api)

        self.assertEqual(code, 0)
        self.assertEqual(sleeps, [])
        self.assertIn(rmr.OUTCOME_MIXED, summary)
        self.assertIn("Validate packaging (macos)", summary)
        self.assertIn("Compile (macos)", summary)
        self.assertFalse(any(call[0] == "POST" for call in calls))

    def test_no_unacquired_cancelled_jobs_is_skipped(self) -> None:
        jobs = [
            _job(
                JOB_ID,
                "Static Analysis",
                conclusion="success",
                steps=[{"name": "Analyze"}],
            ),
            _job(JOB_ID + 1, "Release", conclusion="skipped"),
        ]
        api = _FakeApi(_base_routes(jobs))

        code, _out, summary, sleeps, calls = self._invoke(api)

        self.assertEqual(code, 0)
        self.assertEqual(sleeps, [])
        self.assertIn(rmr.OUTCOME_NO_CANDIDATES, summary)
        self.assertFalse(any(call[0] == "POST" for call in calls))

    def test_jobs_pagination_follows_link_header(self) -> None:
        first_page = [_job(1000 + i, f"Job {i}") for i in range(100)]
        candidate = _unacquired_job(JOB_ID, "Validate packaging (macos)")
        next_link = (
            f"<https://api.github.com/repos/{REPO}/actions/runs/{RUN_ID}/"
            f'attempts/{ATTEMPT}/jobs?per_page=100&page=2>; rel="next"'
        )

        def jobs_route(query: Mapping[str, str]) -> rmr.ApiResponse:
            page = query.get("page")
            if page == "1":
                return rmr.ApiResponse(
                    status=200,
                    data={"total_count": 101, "jobs": first_page},
                    headers={"Link": next_link},
                )
            if page == "2":
                return rmr.ApiResponse(
                    status=200,
                    data={"total_count": 101, "jobs": [candidate]},
                )
            raise AssertionError(f"Unexpected page {page}")

        routes = _base_routes(
            annotations={JOB_ID: [_fingerprint_annotation()]},
        )
        routes[_jobs_path()] = jobs_route
        api = _FakeApi(routes)

        code, _out, summary, sleeps, calls = self._invoke(api)

        self.assertEqual(code, 0)
        self.assertEqual(sleeps, [60])
        self.assertIn(rmr.OUTCOME_RERUN_TRIGGERED, summary)
        jobs_calls = [call for call in calls if call[1] == _jobs_path()]
        self.assertEqual(
            [call[2]["page"] for call in jobs_calls],
            ["1", "2"],
        )
        self.assertEqual(jobs_calls[0][2]["per_page"], "100")

    def test_jobs_pagination_falls_back_to_total_count(self) -> None:
        first_page = [_job(1000 + i, f"Job {i}") for i in range(100)]
        candidate = _unacquired_job(JOB_ID, "Compile (macos)")

        def jobs_route(query: Mapping[str, str]) -> rmr.ApiResponse:
            page = query.get("page")
            if page == "1":
                return rmr.ApiResponse(
                    status=200,
                    data={"total_count": 101, "jobs": first_page},
                )
            if page == "2":
                return rmr.ApiResponse(
                    status=200,
                    data={"total_count": 101, "jobs": [candidate]},
                )
            raise AssertionError(f"Unexpected page {page}")

        routes = _base_routes(
            annotations={JOB_ID: [_fingerprint_annotation()]},
        )
        routes[_jobs_path()] = jobs_route
        api = _FakeApi(routes)

        code, _out, summary, sleeps, calls = self._invoke(api)

        self.assertEqual(code, 0)
        self.assertEqual(sleeps, [60])
        self.assertIn(rmr.OUTCOME_RERUN_TRIGGERED, summary)
        jobs_calls = [call for call in calls if call[1] == _jobs_path()]
        self.assertEqual([call[2]["page"] for call in jobs_calls], ["1", "2"])

    def test_rerun_rejected_statuses_are_graceful(self) -> None:
        for status in (403, 409, 422):
            with self.subTest(status=status):
                self.summary_path.unlink(missing_ok=True)
                job = _unacquired_job(JOB_ID, "Validate packaging (macos)")
                routes = _base_routes(
                    [job],
                    annotations={JOB_ID: [_fingerprint_annotation()]},
                )

                def post_failure(
                    path: str,
                    status_code: int = status,
                ) -> rmr.ApiResponse:
                    raise rmr.GitHubApiError(path, status_code, "rejected")

                api = _FakeApi(routes, post_result=post_failure)

                code, _out, summary, sleeps, _calls = self._invoke(api)

                self.assertEqual(code, 0)
                self.assertEqual(sleeps, [60])
                self.assertIn(rmr.OUTCOME_RERUN_REJECTED, summary)
                self.assertIn(f"HTTP {status}", summary)

    def test_rerun_server_error_raises_explicit_error(self) -> None:
        job = _unacquired_job(JOB_ID, "Validate packaging (macos)")
        routes = _base_routes(
            [job],
            annotations={JOB_ID: [_fingerprint_annotation()]},
        )

        def post_failure(path: str) -> rmr.ApiResponse:
            raise rmr.GitHubApiError(path, 500, "server error")

        api = _FakeApi(routes, post_result=post_failure)

        with self.assertRaises(rmr.RecoveryError) as ctx:
            self._invoke(api)
        self.assertIn("HTTP 500", str(ctx.exception))

    def test_parse_context_rejects_invalid_repository_and_attempt(self) -> None:
        with self.assertRaises(rmr.RecoveryError):
            rmr.parse_context(self._env(GITHUB_REPOSITORY="invalid"))
        with self.assertRaises(rmr.RecoveryError):
            rmr.parse_context(self._env(WORKFLOW_RUN_ATTEMPT="abc"))
        with self.assertRaises(rmr.RecoveryError):
            rmr.parse_context(self._env(WORKFLOW_CONCLUSION=""))

    def test_api_client_sends_authenticated_request_and_decodes_json(self) -> None:
        captured: list[tuple[Any, float]] = []

        def opener(req: Any, timeout: float = 30) -> _FakeOpenerResponse:
            captured.append((req, timeout))
            return _FakeOpenerResponse(
                {"ok": True},
                status=201,
                headers={"Link": '<https://example.test>; rel="next"'},
            )

        client = rmr.GitHubApiClient("secret", opener=opener)
        response = client.post(
            "/repos/o/r/actions/runs/1/rerun-failed-jobs",
            payload={"a": 1},
        )

        self.assertEqual(response.status, 201)
        self.assertEqual(response.data, {"ok": True})
        request, timeout = captured[0]
        self.assertEqual(timeout, rmr.HTTP_TIMEOUT_SECONDS)
        self.assertEqual(request.get_method(), "POST")
        self.assertEqual(request.get_header("Authorization"), "Bearer secret")
        self.assertEqual(request.get_header("Content-type"), "application/json")
        self.assertIn("api.github.com", request.full_url)
        self.assertEqual(json.loads(request.data.decode("utf-8")), {"a": 1})

    def test_api_client_encodes_sorted_query_params(self) -> None:
        captured: list[Any] = []

        def opener(req: Any, timeout: float = 30) -> _FakeOpenerResponse:
            del timeout
            captured.append(req)
            return _FakeOpenerResponse([])

        client = rmr.GitHubApiClient("secret", opener=opener)
        client.get("/repos/o/r/x", {"b": "2", "a": "1"})

        self.assertTrue(captured[0].full_url.endswith("?a=1&b=2"))

    def test_api_client_maps_http_and_url_errors(self) -> None:
        def http_error_opener(req: Any, timeout: float = 30) -> Any:
            del timeout
            raise HTTPError(req.full_url, 500, "Server Error", {}, io.BytesIO(b"boom"))

        client = rmr.GitHubApiClient("token", opener=http_error_opener)
        with self.assertRaises(rmr.GitHubApiError) as ctx:
            client.get("/repos/o/r/x")
        self.assertEqual(ctx.exception.status, 500)
        self.assertIn("boom", str(ctx.exception))

        def url_error_opener(req: Any, timeout: float = 30) -> Any:
            del req, timeout
            raise URLError("dns failure")

        client = rmr.GitHubApiClient("token", opener=url_error_opener)
        with self.assertRaises(rmr.RecoveryError):
            client.get("/repos/o/r/x")

    def test_api_client_rejects_non_https_base_url(self) -> None:
        cleartext_api_url = urlunparse(("http", "api.github.com", "", "", "", ""))
        with self.assertRaises(rmr.RecoveryError):
            rmr.GitHubApiClient(
                "token",
                api_base_url=cleartext_api_url,
            )

    def test_arg_parser_defaults_and_overrides(self) -> None:
        parser = rmr.build_arg_parser()
        defaults = parser.parse_args([])
        self.assertEqual(defaults.max_attempts, rmr.DEFAULT_MAX_ATTEMPTS)
        self.assertEqual(defaults.backoff_seconds, rmr.DEFAULT_BACKOFF_SECONDS)
        custom = parser.parse_args(["--max-attempts", "2", "--backoff-seconds", "5"])
        self.assertEqual(custom.max_attempts, 2)
        self.assertEqual(custom.backoff_seconds, 5)


if __name__ == "__main__":
    unittest.main()
