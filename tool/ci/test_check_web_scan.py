"""Unit tests for tool/ci/check_web_scan.py."""

from __future__ import annotations

import contextlib
import hashlib
import io
import json
import os
import shutil
import tempfile
import time
import unittest
import zipfile
from pathlib import Path
from typing import Any
from unittest import mock

import check_web_scan as cws

MAIN_NAME = "main.aaaa.js"
WORKER_NAME = "drift_worker.bbbb.js"
NOISE_NAME = "noise_bed_worker.cccc.js"
MAIN_URI = f"build/web/{MAIN_NAME}"
DATA_LITERAL = r"abc\bdef"
SHARE_URL = "https://s.ssbrunner.com"
CHANNEL_NAME = "plugins.flutter.io/file_selector"

RULES = [
    {
        "id": "js/useless-regexp-character-escape",
        "name": "Useless escape",
        "properties": {"security-severity": "7.5"},
    },
    {
        "id": "js/incomplete-hostname-regexp",
        "name": "Incomplete hostname",
        "properties": {"security-severity": "7.5"},
    },
    {
        "id": "js/redos",
        "name": "ReDoS",
        "properties": {"security-severity": "9.0"},
    },
    {
        "id": "js/unrelated-warning",
        "name": "Unrelated",
        "properties": {"security-severity": "3.0"},
    },
]


def main_lines(variant: int = 0) -> list[str]:
    """Build a minimal dart2js-shaped main program with stable audited data."""
    helper = 'o=function(g,h){try{return new RegExp(g,h)}catch(n){return n}}(a,"")'
    value = "q" if variant == 0 else "renamed_value"
    helper_call = "s" if variant == 0 else "pattern"
    replaced = "r" if variant == 0 else "cleaned"
    sanitizer = '"/+?"' if variant == 2 else '"/+$"'
    replacement = '"kept"' if variant == 3 else '""'
    return [
        helper,
        f'var t={{e:"{DATA_LITERAL}"}}',
        f"aR3(a){{var s,r,q={value}.bI3()",
        f"{helper_call}=A.b6({sanitizer},!0,!1,!1,!1)",
        f"{replaced}=A.cS({value},{helper_call},{replacement})",
        f'return {replaced}.length===0?"{SHARE_URL}":{replaced}}},',
        f'B.aqR=new A.qT("{CHANNEL_NAME}",B.dm,null)',
        f'new RegExp("{SHARE_URL}")',
        f'B.aqR=new A.qT("{CHANNEL_NAME}",B.dm,aCodec)',
    ]


