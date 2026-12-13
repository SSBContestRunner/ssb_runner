"""Validate, review and reconcile CodeQL SARIF for compiled Web assets.

The tool never edits the raw report. It writes a separate upload copy and a
machine-readable review record, then reports whether retained findings must
block the job. Process failures never produce an upload copy.
"""

from __future__ import annotations

import argparse
import copy
import hashlib
import json
import os
import re
import sys
import tempfile
from collections.abc import Iterable, Mapping
from dataclasses import dataclass, replace
from pathlib import Path
from typing import Any
from zipfile import BadZipFile, ZipFile

BUNDLE_PATTERNS = (
    "main.*.js",
    "drift_worker.*.js",
    "noise_bed_worker.*.js",
)
REQUIRED_QUERY = "js/redos"
BLOCKING_SEVERITY = 7.0
REVIEWED_RULES = {
    "js/useless-regexp-character-escape",
    "js/incomplete-hostname-regexp",
}
KNOWN_MATCHERS = {
    "grapheme_cluster_table",
    "share_payload_fallback",
    "method_channel_name",
}
KEEP_IDENTIFIERS = {
    "return",
    "new",
    "null",
    "length",
    "try",
    "catch",
    "RegExp",
}
IDENTIFIER_RE = re.compile(r"[A-Za-z_$][A-Za-z0-9_$]*")
NUMBER_RE = re.compile(r"\d+(?:\.\d+)?")
SHA256_RE = re.compile(r"[0-9a-f]{64}")
TOKEN_RE = re.compile(
    r'"(?:\\.|[^"\\])*"'
    r"|'(?:\\.|[^'\\])*'"
    r"|[A-Za-z_$][A-Za-z0-9_$]*"
    r"|\d+(?:\.\d+)?"
    r"|===|!==|>>>|=>|==|!=|<=|>=|&&|\|\||\?\?|\?\.|\+\+|--"
    r"|[{}()\[\].,:;?!=<>/+\-*%|&^~]"
)
HELPER_PATTERN = [
    "try",
    "{",
    "return",
    "new",
    "RegExp",
    "(",
    "ID",
    ",",
    "ID",
    ")",
    "}",
    "catch",
    "(",
]
RESULT_KINDS = {"fail", "pass", "note", "none"}


class ProcessFailure(Exception):
    """A scan, report, manifest or reconciliation failure that blocks upload."""

    def __init__(self, stage: str, message: str) -> None:
        super().__init__(message)
        self.stage = stage


def resolve_confined_path(
    raw_path: Path | str,
    base_dir: Path | str,
    *,
    stage: str,
) -> Path:
    """Resolve raw_path and ensure it stays strictly inside base_dir."""
    root = os.path.realpath(base_dir)
    resolved = os.path.realpath(raw_path)
    if not resolved.startswith(root + os.sep):
        raise ProcessFailure(
            stage,
            f"Path {raw_path!s} escapes allowed directory {root}",
        )
    return Path(resolved)


@dataclass(frozen=True)
class ReviewEntry:
    """One reviewed false-positive pattern from the versioned manifest."""

    id: str
    rule: str
    matcher: str
    source_path: str
    source_symbol: str
    reason: str
    evidence: str
    revalidation: str
    package: str | None = None
    version: str | None = None
    literal: str | None = None
    content_sha256: str | None = None
    enabled: bool = True
    disabled_reason: str = ""


@dataclass(frozen=True)
class ResultDecision:
    """Audit trail for one raw SARIF result."""

    index: int
    result: dict[str, Any]
    rule: str
    location: dict[str, Any]
    severity: float
    filtered: bool
    review_id: str | None
    reason: str
    blocking: bool


@dataclass(frozen=True)
class ScanInputs:
    """Verified build inputs and the extracted main program."""

    main: Path
    lines: list[str]
    digests: dict[str, str]
    source_entries: dict[str, str]


def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def tokenize_with_spans(text: str) -> list[tuple[str, int, int]]:
    return [
        (match.group(0), match.start(), match.end())
        for match in TOKEN_RE.finditer(text)
    ]


def tokenize(text: str) -> list[str]:
    return [token for token, _, _ in tokenize_with_spans(text)]


