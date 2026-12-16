"""Exercise the release worker with a fresh browser profile on loopback."""

from __future__ import annotations

import argparse
import contextlib
import os
import shutil
import signal
import subprocess
import tempfile
import threading
import time
from collections.abc import Callable
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import cast
from urllib.parse import unquote


class _AssetServer(ThreadingHTTPServer):
    def __init__(
        self,
        server_address: tuple[str, int],
        handler_class: type[SimpleHTTPRequestHandler],
        *,
        root: Path,
        isolated: bool,
        done: threading.Event,
    ) -> None:
        self.root = root
        self.isolated = isolated
        self.done = done
        super().__init__(server_address, handler_class)


class _Fixture(SimpleHTTPRequestHandler):
    def __init__(self, *params, **kwargs) -> None:
        asset_server = cast(_AssetServer, params[2])
        super().__init__(*params, directory=str(asset_server.root), **kwargs)

    def end_headers(self) -> None:
        asset_server = cast(_AssetServer, self.server)
        if asset_server.isolated:
            self.send_header("Cross-Origin-Opener-Policy", "same-origin")
            self.send_header("Cross-Origin-Embedder-Policy", "credentialless")
        super().end_headers()

    def do_GET(self) -> None:
        if self.path.startswith("/log/"):
            message = unquote(self.path[5:])
            print(message, flush=True)
            self.send_response(204)
            self.end_headers()
            if message == "complete":
                cast(_AssetServer, self.server).done.set()
        else:
            super().do_GET()


def _stage_assets(folder: Path, root: Path) -> str:
    names: list[str] = []
    for pattern in ("drift_worker.*.js", "sqlite3.*.wasm"):
        (asset,) = folder.glob(pattern)
        shutil.copy(asset, root)
        names.append(asset.name)
    return f"?worker={names[0]}&wasm={names[1]}"


def _stop_posix_group(
    browser: subprocess.Popen[bytes],
    *,
    timeout: float,
    killpg: Callable[[int, int], None],
    sleep: Callable[[float], None],
) -> None:
    pgid = browser.pid
    with contextlib.suppress(ProcessLookupError):
        killpg(pgid, signal.SIGTERM)
    try:
        browser.wait(timeout=timeout)
    except subprocess.TimeoutExpired:
        with contextlib.suppress(ProcessLookupError):
            killpg(pgid, signal.SIGKILL)
        browser.wait()
    # Chromium helper processes (storage, IndexedDB, crashpad) may outlive the
    # root PID briefly and keep writing into the profile directory.
    with contextlib.suppress(ProcessLookupError):
        killpg(pgid, signal.SIGKILL)
    for _ in range(20):
        try:
            killpg(pgid, 0)
        except ProcessLookupError:
            return
        sleep(0.05)


def stop_browser(
    browser: subprocess.Popen[bytes],
    *,
    timeout: float = 10,
    killpg: Callable[[int, int], None] | None = None,
    sleep: Callable[[float], None] = time.sleep,
    use_process_group: bool | None = None,
) -> None:
    """Terminate the browser and any helper processes it spawned."""
    posix_mode = os.name == "posix" if use_process_group is None else use_process_group
    killpg_fn = getattr(os, "killpg", None) if killpg is None else killpg
    if posix_mode and killpg_fn is not None:
        _stop_posix_group(browser, timeout=timeout, killpg=killpg_fn, sleep=sleep)
        return

    browser.terminate()
    try:
        browser.wait(timeout=timeout)
    except subprocess.TimeoutExpired:
        browser.kill()
        browser.wait()


def cleanup_temp_dir(
    path: Path,
    *,
    attempts: int = 5,
    delay: float = 0.1,
    rmtree: Callable[[Path], None] = shutil.rmtree,
    sleep: Callable[[float], None] = time.sleep,
) -> None:
    """Remove a browser profile directory, tolerating brief file-handle lag."""
    for attempt in range(attempts):
        try:
            rmtree(path)
            return
        except OSError:
            if attempt + 1 < attempts:
                sleep(delay)
    shutil.rmtree(path, ignore_errors=True)


def main(argv: list[str] | None = None) -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("browser", choices=["google-chrome", "firefox"])
    parser.add_argument("--previous", type=Path, default=Path("build/web"))
    args = parser.parse_args(argv)
    executable = "firefox" if args.browser == "firefox" else "google-chrome"
    current = Path("build/web")
    done = threading.Event()

    with tempfile.TemporaryDirectory(
        dir=Path.home(), ignore_cleanup_errors=True
    ) as tmp:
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
        previous = _stage_assets(args.previous, root)
        latest = _stage_assets(current, root)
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
            with _AssetServer(
                ("127.0.0.1", 0),
                _Fixture,
                root=root,
                isolated=isolated,
                done=done,
            ) as server:
                threading.Thread(target=server.serve_forever, daemon=True).start()
                url = f"http://127.0.0.1:{server.server_port}/{previous}&seed"
                with subprocess.Popen(
                    [executable, *flags, url],
                    start_new_session=os.name == "posix",
                ) as browser:
                    try:
                        if not done.wait(60):
                            raise SystemExit(
                                f"Browser database failed, isolated={isolated}"
                            )
                    finally:
                        server.shutdown()
                        stop_browser(browser)
                        cleanup_temp_dir(profile)


if __name__ == "__main__":
    main()
