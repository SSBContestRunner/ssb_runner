"""Recover GitHub Actions runs blocked by macOS runner acquisition timeouts.

The script is invoked from a ``workflow_run`` event on the default branch. It
only triggers ``rerun-failed-jobs`` when every failed or cancelled job is a
hosted macOS job that was cancelled before acquiring a runner, so real build,
test or packaging failures are never retried.
"""

from __future__ import annotations

import argparse
import json
import os
import sys
import time
from collections.abc import Callable, Mapping
from dataclasses import dataclass, field
from typing import Any
from urllib.error import HTTPError, URLError
from urllib.parse import urlencode
from urllib.request import Request, urlopen

DEFAULT_API_BASE_URL = "https://api.github.com"
HTTP_TIMEOUT_SECONDS = 30
DEFAULT_BACKOFF_SECONDS = 60
DEFAULT_MAX_ATTEMPTS = 3
PER_PAGE = 100
FRESHNESS_RUNS_PER_PAGE = 20
MAX_PAGES = 100

UNACQUIRED_ANNOTATION = "The job was not acquired by Runner of type hosted"
RECOVERABLE_CONCLUSIONS = frozenset({"failure", "cancelled"})
REAL_FAILURE_CONCLUSIONS = frozenset({"failure", "timed_out", "action_required"})
CONSEQUENTIAL_GATE_JOB_NAMES = frozenset({"CI Gate"})
RERUN_REJECTED_STATUSES = frozenset({403, 409, 422})
RERUN_CREATED_STATUS = 201

OUTCOME_RERUN_TRIGGERED = "rerun_triggered"
OUTCOME_RERUN_REJECTED = "rerun_request_rejected"
OUTCOME_NOT_RECOVERABLE = "not_failure_or_cancelled"
OUTCOME_UNRECOVERABLE_EVENT = "event_not_recoverable"
OUTCOME_ALREADY_PASSED = "gate_already_passed"
OUTCOME_MAX_ATTEMPTS = "max_attempts_reached"
OUTCOME_SUPERSEDED = "superseded_by_newer_run"
OUTCOME_PR_DRIFT = "pr_closed_or_moved"
OUTCOME_REAL_FAILURE = "has_real_job_failure"
OUTCOME_CANCELLED_AFTER_START = "cancelled_after_start"
OUTCOME_MISSING_ANNOTATION = "missing_unacquired_annotation"
OUTCOME_MIXED = "mixed_cancellation_reasons"
OUTCOME_NO_CANDIDATES = "no_unacquired_cancelled_jobs"

Opener = Callable[..., Any]


class RecoveryError(RuntimeError):
    """Raised when recovery cannot be evaluated safely."""


class GitHubApiError(RecoveryError):
    """HTTP error returned by the GitHub REST API."""

    def __init__(self, path: str, status: int, detail: str) -> None:
        self.path = path
        self.status = status
        self.detail = detail
        message = f"GitHub API {path} returned HTTP {status}"
        if detail:
            message = f"{message}: {detail}"
        super().__init__(message)


@dataclass(frozen=True)
class ApiResponse:
    status: int
    data: Any
    headers: Mapping[str, str] = field(default_factory=dict)


@dataclass(frozen=True)
class RecoveryContext:
    conclusion: str
    run_id: int
    run_attempt: int
    head_branch: str
    head_sha: str
    event: str
    workflow_id: int
    repository: str


@dataclass(frozen=True)
class RecoveryDecision:
    outcome: str
    detail: str = ""
    involved_jobs: tuple[str, ...] = ()

    @property
    def rerun_triggered(self) -> bool:
        return self.outcome == OUTCOME_RERUN_TRIGGERED