def canonical(
    tokens: Iterable[str], literals: set[str]
) -> tuple[list[str], dict[str, str]]:
    """Replace compressed identifiers and literals with stable placeholders."""
    identifiers: dict[str, str] = {}
    result: list[str] = []
    for token in tokens:
        if token in KEEP_IDENTIFIERS:
            result.append(token)
        elif IDENTIFIER_RE.fullmatch(token):
            identifiers.setdefault(token, f"ID{len(identifiers) + 1}")
            result.append(identifiers[token])
        elif token[:1] in {'"', "'"}:
            result.append("LIT" if token[1:-1] in literals else "STR")
        elif NUMBER_RE.fullmatch(token):
            result.append("NUM")
        else:
            result.append(token)
    return result, identifiers


def canonical_line(line: str, literal: str) -> list[str]:
    return canonical(tokenize(line), {literal})[0]


def matches_wildcard(tokens: list[str], pattern: list[str]) -> bool:
    if len(tokens) < len(pattern):
        return False
    for token, expected in zip(tokens, pattern, strict=False):
        if expected == "ID":
            if not re.fullmatch(r"ID\d+", token):
                return False
        elif token != expected:
            return False
    return True


def helper_context_ok(lines: list[str], region: dict[str, Any]) -> bool:
    """Require the dart2js RegExp helper at the related location."""
    start_line = region.get("startLine")
    start_column = region.get("startColumn")
    if not isinstance(start_line, int) or not isinstance(start_column, int):
        return False
    if region.get("endLine", start_line) != start_line:
        return False
    if not 1 <= start_line <= len(lines):
        return False
    line = lines[start_line - 1]
    index = start_column - 1
    if not 0 <= index < len(line):
        return False
    spans = tokenize_with_spans(line)
    target = next(
        (i for i, (_, start, end) in enumerate(spans) if start <= index < end),
        None,
    )
    if target is None:
        return False
    canon, _ = canonical([token for token, _, _ in spans], set())
    width = len(HELPER_PATTERN)
    for begin in range(max(0, target - 10), min(len(canon) - width + 1, target + 1)):
        if matches_wildcard(canon[begin : begin + width], HELPER_PATTERN):
            return begin + 6 == target
    return False


def region_text(line: str, region: dict[str, Any]) -> str | None:
    start = region.get("startColumn")
    end = region.get("endColumn")
    if not isinstance(start, int) or not isinstance(end, int):
        return None
    if start < 1 or end < start or end - 1 > len(line):
        return None
    return line[start - 1 : end - 1]


def is_escaped(line: str, index: int) -> bool:
    backslashes = 0
    cursor = index - 1
    while cursor >= 0 and line[cursor] == "\\":
        backslashes += 1
        cursor -= 1
    return backslashes % 2 == 1


def enclosing_literal(line: str, index: int) -> tuple[int, int] | None:
    """Locate the unescaped quotes around a string at ``index``."""
    for quote in ('"', "'"):
        left = line.rfind(quote, 0, index)
        while left >= 0 and is_escaped(line, left):
            left = line.rfind(quote, 0, left)
        right = line.find(quote, index)
        while right >= 0 and is_escaped(line, right):
            right = line.find(quote, right + 1)
        if left >= 0 and right > index:
            return left, right
    return None


def is_string_literal(token: str, value: str) -> bool:
    """Return whether ``token`` is a quoted string holding exactly ``value``."""
    if len(token) < 2 or token[0] not in {'"', "'"} or token[-1] != token[0]:
        return False
    return token[1:-1] == value


def has_audited_call_prefix(tokens: list[str], start: int) -> bool:
    """Match the ``ID = ID . ID (`` prefix expected before a sanitizer call."""
    pattern = tokens[start : start + 6]
    if len(pattern) < 6:
        return False
    return (
        IDENTIFIER_RE.fullmatch(pattern[0]) is not None
        and pattern[1] == "="
        and IDENTIFIER_RE.fullmatch(pattern[2]) is not None
        and pattern[3] == "."
        and IDENTIFIER_RE.fullmatch(pattern[4]) is not None
        and pattern[5] == "("
    )


