"""Check the CodeQL source archive against actual generated JavaScript."""

import hashlib
import json
import os
import re
from pathlib import Path
from zipfile import ZipFile


def reviewed_data(result, main, lines):
    """Match only audited data literals attributed to dart2js's RegExp helper."""
    rule = result["ruleId"]
    if rule not in {
        "js/useless-regexp-character-escape",
        "js/incomplete-hostname-regexp",
    }:
        return False
    if len(result["locations"]) != 1 or len(result.get("relatedLocations", [])) != 1:
        return False
    origin, sink = [
        result[key][0]["physicalLocation"] for key in ("locations", "relatedLocations")
    ]
    if any(loc["artifactLocation"]["uri"] != str(main) for loc in (origin, sink)):
        return False
    call = sink["region"]
    helper = lines[call["startLine"] - 1]
    index = call["startColumn"] - 1
    prefix = "try{return new RegExp("
    if (
        helper[index - len(prefix) : index + len("g,h)}catch(")]
        != prefix + "g,h)}catch("
    ):
        return False

    region = origin["region"]
    line = lines[region["startLine"] - 1]
    start = region["startColumn"] - 1
    value = line[start : region["endColumn"] - 1]
    if rule == "js/incomplete-hostname-regexp":
        # share_payload.dart fallback and file_selector's MethodChannel identifier.
        if value == "https://s.ssbrunner.com":
            return bool(
                re.fullmatch(
                    r'return (\w+)\.length===0\?"' + re.escape(value) + r'":\1\},', line
                )
            )
        if value == "plugins.flutter.io/file_selector":
            return bool(
                re.fullmatch(
                    r'\w+\.\w+=new \w+\.\w+\("'
                    + re.escape(value)
                    + r'",\w+\.\w+,null\)',
                    line,
                )
            )
        return False

    # characters 1.4.1, lib/src/grapheme_clusters/table.dart, _data.
    left = line.rfind('"', 0, start)
    right = line.find('"', start)
    return (
        value == r"\b"
        and left > 0
        and right > start
        and line[left - 1] == ":"
        and hashlib.sha256(line[left + 1 : right].encode()).hexdigest()
        == "371bbd525fb342f5811938f561db124eff7c855aab6f9d3275b131d6c37cdf91"
    )


bundle = Path("build/web")
databases = json.loads(os.environ["DATABASES"])
(database,) = databases.values()
with ZipFile(Path(database) / "src.zip") as sources:
    names = sources.namelist()
    for pattern in ("main.*.js", "drift_worker.*.js", "noise_bed_worker.*.js"):
        (target,) = [p for p in bundle.glob(pattern) if not p.name.endswith(".part.js")]
        (entry,) = [s for s in names if ("/" + s).endswith("/" + str(target))]
        if sources.read(entry) != target.read_bytes():
            raise SystemExit(f"CodeQL source differs from {target}")
        print("CodeQL extracted", entry)
        if pattern == "main.*.js":
            main = target
            lines = main.read_text().split("\n")

(report,) = Path(os.environ["RESULTS"]).glob("*.sarif")
(run,) = json.loads(report.read_text())["runs"]
tool = run["tool"]
rules = {
    rule["id"]: rule
    for component in [tool["driver"], *tool.get("extensions", [])]
    for rule in component.get("rules", [])
}
if "js/redos" not in rules:
    raise SystemExit("Missing js/redos analysis")
blocking = set()
for result in run["results"]:
    rule = result["ruleId"]
    severity = rules[rule].get("properties", {}).get("security-severity", 0)
    if rule == "js/redos" or float(severity) >= 7:
        if reviewed_data(result, main, lines):
            print(
                "Reviewed generated data",
                rule,
                result["locations"][0]["physicalLocation"],
            )
            continue
        blocking.add(rule)
        print(
            json.dumps(
                {
                    "rule": rule,
                    "location": result["locations"][0]["physicalLocation"],
                    "message": result["message"],
                }
            )
        )
if blocking:
    raise SystemExit(f"Blocking generated JavaScript findings: {sorted(blocking)}")
print("Passed /web-artifacts/javascript-typescript", os.environ["GITHUB_SHA"])