class GitHubApiClient:
    """Minimal GitHub REST client built on the standard library only."""

    def __init__(
        self,
        token: str,
        *,
        api_base_url: str = DEFAULT_API_BASE_URL,
        opener: Opener = urlopen,
        timeout: int = HTTP_TIMEOUT_SECONDS,
    ) -> None:
        if not api_base_url.startswith("https://"):
            raise RecoveryError("GITHUB_API_URL must use https")
        self._token = token
        self._api_base_url = api_base_url.rstrip("/")
        self._opener = opener
        self._timeout = timeout

    def get(
        self,
        path: str,
        params: Mapping[str, str] | None = None,
    ) -> ApiResponse:
        return self._request("GET", path, params=params)

    def post(
        self,
        path: str,
        payload: Mapping[str, Any] | None = None,
    ) -> ApiResponse:
        return self._request("POST", path, payload=payload)

    def _request(
        self,
        method: str,
        path: str,
        *,
        params: Mapping[str, str] | None = None,
        payload: Mapping[str, Any] | None = None,
    ) -> ApiResponse:
        if not path.startswith("/"):
            raise RecoveryError(f"Invalid GitHub API path: {path!r}")
        url = f"{self._api_base_url}{path}"
        if params:
            query = urlencode(sorted(params.items()))
            url = f"{url}?{query}"
        headers = {
            "Accept": "application/vnd.github+json",
            "Authorization": f"Bearer {self._token}",
            "User-Agent": "ssb-runner-macos-recovery",
            "X-GitHub-Api-Version": "2022-11-28",
        }
        body = None
        if payload is not None:
            body = json.dumps(payload).encode("utf-8")
            headers["Content-Type"] = "application/json"
        request = Request(url, data=body, headers=headers, method=method)
        try:
            with self._opener(request, timeout=self._timeout) as response:
                status = _response_status(response)
                raw_body = response.read().decode("utf-8")
                response_headers = _response_headers(response)
        except HTTPError as exc:
            detail = exc.read().decode("utf-8", errors="replace").strip()
            raise GitHubApiError(path, exc.code, detail) from exc
        except URLError as exc:
            raise RecoveryError(
                f"GitHub API {method} {path} request failed: {exc}"
            ) from exc
        if status >= 400:
            raise GitHubApiError(path, status, raw_body.strip())
        return ApiResponse(
            status=status,
            data=_decode_json(raw_body, path),
            headers=response_headers,
        )


class _LazyApiClient:
    """Builds the real API client only when a gate actually needs the API."""

    def __init__(self, factory: Callable[[], Any]) -> None:
        self._factory = factory
        self._client: Any = None

    def _get(self) -> Any:
        if self._client is None:
            self._client = self._factory()
        return self._client

    def get(
        self,
        path: str,
        params: Mapping[str, str] | None = None,
    ) -> ApiResponse:
        return self._get().get(path, params)

    def post(
        self,
        path: str,
        payload: Mapping[str, Any] | None = None,
    ) -> ApiResponse:
        return self._get().post(path, payload)


def _response_status(response: Any) -> int:
    status = getattr(response, "status", None)
    if status is None:
        getcode = getattr(response, "getcode", None)
        status = getcode() if callable(getcode) else 200
    return int(status)


def _response_headers(response: Any) -> dict[str, str]:
    raw_headers = getattr(response, "headers", None)
    if raw_headers is None:
        return {}
    items = getattr(raw_headers, "items", None)
    if callable(items):
        return {str(key): str(value) for key, value in items()}
    return {}


def _decode_json(raw_body: str, path: str) -> Any:
    if not raw_body.strip():
        return None
    try:
        return json.loads(raw_body)
    except json.JSONDecodeError as exc:
        raise RecoveryError(f"Invalid JSON from GitHub API {path}: {exc}") from exc


def _env_value(env: Mapping[str, str], name: str) -> str:
    return env.get(name, "").strip()


def _require_env(env: Mapping[str, str], name: str) -> str:
    value = _env_value(env, name)
    if not value:
        raise RecoveryError(f"Missing required environment variable {name}")
    return value


def _require_int_env(env: Mapping[str, str], name: str) -> int:
    raw = _require_env(env, name)
    try:
        return int(raw)
    except ValueError as exc:
        raise RecoveryError(f"{name} must be an integer, got {raw!r}") from exc