def empty_replacement_openings(tokens: list[str]) -> set[int]:
    """Index every call whose last argument is an empty string literal."""
    openings: set[int] = set()
    stack: list[int] = []
    for index, token in enumerate(tokens):
        if token == "(":
            stack.append(index)
        elif token == ")" and stack:
            opening = stack.pop()
            if (
                index >= 2
                and tokens[index - 2] == ","
                and is_string_literal(tokens[index - 1], "")
            ):
                openings.add(opening)
    return openings


def has_trailing_slash_sanitizer(window_lines: list[str]) -> bool:
    """Detect the audited trailing-slash sanitizer pair in linear time.

    The previous anchor-free regexes backtracked super-linearly on long
    identifier runs. Tokenising once per line keeps the scan at ``O(n)`` and
    also survives ``$`` identifiers and ``)`` characters inside literals.
    """
    trailing_slash = False
    replace_call = False
    for line in window_lines:
        tokens = tokenize(line)
        openings = empty_replacement_openings(tokens)
        for start in range(len(tokens) - 5):
            if not has_audited_call_prefix(tokens, start):
                continue
            argument = start + 6
            if argument < len(tokens) and is_string_literal(tokens[argument], "/+$"):
                trailing_slash = True
            if start + 5 in openings:
                replace_call = True
    return trailing_slash and replace_call


def load_entries(path: Path) -> list[ReviewEntry]:
    try:
        payload = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        raise ProcessFailure("manifest", f"Cannot read review manifest: {exc}") from exc
    if payload.get("version") != 1 or not isinstance(payload.get("entries"), list):
        raise ProcessFailure("manifest", "Unexpected review manifest schema")
    entries: list[ReviewEntry] = []
    seen: set[str] = set()
    for raw in payload["entries"]:
        if not isinstance(raw, dict):
            raise ProcessFailure("manifest", "Review entry is not an object")
        entry_id = raw.get("id")
        rule = raw.get("rule")
        matcher = raw.get("matcher")
        if not isinstance(entry_id, str) or not entry_id or entry_id in seen:
            raise ProcessFailure(
                "manifest", f"Invalid or duplicate review id: {entry_id}"
            )
        if rule not in REVIEWED_RULES or matcher not in KNOWN_MATCHERS:
            raise ProcessFailure("manifest", f"Unsupported review entry: {entry_id}")
        for key in ("reason", "evidence", "revalidation"):
            if not isinstance(raw.get(key), str) or not raw[key]:
                raise ProcessFailure("manifest", f"{entry_id} is missing {key}")
        source = raw.get("source")
        if not isinstance(source, dict) or not all(
            isinstance(source.get(key), str) and source[key]
            for key in ("path", "symbol")
        ):
            raise ProcessFailure("manifest", f"{entry_id} has an invalid source")
        package = raw.get("package")
        version = raw.get("version")
        if (package is None) != (version is None):
            raise ProcessFailure(
                "manifest", f"{entry_id} has an incomplete version pin"
            )
        if package is not None and not (
            isinstance(package, str) and isinstance(version, str)
        ):
            raise ProcessFailure("manifest", f"{entry_id} has an invalid version pin")
        literal = raw.get("literal")
        digest = raw.get("content_sha256")
        if matcher == "grapheme_cluster_table":
            if not isinstance(digest, str) or not SHA256_RE.fullmatch(digest):
                raise ProcessFailure("manifest", f"{entry_id} has an invalid SHA-256")
        elif not isinstance(literal, str) or not literal:
            raise ProcessFailure("manifest", f"{entry_id} is missing its literal")
        seen.add(entry_id)
        entries.append(
            ReviewEntry(
                id=entry_id,
                rule=rule,
                matcher=matcher,
                source_path=source["path"],
                source_symbol=source["symbol"],
                reason=raw["reason"],
                evidence=raw["evidence"],
                revalidation=raw["revalidation"],
                package=package,
                version=version,
                literal=literal,
                content_sha256=digest,
            )
        )
    return entries


def parse_lockfile(path: Path) -> dict[str, str]:
    """Read the pinned package versions from a Dart pubspec.lock."""
    try:
        lines = path.read_text(encoding="utf-8").splitlines()
    except OSError as exc:
        raise ProcessFailure("manifest", f"Cannot read lockfile: {exc}") from exc
    versions: dict[str, str] = {}
    current: str | None = None
    for line in lines:
        package = re.fullmatch(r"  ([A-Za-z0-9_]+):\s*", line)
        if package:
            current = package.group(1)
            continue
        version = re.fullmatch(r'    version:\s*"?([^"\s]+)"?\s*', line)
        if version and current:
            versions[current] = version.group(1).strip('"')
    return versions