class Harness:
    def __init__(self, directory: Path, *, variant: int = 0) -> None:
        self.root = Path(directory)
        self.bundle = self.root / "build/web"
        self.bundle.mkdir(parents=True)
        self.lines = main_lines(variant)
        self.helper_column = self.lines[0].index("RegExp(g") + len("RegExp(") + 1
        self.data_column = self.lines[1].index("\\b") + 1
        self.share_column = self.lines[5].index(SHARE_URL) + 1
        self.channel_column = self.lines[6].index(CHANNEL_NAME) + 1
        for name in (MAIN_NAME, WORKER_NAME, NOISE_NAME):
            content = "\n".join(self.lines) if name == MAIN_NAME else f"// {name}\n"
            (self.bundle / name).write_text(content, encoding="utf-8")
        (self.bundle / "main.dart.js_1.part.js").write_text(
            "// part\n", encoding="utf-8"
        )

        self.database = self.root / "db"
        self.database.mkdir()
        with zipfile.ZipFile(self.database / "src.zip", "w") as archive:
            for name in (MAIN_NAME, WORKER_NAME, NOISE_NAME):
                archive.writestr(f"build/web/{name}", (self.bundle / name).read_bytes())

        self.pre_scan = self.root / "pre.sha256"
        assets = sorted(self.bundle.glob("*.js")) + sorted(self.bundle.glob("*.wasm"))
        self.pre_scan.write_text(
            "".join(
                f"{hashlib.sha256(asset.read_bytes()).hexdigest()}  {asset}\n"
                for asset in assets
            ),
            encoding="utf-8",
        )

        self.lockfile = self.root / "pubspec.lock"
        self.lockfile.write_text(
            '  characters:\n    version: "1.4.1"\n'
            '  file_selector_platform_interface:\n    version: "2.7.0"\n',
            encoding="utf-8",
        )
        self.manifest = self.root / "reviews.json"
        production = (Path(__file__).parent / "web_scan_reviews.json").read_text(
            encoding="utf-8"
        )
        self.manifest.write_text(
            production.replace(
                "371bbd525fb342f5811938f561db124eff7c855aab6f9d3275b131d6c37cdf91",
                hashlib.sha256(DATA_LITERAL.encode()).hexdigest(),
            ),
            encoding="utf-8",
        )
        self.results = self.root / "results"
        self.results.mkdir()
        self.raw = self.results / "raw.sarif"
        self.upload = self.root / "upload.sarif"
        self.record = self.root / "review.json"
        self.summary = self.root / "summary.md"
        self.github_output = self.root / "outputs.env"
        self.inputs_file = self.root / "inputs.env"
        self.inputs_file.write_text("dart=Dart 3.9.0\nbuild_params=base-href=/\n")

    def result(
        self,
        rule: str,
        line: int,
        start: int,
        length: int,
        *,
        related: int = 1,
        uri: str = MAIN_URI,
        fingerprint: str = "",
    ) -> dict[str, Any]:
        return {
            "ruleId": rule,
            "kind": "fail",
            "level": "error",
            "message": {"text": rule},
            "locations": [
                {
                    "physicalLocation": {
                        "artifactLocation": {"uri": uri},
                        "region": {
                            "startLine": line,
                            "startColumn": start,
                            "endLine": line,
                            "endColumn": start + length,
                        },
                    }
                }
            ],
            "relatedLocations": [self.related_location()] * related,
            "fingerprints": {"primaryLocationLineHash": fingerprint or rule},
            "properties": {"tags": ["security"]},
        }

    def related_location(self) -> dict[str, Any]:
        return {
            "physicalLocation": {
                "artifactLocation": {"uri": MAIN_URI},
                "region": {
                    "startLine": 1,
                    "startColumn": self.helper_column,
                    "endLine": 1,
                    "endColumn": self.helper_column + 1,
                },
            }
        }

    def grapheme(self, **kwargs: Any) -> dict[str, Any]:
        return self.result(
            "js/useless-regexp-character-escape",
            2,
            self.data_column,
            2,
            **kwargs,
        )

    def share(self, **kwargs: Any) -> dict[str, Any]:
        return self.result(
            "js/incomplete-hostname-regexp",
            6,
            self.share_column,
            len(SHARE_URL),
            **kwargs,
        )

    def channel(self, **kwargs: Any) -> dict[str, Any]:
        return self.result(
            "js/incomplete-hostname-regexp",
            7,
            self.channel_column,
            len(CHANNEL_NAME),
            **kwargs,
        )

    def write_report(self, results: list[dict[str, Any]], *, rules: Any = None) -> None:
        payload = {
            "version": "2.1.0",
            "$schema": "https://json.schemastore.org/sarif-2.1.0.json",
            "runs": [
                {
                    "tool": {
                        "driver": {
                            "name": "CodeQL",
                            "semanticVersion": "2.22.0",
                            "rules": RULES if rules is None else rules,
                        }
                    },
                    "results": results,
                    "properties": {"analysis": "web"},
                }
            ],
        }
        self.raw.write_text(json.dumps(payload, indent=2), encoding="utf-8")

    def arguments(self) -> dict[str, str]:
        return {
            "--bundle": str(self.bundle),
            "--databases": json.dumps({"javascript-typescript": str(self.database)}),
            "--results": str(self.results),
            "--manifest": str(self.manifest),
            "--lockfile": str(self.lockfile),
            "--pre-scan-digests": str(self.pre_scan),
            "--upload-sarif": str(self.upload),
            "--review-json": str(self.record),
            "--inputs-file": str(self.inputs_file),
            "--sha": "abc123",
            "--artifact-url": "https://example.test/actions/runs/1",
        }

    def env(self) -> dict[str, str]:
        return {
            "RUNNER_TEMP": str(self.root),
            "GITHUB_STEP_SUMMARY": str(self.summary),
            "GITHUB_OUTPUT": str(self.github_output),
        }

    def run(
        self,
        overrides: dict[str, str] | None = None,
        env: dict[str, str] | None = None,
    ) -> int:
        values = self.arguments()
        values.update(overrides or {})
        argv = [item for pair in values.items() for item in pair]
        active_env = self.env() if env is None else env
        with (
            contextlib.redirect_stdout(io.StringIO()),
            contextlib.redirect_stderr(io.StringIO()),
        ):
            return cws.main(argv, env=active_env)

    def audited_results(self) -> list[dict[str, Any]]:
        return (
            [self.grapheme(fingerprint=f"data-{index}") for index in range(28)]
            + [self.share()]
            + [self.channel()]
        )

    def review_record(self) -> dict[str, Any]:
        return json.loads(self.record.read_text(encoding="utf-8"))

    def uploaded(self) -> dict[str, Any]:
        return json.loads(self.upload.read_text(encoding="utf-8"))

    def outputs(self) -> dict[str, str]:
        return dict(
            line.split("=", 1)
            for line in self.github_output.read_text().splitlines()
            if "=" in line
        )