def parse_context(env: Mapping[str, str]) -> RecoveryContext:
    repository = _require_env(env, "GITHUB_REPOSITORY")
    parts = repository.split("/")
    if len(parts) != 2 or not all(parts):
        raise RecoveryError(f"GITHUB_REPOSITORY must be owner/repo, got {repository!r}")
    return RecoveryContext(
        conclusion=_require_env(env, "WORKFLOW_CONCLUSION"),
        run_id=_require_int_env(env, "WORKFLOW_RUN_ID"),
        run_attempt=_require_int_env(env, "WORKFLOW_RUN_ATTEMPT"),
        head_branch=_env_value(env, "WORKFLOW_HEAD_BRANCH"),
        head_sha=_env_value(env, "WORKFLOW_HEAD_SHA"),
        event=_require_env(env, "WORKFLOW_EVENT"),
        workflow_id=_require_int_env(env, "WORKFLOW_ID"),
        repository=repository,
    )


def _int_or_none(value: Any) -> int | None:
    if isinstance(value, bool):
        return None
    if isinstance(value, int):
        return value
    if isinstance(value, str) and value.isdigit():
        return int(value)
    return None


def _next_page(headers: Mapping[str, str], current_page: int) -> int | None:
    link_header = ""
    for key, value in headers.items():
        if key.lower() == "link":
            link_header = value
            break
    if 'rel="next"' not in link_header:
        return None
    for part in link_header.split(","):
        if 'rel="next"' not in part:
            continue
        if "<" in part and ">" in part:
            url_part = part.split("<", 1)[1].split(">", 1)[0]
            if "?" in url_part:
                query = url_part.split("?", 1)[1]
                for pair in query.split("&"):
                    if pair.startswith("page="):
                        candidate = pair.split("=", 1)[1]
                        if candidate.isdigit():
                            return int(candidate)
        return current_page + 1
    return None


def _fetch_pages(
    api_client: Any,
    path: str,
    *,
    params: Mapping[str, str] | None = None,
    items_key: str | None = None,
    per_page: int = PER_PAGE,
) -> list[Any]:
    items: list[Any] = []
    page = 1
    while True:
        query = dict(params or {})
        query["per_page"] = str(per_page)
        query["page"] = str(page)
        response = api_client.get(path, query)
        payload = response.data
        total: int | None = None
        if items_key is None:
            if not isinstance(payload, list):
                raise RecoveryError(f"Expected JSON array from GitHub API {path}")
            page_items = payload
        else:
            if not isinstance(payload, dict):
                raise RecoveryError(f"Expected JSON object from GitHub API {path}")
            raw_items = payload.get(items_key)
            page_items = raw_items if isinstance(raw_items, list) else []
            raw_total = payload.get("total_count")
            if isinstance(raw_total, int):
                total = raw_total
        items.extend(page_items)
        next_page = _next_page(response.headers, page)
        if next_page is not None:
            if next_page <= page or next_page > MAX_PAGES:
                raise RecoveryError(
                    f"Invalid pagination page {next_page} from GitHub API {path}"
                )
            page = next_page
            continue
        if total is not None:
            if len(items) >= total:
                break
            page += 1
        elif len(page_items) >= per_page:
            page += 1
        else:
            break
        if page > MAX_PAGES:
            raise RecoveryError(f"Pagination exceeded {MAX_PAGES} pages for {path}")
    return items


def _job_name(job: Mapping[str, Any]) -> str:
    return str(job.get("name") or job.get("id") or "<unnamed>")


def _check_freshness(
    context: RecoveryContext,
    api_client: Any,
) -> RecoveryDecision | None:
    params: dict[str, str] = {
        "event": context.event,
        "per_page": str(FRESHNESS_RUNS_PER_PAGE),
    }
    if context.head_branch:
        params["branch"] = context.head_branch
    runs_path = (
        f"/repos/{context.repository}/actions/workflows/{context.workflow_id}/runs"
    )
    response = api_client.get(runs_path, params)
    payload = response.data
    if not isinstance(payload, dict):
        raise RecoveryError(f"Malformed workflow runs response from {runs_path}")
    workflow_runs = payload.get("workflow_runs")
    if not isinstance(workflow_runs, list):
        workflow_runs = []
    for run in workflow_runs:
        if not isinstance(run, dict):
            continue
        if run.get("event") != context.event:
            continue
        if context.head_branch and run.get("head_branch") != context.head_branch:
            continue
        run_id = _int_or_none(run.get("id"))
        if run_id is not None and run_id > context.run_id:
            return RecoveryDecision(
                outcome=OUTCOME_SUPERSEDED,
                detail=f"newer run {run_id} exists for the same branch and event",
            )
    if context.event != "pull_request":
        return None
    return _check_pull_request(context, api_client)


