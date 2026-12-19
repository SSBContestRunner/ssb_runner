"""Build using isolated package graphs. Never edit a shared hosted package."""

import hashlib
import json
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path
from urllib.parse import unquote, urlparse

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]
WEB = ROOT / "web"
JS = "drift_worker.js"
WASM = "sqlite3.wasm"
LOCK = HERE / "assets.json"
DART = shutil.which("dart") or ROOT / ".fvm/flutter_sdk/bin/dart"
FLAGS = ["-O4", "--no-source-maps"]
TRACE = "bb8c2e756526dbcc5362f88393e3b050a109c5e2aefc99cc3a53176e158cd648"


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def require(ok, message):
    if not ok:
        raise SystemExit(message)


def run(args, cwd, timeout=600):
    subprocess.run(args, cwd=cwd, check=True, timeout=timeout)


def version(root, name):
    lock = (root / "pubspec.lock").read_text()
    return re.search(rf'^  {name}:\n(?:    .*\n)+?    version: "([^"]+)"', lock, re.M)[
        1
    ]


def inputs():
    versions = {}
    for name in ["drift", "sqlite3", "stack_trace"]:
        versions[name] = version(HERE, name)
        require(version(ROOT, name) == versions[name], f"{name} lock mismatch")
    return dict(
        versions=versions,
        sdk="3.14.3",
        flags=FLAGS,
        source=TRACE,
        **{
            p: digest(HERE / p)
            for p in ["pubspec.lock", "drift_worker.dart", "scanner.inc", "worker.py"]
        },
    )


def prepare(root, tmp):
    cfg = Path(".dart_tool/package_config.json")
    data = json.loads((root / cfg).read_text())
    packages = {p["name"]: p for p in data["packages"]}
    paths = {}
    for name, v in inputs()["versions"].items():
        path = Path(unquote(urlparse(packages[name]["rootUri"]).path))
        require(path.name == f"{name}-{v}", f"unexpected {name} source: {path}")
        paths[name] = path
    wasm = paths["drift"] / "extension/devtools/build" / WASM
    require(digest(wasm) == digest(WEB / WASM), f"{wasm} != {WEB / WASM}")
    patched = tmp / "stack_trace"
    shutil.copytree(paths["stack_trace"], patched)
    file = patched / "lib/src/trace.dart"
    require(digest(file) == TRACE, "stack_trace source changed")
    source = file.read_text()
    start = source.index("/// A RegExp to match Firefox and Safari")
    end = source.index("/// A RegExp to match this package", start)
    source = source[:start] + (HERE / "scanner.inc").read_text() + "\n" + source[end:]
    file.write_text(
        source.replace("trace.contains(_firefoxSafariTrace)", "_hasBrowserFrame(trace)")
    )
    packages["stack_trace"]["rootUri"] = patched.as_uri() + "/"
    (tmp / cfg).parent.mkdir(exist_ok=True)
    (tmp / cfg).write_text(json.dumps(data))
    return tmp / cfg


def compile_worker(tmp):
    cfg = prepare(HERE, tmp)
    shutil.copy(HERE / "drift_worker.dart", tmp)
    run(
        [
            DART,
            "compile",
            "js",
            *FLAGS,
            "--packages=" + str(cfg),
            "-o",
            JS,
            "drift_worker.dart",
        ],
        tmp,
    )
    return (tmp / JS).read_bytes()


def test(tmp):
    shutil.copy(HERE / "trace_test.dart", tmp)
    run([DART, "--enable-asserts", "trace_test.dart"], tmp, 30)
    scanner = (HERE / "scanner.inc").read_text()
    require(scanner.count("trace[i]") == 1, "review scan instrumentation")
    (tmp / "linear.dart").write_text(
        "int visits = 0;\n"
        + scanner.replace("final c = trace[i];", "visits++; final c = trace[i];")
        + (HERE / "linear.inc").read_text()
    )
    run([DART, "--enable-asserts", "linear.dart"], tmp, 30)


def clean(js):
    for path in js:
        require(
            b"[.0-9A-Za-z_$/<]|" not in path.read_bytes(),
            f"unsafe stack recognizer in {path}",
        )


def verify(out=None):
    expected = json.loads(LOCK.read_text())
    actual = inputs()
    for name in [JS, WASM]:
        actual[name] = digest(WEB / name)
    require(actual == expected, f"expected {expected}\nfound {actual}")
    clean([WEB / JS])
    if out:
        clean(out.rglob("*.js"))
        main = None
        for name in ["main.js", JS, WASM]:
            stem, ext = name.split(".")
            files = list(out.glob(f"{stem}.*.{ext}"))
            if stem == "main":
                files = [p for p in files if not p.name.endswith(".part.js")]
            require(len(files) == 1 and not (out / name).exists(), str(files))
            path = files[0]
            sha = digest(path)
            print(path, sha)
            require(path.name == f"{stem}.{sha[:8]}.{ext}", path.name)
            if name != "main.js":
                require(sha == expected[name], name)
            for target in [
                "index.html",
                "sw.js",
                "flutter_bootstrap.js" if stem == "main" else main,
            ]:
                require(
                    set(
                        re.findall(
                            rf"(?<![\w.]){stem}(?:\.[a-f0-9]+)?\.{ext}\b",
                            (out / target).read_text(),
                        )
                    )
                    == {path.name},
                    f"{target} missing or conflicting reference to {path.name}",
                )
            if stem == "main":
                main = path.name


def app(tmp, command):
    for name in [
        "pubspec.yaml",
        "pubspec.lock",
        ".metadata",
        "l10n.yaml",
        ".flutter-plugins-dependencies",
        ".dart_tool/package_graph.json",
        "lib",
        "packages",
        "web",
        "fonts",
        "assets",
        "fixtures/leaderboard/content",
    ]:
        src = ROOT / name
        dst = tmp / name
        dst.parent.mkdir(parents=True, exist_ok=True)
        if src.is_dir():
            shutil.copytree(src, dst)
        elif src.exists():
            shutil.copy(src, dst)
    prepare(ROOT, tmp)
    output = next(arg for arg in command if arg.startswith("--output="))
    command.remove(output)
    run([*command, "--no-pub"], tmp)
    shutil.copytree(tmp / "build/web", ROOT / output.split("=", 1)[1])


if __name__ == "__main__":
    mode, *args = sys.argv[1:]
    sdk = subprocess.check_output([DART, "--version"], text=True)
    print(sdk)
    require("version: " + inputs()["sdk"] + " " in sdk, "wrong Dart SDK")
    if mode in ("check", "update"):
        run([DART, "pub", "get", "--enforce-lockfile"], HERE)
        with tempfile.TemporaryDirectory() as a, tempfile.TemporaryDirectory() as b:
            first = compile_worker(Path(a))
            test(Path(a))
            require(first == compile_worker(Path(b)), "non-reproducible Worker")
            clean([Path(a) / JS])
            if mode == "update":
                (WEB / JS).write_bytes(first)
                LOCK.write_text(
                    json.dumps(
                        dict(
                            inputs(),
                            **{name: digest(WEB / name) for name in [JS, WASM]},
                        ),
                        indent=2,
                    )
                    + "\n"
                )
            require(
                first == (WEB / JS).read_bytes(),
                f"{JS}: rebuilt {digest(Path(a) / JS)}, committed {digest(WEB / JS)}",
            )
    elif mode == "app":
        with tempfile.TemporaryDirectory() as tmp:
            app(Path(tmp), args)
    elif mode != "verify":
        raise SystemExit("expected check, update, app or verify [output]")
    verify(Path(args[0]) if mode == "verify" and args else None)