class CheckWebScanTest(unittest.TestCase):
    def setUp(self) -> None:
        self.original_cwd = os.getcwd()
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.harness = Harness(Path(self.temp.name))
        os.chdir(self.harness.root)
        self.addCleanup(os.chdir, self.original_cwd)

    def make_outside_directory(self, label: str) -> Path:
        directory = Path(
            tempfile.mkdtemp(
                prefix=f"{self.harness.root.name}-{label}-",
                dir=self.harness.root.parent,
            )
        )
        self.addCleanup(shutil.rmtree, directory, True)
        return directory

    def audited_results(self) -> list[dict[str, Any]]:
        return (
            [self.harness.grapheme(fingerprint=f"data-{index}") for index in range(28)]
            + [self.harness.share()]
            + [self.harness.channel()]
        )

    def test_filters_all_three_audited_categories(self) -> None:
        raw_results = self.audited_results()
        self.harness.write_report(raw_results)
        raw_bytes = self.harness.raw.read_bytes()

        self.assertEqual(self.harness.run(), 0)
        record = self.harness.review_record()
        self.assertEqual(record["status"], "completed")
        self.assertEqual(record["raw_count"], 30)
        self.assertEqual(record["filtered_count"], 30)
        self.assertEqual(record["retained_count"], 0)
        self.assertEqual(record["blocking_count"], 0)
        self.assertEqual(record["filtered_by"]["characters-grapheme-cluster-table"], 28)
        self.assertEqual(record["filtered_by"]["share-payload-default-base-url"], 1)
        self.assertEqual(record["filtered_by"]["file-selector-method-channel-name"], 1)
        self.assertEqual(self.harness.uploaded()["runs"][0]["results"], [])
        self.assertEqual(self.harness.raw.read_bytes(), raw_bytes)
        self.assertEqual(self.harness.outputs()["blocking"], "false")
        self.assertEqual(self.harness.outputs()["failed"], "false")
        self.assertIn("Compiled Web SARIF review", self.harness.summary.read_text())

    def test_renamed_variables_and_shifted_locations_still_match(self) -> None:
        harness = Harness(Path(self.temp.name) / "variant", variant=1)
        results = [
            harness.grapheme(),
            harness.share(),
            harness.channel(),
        ]
        for result in results:
            for region in (
                result["locations"][0]["physicalLocation"]["region"],
                result["relatedLocations"][0]["physicalLocation"]["region"],
            ):
                region["startLine"] += 40
                region["endLine"] += 40
        patched_lines = ["// shifted"] * 40 + harness.lines
        (harness.bundle / MAIN_NAME).write_text(
            "\n".join(patched_lines), encoding="utf-8"
        )
        harness.pre_scan.write_text(
            "".join(
                f"{hashlib.sha256(asset.read_bytes()).hexdigest()}  {asset}\n"
                for asset in sorted(harness.bundle.glob("*.js"))
            ),
            encoding="utf-8",
        )
        with zipfile.ZipFile(harness.database / "src.zip", "w") as archive:
            for name in (MAIN_NAME, WORKER_NAME, NOISE_NAME):
                archive.writestr(
                    f"build/web/{name}", (harness.bundle / name).read_bytes()
                )
        harness.helper_column = patched_lines[40].index("RegExp(g") + len("RegExp(") + 1
        harness.write_report(results)

        self.assertEqual(harness.run(), 0)
        self.assertEqual(harness.review_record()["filtered_count"], 3)
        self.assertEqual(harness.uploaded()["runs"][0]["results"], [])

    def test_unmatched_same_rule_results_are_retained(self) -> None:
        changed = self.harness.grapheme()
        changed["message"]["text"] = "changed table"
        original_source = self.harness.bundle.joinpath(MAIN_NAME).read_text()
        self.harness.bundle.joinpath(MAIN_NAME).write_text(
            original_source.replace(DATA_LITERAL, r"abc\bXef"), encoding="utf-8"
        )
        self.harness.pre_scan.write_text(
            "".join(
                f"{hashlib.sha256(asset.read_bytes()).hexdigest()}  {asset}\n"
                for asset in sorted(self.harness.bundle.glob("*.js"))
            ),
            encoding="utf-8",
        )
        with zipfile.ZipFile(self.harness.database / "src.zip", "w") as archive:
            for name in (MAIN_NAME, WORKER_NAME, NOISE_NAME):
                archive.writestr(
                    f"build/web/{name}", (self.harness.bundle / name).read_bytes()
                )

        results = [
            changed,
            self.harness.result(
                "js/incomplete-hostname-regexp",
                8,
                self.harness.lines[7].index(SHARE_URL) + 1,
                len(SHARE_URL),
            ),
            self.harness.result(
                "js/incomplete-hostname-regexp",
                6,
                self.harness.share_column,
                len(SHARE_URL),
                related=2,
            ),
            self.harness.share(uri=f"build/web/{WORKER_NAME}"),
            self.harness.result(
                "js/incomplete-hostname-regexp",
                9,
                self.harness.lines[8].index(CHANNEL_NAME) + 1,
                len(CHANNEL_NAME),
            ),
        ]
        self.harness.write_report(results)

        self.assertEqual(self.harness.run(), 0)
        record = self.harness.review_record()
        self.assertEqual(record["filtered_count"], 0)
        self.assertEqual(record["retained_count"], 5)
        self.assertEqual(record["blocking_count"], 5)
        self.assertEqual(record["undetermined_count"], 5)
        self.assertEqual(len(self.harness.uploaded()["runs"][0]["results"]), 5)
        self.assertEqual(self.harness.outputs()["blocking"], "true")

    def test_mixed_results_keep_order_and_report_blocking(self) -> None:
        retained = [
            self.harness.result("js/unrelated-warning", 1, 1, 3, fingerprint="low"),
            self.harness.result("js/redos", 1, 1, 3, fingerprint="redos"),
            self.harness.result(
                "js/incomplete-hostname-regexp", 8, 8, 3, fingerprint="high"
            ),
        ]
        self.harness.write_report([self.harness.grapheme(), *retained])

        self.assertEqual(self.harness.run(), 0)
        record = self.harness.review_record()
        self.assertEqual(record["filtered_count"], 1)
        self.assertEqual(record["retained_count"], 3)
        self.assertEqual(record["blocking_count"], 2)
        uploaded = self.harness.uploaded()["runs"][0]["results"]
        self.assertEqual(
            [item["fingerprints"]["primaryLocationLineHash"] for item in uploaded],
            ["low", "redos", "high"],
        )
        self.assertEqual(uploaded, retained)
        self.assertEqual(self.harness.outputs()["blocking"], "true")

    def test_valid_zero_results_produce_an_empty_upload_copy(self) -> None:
        self.harness.write_report([])

        self.assertEqual(self.harness.run(), 0)
        record = self.harness.review_record()
        self.assertEqual(record["status"], "completed")
        self.assertEqual(record["raw_count"], 0)
        self.assertEqual(record["retained_count"], 0)
        self.assertEqual(self.harness.uploaded()["runs"][0]["results"], [])
        self.assertEqual(self.harness.outputs()["failed"], "false")

    def test_process_failures_never_produce_an_upload_copy(self) -> None:
        self.harness.write_report(self.audited_results())
        scenarios = {}

        missing_entry = Harness(Path(self.temp.name) / "missing", variant=0)
        (missing_entry.bundle / NOISE_NAME).unlink()
        missing_entry.write_report(missing_entry.audited_results())
        scenarios["missing_worker"] = missing_entry

        changed_asset = Harness(Path(self.temp.name) / "digest", variant=0)
        (changed_asset.bundle / WORKER_NAME).write_text("// changed\n")
        changed_asset.write_report(changed_asset.audited_results())
        scenarios["asset_changed"] = changed_asset

        missing_query = Harness(Path(self.temp.name) / "query", variant=0)
        missing_query.write_report(
            missing_query.audited_results(),
            rules=[rule for rule in RULES if rule["id"] != "js/redos"],
        )
        scenarios["missing_query"] = missing_query

        corrupt = Harness(Path(self.temp.name) / "corrupt", variant=0)
        corrupt.raw.write_text("{not json", encoding="utf-8")
        scenarios["corrupt_report"] = corrupt

        bad_manifest = Harness(Path(self.temp.name) / "manifest", variant=0)
        bad_manifest.manifest.write_text("{}", encoding="utf-8")
        bad_manifest.write_report(bad_manifest.audited_results())
        scenarios["bad_manifest"] = bad_manifest

        for name, harness in scenarios.items():
            with self.subTest(scenario=name):
                self.assertEqual(harness.run(), 1)
                self.assertFalse(harness.upload.exists())
                record = harness.review_record()
                self.assertEqual(record["status"], "failed")
                self.assertEqual(harness.outputs()["failed"], "true")
                self.assertIn("Process failure", harness.summary.read_text())

    def test_dependency_drift_disables_only_that_entry(self) -> None:
        harness = Harness(Path(self.temp.name) / "version")
        harness.lockfile.write_text(
            '  characters:\n    version: "1.5.0"\n'
            '  file_selector_platform_interface:\n    version: "2.7.0"\n',
            encoding="utf-8",
        )
        harness.write_report(harness.audited_results())

        self.assertEqual(harness.run(), 0)
        record = harness.review_record()
        self.assertEqual(record["filtered_by"]["characters-grapheme-cluster-table"], 0)
        self.assertEqual(record["filtered_by"]["share-payload-default-base-url"], 1)
        self.assertEqual(record["filtered_by"]["file-selector-method-channel-name"], 1)
        reasons = [item["reason"] for item in record["results"] if item["blocking"]]
        self.assertTrue(any("characters is" in reason for reason in reasons))
        self.assertEqual(harness.outputs()["blocking"], "true")

    def test_workspace_arguments_must_stay_inside_the_workspace(self) -> None:
        outside = self.make_outside_directory("workspace")
        cases = {
            "manifest_parent": {"--manifest": str(outside / "reviews.json")},
            "manifest_relative": {"--manifest": "../outside-reviews.json"},
            "lockfile_absolute": {"--lockfile": str(outside / "pubspec.lock")},
            "bundle_is_workspace_root": {"--bundle": "."},
            "bundle_sibling_prefix": {
                "--bundle": str(self.make_outside_directory("sibling") / "web")
            },
        }
        for name, overrides in cases.items():
            with self.subTest(case=name):
                self.harness.write_report(self.harness.audited_results())
                self.assertEqual(self.harness.run(overrides=overrides), 1)
                self.assertFalse(self.harness.upload.exists())
                self.assertEqual(self.harness.outputs()["failed"], "true")

    def test_temp_arguments_must_stay_inside_runner_temp(self) -> None:
        outside = self.make_outside_directory("temp")
        cases = {
            "digests_absolute": {"--pre-scan-digests": str(outside / "web.sha256")},
            "digests_relative": {"--pre-scan-digests": "../web.sha256"},
            "inputs_absolute": {"--inputs-file": str(outside / "inputs.env")},
            "upload_sarif_relative": {"--upload-sarif": "../reviewed.sarif"},
            "review_json_absolute": {"--review-json": str(outside / "review.json")},
        }
        for name, overrides in cases.items():
            with self.subTest(case=name):
                self.harness.write_report(self.harness.audited_results())
                self.assertEqual(self.harness.run(overrides=overrides), 1)
                self.assertFalse(self.harness.upload.exists())
                self.assertEqual(self.harness.outputs()["failed"], "true")

    def test_symlinked_arguments_outside_the_root_are_rejected(self) -> None:
        outside = self.make_outside_directory("symlink")
        target = outside / "web.sha256"
        target.write_text("", encoding="utf-8")
        link = self.harness.root / "web-link.sha256"
        link.symlink_to(target)
        self.harness.write_report(self.harness.audited_results())

        self.assertEqual(
            self.harness.run(overrides={"--pre-scan-digests": str(link)}), 1
        )
        self.assertFalse(self.harness.upload.exists())
        self.assertEqual(self.harness.outputs()["failed"], "true")

    def test_out_of_bounds_review_json_is_never_written(self) -> None:
        outside = self.make_outside_directory("review")
        target = outside / "review.json"
        target.write_text("keep", encoding="utf-8")
        self.harness.write_report(self.harness.audited_results())

        self.assertEqual(self.harness.run(overrides={"--review-json": str(target)}), 1)
        self.assertEqual(target.read_text(encoding="utf-8"), "keep")
        self.assertFalse(self.harness.upload.exists())
        self.assertEqual(self.harness.outputs()["failed"], "true")
        self.assertIn("Process failure", self.harness.summary.read_text())

    def test_environment_drives_summary_and_outputs(self) -> None:
        self.harness.write_report(self.audited_results())

        ambient = self.make_outside_directory("ambient")
        with mock.patch.dict(os.environ, {"RUNNER_TEMP": str(ambient)}):
            self.assertEqual(self.harness.run(), 0)
        self.assertEqual(self.harness.outputs()["failed"], "false")
        self.assertEqual(self.harness.outputs()["blocking"], "false")
        self.assertEqual(
            self.harness.outputs()["upload-sarif"],
            os.path.realpath(self.harness.upload),
        )
        self.assertEqual(
            self.harness.outputs()["review-json"],
            os.path.realpath(self.harness.record),
        )
        self.assertIn("Compiled Web SARIF review", self.harness.summary.read_text())

    def test_missing_sanitizer_keeps_the_fallback_retained(self) -> None:
        for variant in (2, 3):
            with self.subTest(variant=variant):
                harness = Harness(
                    Path(self.temp.name) / f"sanitizer-{variant}", variant=variant
                )
                harness.write_report(harness.audited_results())

                self.assertEqual(harness.run(), 0)
                record = harness.review_record()
                self.assertEqual(
                    record["filtered_by"]["share-payload-default-base-url"], 0
                )
                self.assertEqual(record["filtered_count"], 29)
                self.assertEqual(record["blocking_count"], 1)
                self.assertEqual(harness.outputs()["blocking"], "true")

    def test_production_manifest_keeps_the_design_digest(self) -> None:
        manifest = json.loads(
            (Path(__file__).parent / "web_scan_reviews.json").read_text(
                encoding="utf-8"
            )
        )
        entries = {entry["id"]: entry for entry in manifest["entries"]}
        self.assertEqual(
            entries["characters-grapheme-cluster-table"]["content_sha256"],
            "371bbd525fb342f5811938f561db124eff7c855aab6f9d3275b131d6c37cdf91",
        )
        self.assertEqual(
            entries["share-payload-default-base-url"]["source"]["path"],
            "lib/training/share_payload.dart",
        )
        self.assertEqual(
            entries["share-payload-default-base-url"]["literal"], SHARE_URL
        )
        self.assertEqual(
            entries["file-selector-method-channel-name"]["literal"], CHANNEL_NAME
        )