def _check_pull_request(
    context: RecoveryContext,
    api_client: Any,
) -> RecoveryDecision | None:
    run_path = f"/repos/{context.repository}/actions/runs/{context.run_id}"
    response = api_client.get(run_path)
    payload = response.data
    if not isinstance(payload, dict):
        raise RecoveryError(f"Malformed workflow run response from {run_path}")
    pull_requests = payload.get("pull_requests")
    if not isinstance(pull_requests, list) or not pull_requests:
        return RecoveryDecision(
            outcome=OUTCOME_PR_DRIFT,
            detail="workflow run has no associated pull request",
        )
    for pull_request in pull_requests:
        if not isinstance(pull_request, dict):
            continue
        number = _int_or_none(pull_request.get("number"))
        if number is None:
            continue
        state = pull_request.get("state")
        head = pull_request.get("head")
        head_sha = head.get("sha") if isinstance(head, dict) else None
        if not isinstance(state, str) or not isinstance(head_sha, str):
            pr_path = f"/repos/{context.repository}/pulls/{number}"
            pr_response = api_client.get(pr_path)
            pr_payload = pr_response.data
            if not isinstance(pr_payload, dict):
                raise RecoveryError(f"Malformed pull request response from {pr_path}")
            state = pr_payload.get("state")
            pr_head = pr_payload.get("head")
            head_sha = pr_head.get("sha") if isinstance(pr_head, dict) else None
        if state == "open" and head_sha == context.head_sha:
            return None
    return RecoveryDecision(
        outcome=OUTCOME_PR_DRIFT,
        detail="associated pull request is closed or its head moved",
    )


def _has_unacquired_annotation(
    context: RecoveryContext,
    api_client: Any,
    job: Mapping[str, Any],
) -> bool:
    job_id = _int_or_none(job.get("id"))
    if job_id is None:
        return False
    path = f"/repos/{context.repository}/check-runs/{job_id}/annotations"
    annotations = _fetch_pages(api_client, path)
    for annotation in annotations:
        if not isinstance(annotation, dict):
            continue
        message = annotation.get("message")
        if isinstance(message, str) and UNACQUIRED_ANNOTATION in message:
            return True
    return False


