"""Exercise the release worker with a fresh browser profile on loopback."""

import argparse
import contextlib
import os
import shutil
import signal
import subprocess
import tempfile
import threading
import time
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import unquote

parser = argparse.ArgumentParser()
parser.add_argument("browser", choices=["google-chrome", "firefox"])
parser.add_argument("--previous", type=Path, default=Path("build/web"))
args = parser.parse_args()
executable = "firefox" if args.browser == "firefox" else "google-chrome"
current = Path("build/web")
done = threading.Event()


class Fixture(SimpleHTTPRequestHandler):
    def __init__(self, *params):
        super().__init__(*params, directory=str(root))

    def end_headers(self):
        if isolated:
            self.send_header("Cross-Origin-Opener-Policy", "same-origin")
            self.send_header("Cross-Origin-Embedder-Policy", "credentialless")
        super().end_headers()

    def do_GET(self):
        if self.path.startswith("/log/"):
            message = unquote(self.path[5:])
            print(message, flush=True)
            self.send_response(204)
            self.end_headers()
            if message == "complete":
                done.set()
        else:
            super().do_GET()


def stage(folder):
    names = []
    for pattern in ["drift_worker.*.js", "sqlite3.*.wasm"]:
        (asset,) = folder.glob(pattern)
        shutil.copy(asset, root)
        names.append(asset.name)
    return f"?worker={names[0]}&wasm={names[1]}"


def launch_browser(command):
    if os.name == "posix":
        return subprocess.Popen(command, start_new_session=True)
    return subprocess.Popen(command)


def process_group_alive(pgid):
    try:
        os.killpg(pgid, 0)
    except ProcessLookupError:
        return False
    return True


def stop_browser(browser):
    if os.name != "posix":
        browser.terminate()
        try:
            browser.wait(timeout=10)
        except subprocess.TimeoutExpired:
            browser.kill()
            browser.wait(timeout=10)
        return
    try:
        os.killpg(browser.pid, signal.SIGTERM)
    except ProcessLookupError:
        return
    with contextlib.suppress(subprocess.TimeoutExpired):
        browser.wait(timeout=10)
    # Browser helper processes can outlive the main process and keep writing to
    # the profile while TemporaryDirectory removes it.
    if process_group_alive(browser.pid):
        with contextlib.suppress(ProcessLookupError):
            os.killpg(browser.pid, signal.SIGKILL)
    try:
        browser.wait(timeout=10)
    except subprocess.TimeoutExpired:
        browser.kill()
        browser.wait(timeout=10)
    deadline = time.monotonic() + 10
    while process_group_alive(browser.pid) and time.monotonic() < deadline:
        time.sleep(0.05)


with tempfile.TemporaryDirectory(dir=Path.home()) as tmp:
    root = Path(tmp) / "site"
    root.mkdir()
    subprocess.run(
        [
            "dart",
            "compile",
            "js",
            "tool/web/worker/browser_test.dart",
            "-o",
            root / "test.js",
        ],
        check=True,
    )
    previous = stage(args.previous)
    latest = stage(current)
    (root / "index.html").write_text(
        """<script>
    console.log = async message => {
      await fetch('/log/' + encodeURIComponent(message));
      if (message === 'database passed') {
        if (location.search.includes('seed')) location.replace('LATEST');
        else await fetch('/log/complete');
      }
    };
    window.onerror = message => console.log(message);
    window.onunhandledrejection = event => console.log(String(event.reason));
    </script><script src="test.js"></script>""".replace("LATEST", latest)
    )
    subprocess.run([executable, "--version"], check=True)
    for isolated in [True, False]:
        done.clear()
        profile = Path(tmp) / str(isolated)
        profile.mkdir()
        flags = (
            ["-headless", "-no-remote", "-profile", profile]
            if executable == "firefox"
            else ["--headless", f"--user-data-dir={profile}"]
        )
        with ThreadingHTTPServer(("127.0.0.1", 0), Fixture) as server:
            threading.Thread(target=server.serve_forever, daemon=True).start()
            url = f"http://127.0.0.1:{server.server_port}/{previous}&seed"
            with launch_browser([executable, *flags, url]) as browser:
                try:
                    if not done.wait(60):
                        raise SystemExit(
                            f"Browser database failed, isolated={isolated}"
                        )
                finally:
                    server.shutdown()
                    stop_browser(browser)