class TrailingSlashSanitizerTest(unittest.TestCase):
    def test_accepts_dollar_identifiers_and_parentheses_in_literals(self) -> None:
        lines = [
            '$s=$A.$b6("/+$",!0,!1)',
            '$r=$A.$cS(")",$s,"")',
        ]
        self.assertTrue(cws.has_trailing_slash_sanitizer(lines))

    def test_requires_both_the_literal_and_the_empty_replacement(self) -> None:
        self.assertFalse(
            cws.has_trailing_slash_sanitizer(['s=A.b6("/+?");', 'r=A.cS(s,"")'])
        )
        self.assertFalse(
            cws.has_trailing_slash_sanitizer(['s=A.b6("/+$");', 'r=A.cS(s,"kept")'])
        )
        self.assertFalse(cws.has_trailing_slash_sanitizer(['r=A.cS(s,"")']))
        self.assertFalse(cws.has_trailing_slash_sanitizer(['s=A.b6("/+$")']))

    def test_long_identifier_runs_stay_linear(self) -> None:
        window = [
            "identifier_chain_without_sanitizer=" + "a" * 200000,
            "call=a.b.c(" * 20000,
        ]
        started = time.monotonic()
        self.assertFalse(cws.has_trailing_slash_sanitizer(window))
        self.assertLess(time.monotonic() - started, 2.0)


if __name__ == "__main__":
    unittest.main()