def _evaluate_jobs(
    context: RecoveryContext,
    api_client: Any,
) -> tuple[RecoveryDecision | None, list[dict[str, Any]]]:
    jobs_path = (
        f"/repos/{context.repository}/actions/runs/{context.run_id}/"
        f"attempts/{context.run_attempt}/jobs"
    )
    raw_jobs = _fetch_pages(api_client, jobs_path, items_key="jobs")
    jobs = [job for job in raw_jobs if isinstance(job, dict)]
    if any(
        _job_name(job) in CONSEQUENTIAL_GATE_JOB_NAMES
        and job.get("conclusion") == "success"
        for job in jobs
    ):
        return (
            RecoveryDecision(
                outcome=OUTCOME_ALREADY_PASSED,
                detail="CI Gate already succeeded after in-run recovery",
            ),
            [],
        )
    real_failures = [
        job for job in jobs if job.get("conclusion") in REAL_FAILURE_CONCLUSIONS
    ]
    gate_failures = [
        job
        for job in real_failures
        if job.get("conclusion") == "failure"
        and _job_name(job) in CONSEQUENTIAL_GATE_JOB_NAMES
    ]
    blocking_failures = [job for job in real_failures if job not in gate_failures]
    if blocking_failures:
        names = tuple(_job_name(job) for job in real_failures)
        return (
            RecoveryDecision(
                outcome=OUTCOME_REAL_FAILURE,
                detail="non-recoverable job failed or timed out",
                involved_jobs=names,
            ),
            [],
        )
    cancelled_after_start = [
        job
        for job in jobs
        if job.get("conclusion") == "cancelled"
        and (bool(job.get("steps")) or bool(job.get("runner_name")))
    ]
    if cancelled_after_start:
        names = tuple(_job_name(job) for job in cancelled_after_start)
        return (
            RecoveryDecision(
                outcome=OUTCOME_CANCELLED_AFTER_START,
                detail="cancelled job had already started running",
                involved_jobs=names,
            ),
            [],
        )
    candidates = [
        job
        for job in jobs
        if job.get("conclusion") == "cancelled"
        and not job.get("steps")
        and not job.get("runner_name")
    ]
    if not candidates:
        if gate_failures:
            names = tuple(_job_name(job) for job in gate_failures)
            return (
                RecoveryDecision(
                    outcome=OUTCOME_REAL_FAILURE,
                    detail="non-recoverable job failed or timed out",
                    involved_jobs=names,
                ),
                [],
            )
        return (
            RecoveryDecision(
                outcome=OUTCOME_NO_CANDIDATES,
                detail="no cancelled zero-step job without a runner",
            ),
            [],
        )
    candidate_names = tuple(_job_name(job) for job in candidates)
    matched: list[str] = []
    missing: list[str] = []
    for job in candidates:
        name = _job_name(job)
        if _has_unacquired_annotation(context, api_client, job):
            matched.append(name)
        else:
            missing.append(name)
    if missing:
        outcome = OUTCOME_MIXED if matched else OUTCOME_MISSING_ANNOTATION
        detail = (
            "some cancelled jobs carry the runner acquisition annotation"
            if matched
            else "cancelled job lacks the hosted runner acquisition annotation"
        )
        return (
            RecoveryDecision(
                outcome=outcome,
                detail=detail,
                involved_jobs=candidate_names,
            ),
            [],
        )
    return None, candidates


def _trigger_rerun(
    context: RecoveryContext,
    api_client: Any,
    candidates: list[Mapping[str, Any]],
    *,
    backoff_seconds: int,
    sleep_fn: Callable[[float], None],
) -> RecoveryDecision:
    names = tuple(_job_name(job) for job in candidates)
    sleep_fn(backoff_seconds)
    path = (
        f"/repos/{context.repository}/actions/runs/{context.run_id}/rerun-failed-jobs"
    )
    try:
        response = api_client.post(path)
    except GitHubApiError as exc:
        if exc.status in RERUN_REJECTED_STATUSES:
            detail = f"HTTP {exc.status}"
            if exc.detail:
                detail = f"{detail}: {exc.detail}"
            return RecoveryDecision(
                outcome=OUTCOME_RERUN_REJECTED,
                detail=detail,
                involved_jobs=names,
            )
        raise
    if response.status != RERUN_CREATED_STATUS:
        raise RecoveryError(
            f"Unexpected HTTP {response.status} from {path}; expected 201"
        )
    return RecoveryDecision(
        outcome=OUTCOME_RERUN_TRIGGERED,
        detail="rerun-failed-jobs accepted",
        involved_jobs=names,
    )


def evaluate_recovery(
    context: RecoveryContext,
    api_client: Any,
    *,
    max_attempts: int = DEFAULT_MAX_ATTEMPTS,
    backoff_seconds: int = DEFAULT_BACKOFF_SECONDS,
    sleep_fn: Callable[[float], None] = time.sleep,
) -> RecoveryDecision:
    """Run the five recovery gates and return the resulting decision."""
    if context.conclusion not in RECOVERABLE_CONCLUSIONS:
        return RecoveryDecision(
            outcome=OUTCOME_NOT_RECOVERABLE,
            detail=f"conclusion is {context.conclusion!r}",
        )
    if context.run_attempt < 1:
        raise RecoveryError(
            f"WORKFLOW_RUN_ATTEMPT must be >= 1, got {context.run_attempt}"
        )
    if max_attempts < 1:
        raise RecoveryError(f"max_attempts must be >= 1, got {max_attempts}")
    if context.run_attempt >= max_attempts:
        return RecoveryDecision(
            outcome=OUTCOME_MAX_ATTEMPTS,
            detail=f"attempt {context.run_attempt} reached limit {max_attempts}",
        )
    if context.event == "merge_group":
        return RecoveryDecision(
            outcome=OUTCOME_UNRECOVERABLE_EVENT,
            detail="merge_group runs are already evicted by the merge queue on failure",
        )
    freshness_decision = _check_freshness(context, api_client)
    if freshness_decision is not None:
        return freshness_decision
    jobs_decision, candidates = _evaluate_jobs(context, api_client)
    if jobs_decision is not None:
        return jobs_decision
    return _trigger_rerun(
        context,
        api_client,
        candidates,
        backoff_seconds=backoff_seconds,
        sleep_fn=sleep_fn,
    )