def apply_version_pins(entries: list[ReviewEntry], lockfile: Path) -> list[ReviewEntry]:
    """Disable entries whose dependency version no longer matches the lockfile."""
    versions = parse_lockfile(lockfile)
    applied: list[ReviewEntry] = []
    for entry in entries:
        if entry.package and versions.get(entry.package) != entry.version:
            applied.append(
                replace(
                    entry,
                    enabled=False,
                    disabled_reason=(
                        f"{entry.package} is "
                        f"{versions.get(entry.package, 'missing')}, expected {entry.version}"
                    ),
                )
            )
        else:
            applied.append(entry)
    return applied


def read_digests(path: Path) -> dict[str, str]:
    try:
        lines = path.read_text(encoding="utf-8").splitlines()
    except OSError as exc:
        raise ProcessFailure(
            "artifacts", f"Cannot read pre-scan digests: {exc}"
        ) from exc
    digests: dict[str, str] = {}
    for line in lines:
        fields = line.split()
        if len(fields) != 2:
            raise ProcessFailure("artifacts", f"Invalid pre-scan digest line: {line}")
        digests[Path(fields[1]).name] = fields[0]
    return digests


def verify_inputs(bundle: Path, databases: str, pre_scan: Path) -> ScanInputs:
    """Bind the report to the exact build and CodeQL source archive."""
    try:
        db_locations = json.loads(databases)
    except json.JSONDecodeError as exc:
        raise ProcessFailure("database", f"Invalid db-locations: {exc}") from exc
    if not isinstance(db_locations, dict) or len(db_locations) != 1:
        raise ProcessFailure("database", "Expected exactly one CodeQL database")
    (database,) = db_locations.values()
    source_archive = Path(database) / "src.zip"
    if not source_archive.is_file():
        raise ProcessFailure("database", f"Missing source archive: {source_archive}")

    expected = read_digests(pre_scan)
    assets = sorted(bundle.glob("*.js")) + sorted(bundle.glob("*.wasm"))
    actual = {asset.name: sha256(asset.read_bytes()) for asset in assets}
    if actual != expected:
        raise ProcessFailure(
            "artifacts",
            f"Build changed during scan: expected {len(expected)} assets, got {len(actual)}",
        )

    targets: dict[str, Path] = {}
    for pattern in BUNDLE_PATTERNS:
        matches = [
            path for path in bundle.glob(pattern) if not path.name.endswith(".part.js")
        ]
        if len(matches) != 1:
            raise ProcessFailure(
                "artifacts", f"Expected exactly one {pattern}, got {len(matches)}"
            )
        targets[pattern] = matches[0]

    source_entries: dict[str, str] = {}
    try:
        with ZipFile(source_archive) as sources:
            names = sources.namelist()
            for pattern, target in targets.items():
                entries = [
                    name for name in names if ("/" + name).endswith("/" + target.name)
                ]
                if len(entries) != 1:
                    raise ProcessFailure(
                        "database", f"Expected one source entry for {target.name}"
                    )
                if sources.read(entries[0]) != target.read_bytes():
                    raise ProcessFailure(
                        "database", f"CodeQL source differs from {target}"
                    )
                source_entries[pattern] = entries[0]
    except (BadZipFile, OSError, KeyError) as exc:
        raise ProcessFailure("database", f"Unreadable source archive: {exc}") from exc

    main = targets[BUNDLE_PATTERNS[0]]
    return ScanInputs(
        main=main,
        lines=main.read_text(encoding="utf-8").split("\n"),
        digests=actual,
        source_entries=source_entries,
    )