def build_summary(
    context: RecoveryContext,
    decision: RecoveryDecision,
) -> str:
    verdict = "RERUN TRIGGERED" if decision.rerun_triggered else "SKIPPED"
    jobs = ", ".join(f"`{name}`" for name in decision.involved_jobs) or "N/A"
    lines = [
        f"## macOS Runner Recovery: {verdict}",
        "",
        f"- Run ID: `{context.run_id}`",
        f"- Attempt: `{context.run_attempt}`",
        f"- Workflow ID: `{context.workflow_id}`",
        f"- Event: `{context.event}`",
        f"- Head branch: `{context.head_branch or 'N/A'}`",
        f"- Decision: `{decision.outcome}`",
        f"- Involved jobs: {jobs}",
    ]
    if decision.detail:
        lines.append(f"- Detail: {decision.detail}")
    return "\n".join(lines) + "\n"


def write_step_summary(report: str, env: Mapping[str, str]) -> None:
    summary_path = env.get("GITHUB_STEP_SUMMARY", "").strip()
    if not summary_path:
        return
    with open(summary_path, "a", encoding="utf-8") as handle:
        handle.write(report)


def _build_api_client(env: Mapping[str, str], opener: Opener) -> GitHubApiClient:
    token = _require_env(env, "GITHUB_TOKEN")
    api_base_url = _env_value(env, "GITHUB_API_URL") or DEFAULT_API_BASE_URL
    return GitHubApiClient(token, api_base_url=api_base_url, opener=opener)


def run_recovery(
    *,
    env: Mapping[str, str] | None = None,
    api_client: Any = None,
    opener: Opener = urlopen,
    sleep_fn: Callable[[float], None] = time.sleep,
    max_attempts: int = DEFAULT_MAX_ATTEMPTS,
    backoff_seconds: int = DEFAULT_BACKOFF_SECONDS,
) -> int:
    """Evaluate the workflow run and write the report, returning an exit code."""
    active_env = os.environ if env is None else env
    context = parse_context(active_env)
    client = api_client
    if client is None:
        client = _LazyApiClient(lambda: _build_api_client(active_env, opener))
    decision = evaluate_recovery(
        context,
        client,
        max_attempts=max_attempts,
        backoff_seconds=backoff_seconds,
        sleep_fn=sleep_fn,
    )
    report = build_summary(context, decision)
    sys.stdout.write(report)
    write_step_summary(report, active_env)
    return 0


def build_arg_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description=(
            "Recover GitHub Actions runs cancelled before acquiring a hosted "
            "macOS runner."
        ),
    )
    parser.add_argument(
        "--max-attempts",
        type=int,
        default=DEFAULT_MAX_ATTEMPTS,
        help="Maximum workflow run attempt allowed before skipping recovery.",
    )
    parser.add_argument(
        "--backoff-seconds",
        type=int,
        default=DEFAULT_BACKOFF_SECONDS,
        help="Seconds to wait before calling rerun-failed-jobs.",
    )
    return parser


def main(argv: list[str] | None = None) -> int:
    args = build_arg_parser().parse_args(argv)
    try:
        return run_recovery(
            max_attempts=args.max_attempts,
            backoff_seconds=args.backoff_seconds,
        )
    except RecoveryError as exc:
        sys.stderr.write(f"ERROR: {exc}\n")
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