def load_report(results: Path) -> tuple[dict[str, Any], dict[str, Any]]:
    """Parse the raw SARIF and validate every rule, location and severity."""
    reports = sorted(results.glob("*.sarif"))
    if len(reports) != 1:
        raise ProcessFailure(
            "report",
            f"Expected exactly one SARIF file in {results}, got {len(reports)}",
        )
    try:
        report = json.loads(reports[0].read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as exc:
        raise ProcessFailure("report", f"Cannot read SARIF: {exc}") from exc
    if not str(report.get("version", "")).startswith("2.1"):
        raise ProcessFailure("report", "Unsupported SARIF version")
    runs = report.get("runs")
    if not isinstance(runs, list) or len(runs) != 1:
        raise ProcessFailure("report", "Expected exactly one SARIF run")
    run = runs[0]
    tool = run.get("tool", {})
    if not tool.get("driver", {}).get("name"):
        raise ProcessFailure("report", "SARIF run has no tool driver")

    rules: dict[str, Any] = {}
    for component in [tool["driver"], *tool.get("extensions", [])]:
        for rule in component.get("rules", []):
            rule_id = rule.get("id")
            if not isinstance(rule_id, str) or rule_id in rules:
                raise ProcessFailure("rules", f"Invalid or duplicate rule: {rule_id}")
            rules[rule_id] = rule
    if REQUIRED_QUERY not in rules:
        raise ProcessFailure("rules", f"Missing {REQUIRED_QUERY} analysis")

    results_list = run.get("results")
    if not isinstance(results_list, list):
        raise ProcessFailure("report", "SARIF run has no results list")
    for index, result in enumerate(results_list, 1):
        rule_id = result.get("ruleId")
        if rule_id not in rules:
            raise ProcessFailure("rules", f"Result {index} references unknown rule")
        if result.get("kind", "fail") not in RESULT_KINDS:
            raise ProcessFailure("report", f"Result {index} has an invalid status")
        if not result.get("message"):
            raise ProcessFailure("report", f"Result {index} has no message")
        severity = rules[rule_id].get("properties", {}).get("security-severity")
        try:
            float(severity)
        except (TypeError, ValueError) as exc:
            raise ProcessFailure(
                "severity", f"Rule {rule_id} has no numeric security-severity"
            ) from exc
        locations = result.get("locations")
        if not isinstance(locations, list) or not locations:
            raise ProcessFailure("report", f"Result {index} has no location")
        for location in locations:
            physical = location.get("physicalLocation", {})
            if not physical.get("artifactLocation", {}).get("uri"):
                raise ProcessFailure("report", f"Result {index} has no artifact URI")
            region = physical.get("region", {})
            if not isinstance(region.get("startLine"), int):
                raise ProcessFailure("report", f"Result {index} has no start line")
    return report, rules


def result_location(result: dict[str, Any]) -> dict[str, Any]:
    return result["locations"][0].get("physicalLocation", {})


def is_main_uri(uri: str, main: str) -> bool:
    """Match by the verified main file name, independent of URI prefixes."""
    return Path(uri).name == Path(main).name


def match_entry(
    entry: ReviewEntry,
    result: dict[str, Any],
    main: str,
    lines: list[str],
) -> tuple[bool, str]:
    """Match one audited pattern; never match a directory, file or rule alone."""
    locations = result.get("locations", [])
    related = result.get("relatedLocations", [])
    if len(locations) != 1 or len(related) != 1:
        return False, "expected one location and one related location"
    origin = result_location(result)
    sink = related[0].get("physicalLocation", {})
    origin_uri = origin.get("artifactLocation", {}).get("uri", "")
    sink_uri = sink.get("artifactLocation", {}).get("uri", "")
    if not is_main_uri(origin_uri, main) or not is_main_uri(sink_uri, main):
        return False, "result is not attributed to the verified main program"
    if not helper_context_ok(lines, sink.get("region", {})):
        return False, "related location is not the dart2js RegExp helper"
    region = origin.get("region", {})
    line_index = region.get("startLine")
    if not isinstance(line_index, int) or not 1 <= line_index <= len(lines):
        return False, "origin line is outside the verified main program"
    line = lines[line_index - 1]
    value = region_text(line, region)
    if value is None:
        return False, "origin region is not on one line"

    if entry.matcher == "grapheme_cluster_table":
        if value != "\\b":
            return False, "escape is not the audited \\b data value"
        bounds = enclosing_literal(line, region["startColumn"] - 1)
        if bounds is None or bounds[0] == 0 or line[bounds[0] - 1] != ":":
            return False, "escape is not a value in an object literal"
        left, right = bounds
        digest = sha256(line[left + 1 : right].encode("utf-8"))
        if digest != entry.content_sha256:
            return False, "data table literal digest has changed"
        return True, f"reviewed data table literal {digest}"

    literal = entry.literal or ""
    if value != literal:
        return False, "string does not match the reviewed literal"

    if entry.matcher == "share_payload_fallback":
        expected = canonical_line(
            f'return placeholder.length===0?"{literal}":placeholder}},', literal
        )
        if canonical_line(line, literal) != expected:
            return False, "string is not the empty-input fallback return value"
        if not has_trailing_slash_sanitizer(
            lines[max(0, line_index - 8) : line_index - 1]
        ):
            return False, "fallback is not used by the trailing-slash sanitizer"
        return True, "reviewed empty-input share URL fallback"

    expected = canonical_line(
        f'target.property=new channel.klass("{literal}",target.messenger,null)',
        literal,
    )
    if canonical_line(line, literal) != expected:
        return False, "string is not a MethodChannel constructor name"
    return True, "reviewed MethodChannel identifier"


def review_results(
    report: dict[str, Any],
    rules: dict[str, Any],
    entries: list[ReviewEntry],
    inputs: ScanInputs,
) -> tuple[list[ResultDecision], dict[str, int]]:
    decisions: list[ResultDecision] = []
    filtered_by: dict[str, int] = {entry.id: 0 for entry in entries}
    raw_results = report["runs"][0]["results"]
    for index, result in enumerate(raw_results, 1):
        rule = result["ruleId"]
        severity = float(rules[rule]["properties"]["security-severity"])
        matches: list[tuple[ReviewEntry, str]] = []
        disabled: list[str] = []
        details: list[str] = []
        for entry in entries:
            if entry.rule != rule:
                continue
            if not entry.enabled:
                disabled.append(f"{entry.id}: {entry.disabled_reason}")
                continue
            matched, detail = match_entry(entry, result, str(inputs.main), inputs.lines)
            (matches if matched else details).append(
                (entry, detail) if matched else f"{entry.id}: {detail}"
            )
        if len(matches) == 1:
            entry, detail = matches[0]
            filtered = True
            review_id: str | None = entry.id
            reason = f"{entry.id}: {detail}"
            filtered_by[entry.id] += 1
        elif len(matches) > 1:
            filtered = False
            review_id = None
            reason = "multiple review entries matched: " + ", ".join(
                item.id for item, _ in matches
            )
        else:
            filtered = False
            review_id = None
            reason = "; ".join(details + disabled) or "no matching review entry"
        blocking = not filtered and (
            rule == REQUIRED_QUERY or severity >= BLOCKING_SEVERITY
        )
        decisions.append(
            ResultDecision(
                index=index,
                result=result,
                rule=rule,
                location=result_location(result),
                severity=severity,
                filtered=filtered,
                review_id=review_id,
                reason=reason,
                blocking=blocking,
            )
        )
    return decisions, filtered_by


def reconcile(
    report: dict[str, Any], decisions: list[ResultDecision]
) -> dict[str, Any]:
    """Build the upload copy from retained results without touching the raw file."""
    raw_results = report["runs"][0]["results"]
    retained = [decision.result for decision in decisions if not decision.filtered]
    filtered = [decision.result for decision in decisions if decision.filtered]
    if len(raw_results) != len(filtered) + len(retained):
        raise ProcessFailure("reconciliation", "Result counts do not add up")
    for decision in decisions:
        if (
            not decision.filtered
            and decision.result is not raw_results[decision.index - 1]
        ):
            raise ProcessFailure(
                "reconciliation", f"Result {decision.index} was altered"
            )
    upload = copy.deepcopy(report)
    upload["runs"][0]["results"] = retained
    return upload


def read_inputs(path: Path | None) -> dict[str, str]:
    if path is None:
        return {}
    try:
        lines = path.read_text(encoding="utf-8").splitlines()
    except OSError as exc:
        raise ProcessFailure("artifacts", f"Cannot read scan inputs: {exc}") from exc
    values: dict[str, str] = {}
    for line in lines:
        key, separator, value = line.partition("=")
        if separator:
            values[key] = value
    return values


def markdown_cell(value: Any) -> str:
    return str(value).replace("|", "\\|").replace("\n", " ")


def write_summary(
    path: Path | str | None,
    *,
    sha: str,
    engine: str,
    inputs: dict[str, str],
    digests: dict[str, str],
    source_entries: dict[str, str],
    decisions: list[ResultDecision],
    filtered_by: dict[str, int],
    artifact_url: str,
) -> None:
    if not path:
        return
    retained = [item for item in decisions if not item.filtered]
    blocking = sum(1 for item in retained if item.blocking)
    undetermined = sum(1 for item in retained if item.rule in REVIEWED_RULES)
    lines = [
        "## Compiled Web SARIF review",
        "",
        "| Field | Value |",
        "| :--- | :--- |",
        f"| Commit | `{markdown_cell(sha)}` |",
        f"| CodeQL engine | `{markdown_cell(engine)}` |",
        f"| Raw results | {len(decisions)} |",
        f"| Filtered results | {len(decisions) - len(retained)} |",
        f"| Retained results | {len(retained)} |",
        f"| Blocking results | {blocking} |",
        f"| Undetermined results | {undetermined} |",
        "",
    ]
    for key in ("commit", "dart", "flutter", "build_params"):
        if key in inputs:
            lines.append(f"- {key}: `{markdown_cell(inputs[key])}`")
    lines.append("")
    lines.append("### Reviewed entries")
    lines.append("")
    lines.append("| Review item | Filtered |")
    lines.append("| :--- | ---: |")
    for entry_id, count in filtered_by.items():
        lines.append(f"| `{markdown_cell(entry_id)}` | {count} |")
    lines.append("")
    lines.append("### Verified artifacts")
    lines.append("")
    for name, digest in sorted(digests.items()):
        lines.append(f"- `{markdown_cell(name)}` · `{digest}`")
    lines.append("")
    lines.append("### CodeQL source entries")
    lines.append("")
    for pattern, entry in source_entries.items():
        lines.append(f"- `{markdown_cell(pattern)}` → `{markdown_cell(entry)}`")
    if artifact_url:
        lines.extend(["", f"Artifacts: {artifact_url}"])
    with open(path, "a", encoding="utf-8") as summary:
        summary.write("\n".join(lines) + "\n")


def write_failure_summary(path: Path | str | None, stage: str, message: str) -> None:
    if not path:
        return
    with open(path, "a", encoding="utf-8") as summary:
        summary.write(
            "\n## Compiled Web SARIF review\n\n"
            f"**Process failure ({markdown_cell(stage)}):** "
            f"{markdown_cell(message)}\n\n"
            "No report was uploaded. Preserved raw SARIF and diagnostics remain "
            "in the run artifacts.\n"
        )


def write_record(path: Path, record: dict[str, Any]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(
        json.dumps(record, indent=2, sort_keys=True, ensure_ascii=False) + "\n",
        encoding="utf-8",
    )


def write_github_outputs(path: Path | str | None, outputs: dict[str, str]) -> None:
    if not path:
        return
    with open(path, "a", encoding="utf-8") as stream:
        for key, value in outputs.items():
            stream.write(f"{key}={value}\n")


def main(
    argv: list[str] | None = None,
    *,
    env: Mapping[str, str] | None = None,
) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bundle", type=Path, default=Path("build/web"))
    parser.add_argument("--databases", required=True)
    parser.add_argument("--results", type=Path, required=True)
    parser.add_argument(
        "--manifest", type=Path, default=Path("tool/ci/web_scan_reviews.json")
    )
    parser.add_argument("--lockfile", type=Path, default=Path("pubspec.lock"))
    parser.add_argument("--pre-scan-digests", type=Path, required=True)
    parser.add_argument("--upload-sarif", type=Path, required=True)
    parser.add_argument("--review-json", type=Path, required=True)
    parser.add_argument("--inputs-file", type=Path)
    parser.add_argument("--sha", default=os.environ.get("GITHUB_SHA", ""))
    parser.add_argument("--artifact-url", default="")
    args = parser.parse_args(argv)

    active_env = os.environ if env is None else env
    summary_path = active_env.get("GITHUB_STEP_SUMMARY", "").strip()
    github_output_path = active_env.get("GITHUB_OUTPUT", "").strip()
    workspace_root = os.getcwd()
    temp_root = active_env.get("RUNNER_TEMP", "").strip() or tempfile.gettempdir()

    outputs = {"failed": "true", "blocking": "false"}
    try:
        review_json_path = resolve_confined_path(
            args.review_json, temp_root, stage="artifacts"
        )
    except ProcessFailure as exc:
        write_failure_summary(summary_path, exc.stage, str(exc))
        print(f"::error::[{exc.stage}] {exc}", file=sys.stderr)
        write_github_outputs(github_output_path, outputs)
        return 1

    try:
        inputs = read_inputs(
            resolve_confined_path(args.inputs_file, temp_root, stage="artifacts")
            if args.inputs_file is not None
            else None
        )
        manifest = resolve_confined_path(
            args.manifest, workspace_root, stage="manifest"
        )
        lockfile = resolve_confined_path(
            args.lockfile, workspace_root, stage="manifest"
        )
        bundle = resolve_confined_path(args.bundle, workspace_root, stage="artifacts")
        pre_scan = resolve_confined_path(
            args.pre_scan_digests, temp_root, stage="artifacts"
        )
        upload_sarif = resolve_confined_path(
            args.upload_sarif, temp_root, stage="reconciliation"
        )
        entries = apply_version_pins(load_entries(manifest), lockfile)
        verified = verify_inputs(bundle, args.databases, pre_scan)
        report, rules = load_report(args.results)
        decisions, filtered_by = review_results(report, rules, entries, verified)
        upload = reconcile(report, decisions)
        retained = [item for item in decisions if not item.filtered]
        blocking = sum(1 for item in retained if item.blocking)
        undetermined = sum(1 for item in retained if item.rule in REVIEWED_RULES)
        record = {
            "status": "completed",
            "commit": args.sha,
            "codeql_engine": report["runs"][0]["tool"]["driver"].get(
                "semanticVersion", ""
            ),
            "inputs": inputs,
            "artifact_digests": verified.digests,
            "source_entries": verified.source_entries,
            "review_entries": [
                {
                    "id": entry.id,
                    "rule": entry.rule,
                    "matcher": entry.matcher,
                    "source": f"{entry.source_path}:{entry.source_symbol}",
                    "package": entry.package,
                    "version": entry.version,
                    "enabled": entry.enabled,
                    "disabled_reason": entry.disabled_reason,
                }
                for entry in entries
            ],
            "raw_count": len(decisions),
            "filtered_count": len(decisions) - len(retained),
            "filtered_by": filtered_by,
            "retained_count": len(retained),
            "blocking_count": blocking,
            "undetermined_count": undetermined,
            "upload_sarif": str(upload_sarif),
            "results": [
                {
                    "index": item.index,
                    "ruleId": item.rule,
                    "location": item.location,
                    "securitySeverity": item.severity,
                    "decision": "filtered" if item.filtered else "retained",
                    "reviewId": item.review_id,
                    "reason": item.reason,
                    "blocking": item.blocking,
                }
                for item in decisions
            ],
        }
        upload_sarif.parent.mkdir(parents=True, exist_ok=True)
        upload_sarif.write_text(
            json.dumps(upload, indent=2, ensure_ascii=False) + "\n", encoding="utf-8"
        )
        write_record(review_json_path, record)
        write_summary(
            summary_path,
            sha=args.sha,
            engine=record["codeql_engine"],
            inputs=inputs,
            digests=verified.digests,
            source_entries=verified.source_entries,
            decisions=decisions,
            filtered_by=filtered_by,
            artifact_url=args.artifact_url,
        )
        outputs = {
            "failed": "false",
            "blocking": "true" if blocking else "false",
            "upload-sarif": str(upload_sarif),
            "review-json": str(review_json_path),
        }
        print(
            "Reviewed compiled Web SARIF: "
            f"{record['raw_count']} raw, {record['filtered_count']} filtered, "
            f"{record['retained_count']} retained, {blocking} blocking"
        )
        return 0
    except ProcessFailure as exc:
        write_record(
            review_json_path,
            {
                "status": "failed",
                "stage": exc.stage,
                "error": str(exc),
                "commit": args.sha,
            },
        )
        write_failure_summary(summary_path, exc.stage, str(exc))
        print(f"::error::[{exc.stage}] {exc}", file=sys.stderr)
        return 1
    finally:
        write_github_outputs(github_output_path, outputs)


if __name__ == "__main__":
    raise SystemExit(main())
