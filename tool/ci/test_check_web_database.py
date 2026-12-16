"""Unit tests for tool/ci/check_web_database.py."""

from __future__ import annotations

import errno
import shutil
import signal
import subprocess
import tempfile
import unittest
from pathlib import Path
from typing import Any, cast

import check_web_database as cwd


class _FakeBrowser:
    def __init__(self, *, pid: int = 4321, timeout_on_first_wait: bool = False) -> None:
        self.pid = pid
        self.timeout_on_first_wait = timeout_on_first_wait
        self.terminate_calls = 0
        self.kill_calls = 0
        self.wait_calls: list[float | None] = []

    def terminate(self) -> None:
        self.terminate_calls += 1

    def kill(self) -> None:
        self.kill_calls += 1

    def wait(self, timeout: float | None = None) -> int:
        self.wait_calls.append(timeout)
        if self.timeout_on_first_wait and len(self.wait_calls) == 1:
            raise subprocess.TimeoutExpired(cmd="chrome", timeout=timeout or 0)
        return 0


class CheckWebDatabaseTests(unittest.TestCase):
    def test_stop_browser_posix_kills_stragglers_and_polls_group(self) -> None:
        browser = _FakeBrowser()
        signals: list[tuple[int, int]] = []
        sleeps: list[float] = []
        probe_count = 0

        def fake_killpg(pgid: int, sig: int) -> None:
            nonlocal probe_count
            signals.append((pgid, sig))
            if sig == 0:
                probe_count += 1
                if probe_count >= 2:
                    raise ProcessLookupError

        cwd.stop_browser(
            cast(Any, browser),
            timeout=10,
            killpg=fake_killpg,
            sleep=sleeps.append,
            use_process_group=True,
        )

        self.assertEqual(
            signals,
            [
                (4321, signal.SIGTERM),
                (4321, signal.SIGKILL),
                (4321, 0),
                (4321, 0),
            ],
        )
        self.assertEqual(browser.wait_calls, [10])
        self.assertEqual(sleeps, [0.05])

    def test_stop_browser_posix_timeout_escalates_to_sigkill(self) -> None:
        browser = _FakeBrowser(timeout_on_first_wait=True)
        signals: list[tuple[int, int]] = []

        def fake_killpg(pgid: int, sig: int) -> None:
            signals.append((pgid, sig))
            if sig == 0:
                raise ProcessLookupError

        cwd.stop_browser(
            cast(Any, browser),
            timeout=5,
            killpg=fake_killpg,
            sleep=lambda _delay: None,
            use_process_group=True,
        )

        self.assertEqual(
            signals,
            [
                (4321, signal.SIGTERM),
                (4321, signal.SIGKILL),
                (4321, signal.SIGKILL),
                (4321, 0),
            ],
        )
        self.assertEqual(browser.wait_calls, [5, None])

    def test_stop_browser_non_posix_fallback(self) -> None:
        clean_browser = _FakeBrowser()
        cwd.stop_browser(
            cast(Any, clean_browser),
            timeout=7,
            use_process_group=False,
        )
        self.assertEqual(clean_browser.terminate_calls, 1)
        self.assertEqual(clean_browser.kill_calls, 0)
        self.assertEqual(clean_browser.wait_calls, [7])

        stuck_browser = _FakeBrowser(timeout_on_first_wait=True)
        cwd.stop_browser(
            cast(Any, stuck_browser),
            timeout=7,
            use_process_group=False,
        )
        self.assertEqual(stuck_browser.terminate_calls, 1)
        self.assertEqual(stuck_browser.kill_calls, 1)
        self.assertEqual(stuck_browser.wait_calls, [7, None])

    def test_cleanup_temp_dir_retries_transient_enotempty(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            profile = Path(tmp) / "False"
            (profile / "Default").mkdir(parents=True)
            (profile / "Default" / "lock").write_text("busy", encoding="utf-8")

            attempts = 0
            sleeps: list[float] = []

            def flaky_rmtree(target: Path) -> None:
                nonlocal attempts
                attempts += 1
                if attempts < 3:
                    raise OSError(errno.ENOTEMPTY, "Directory not empty", str(target))
                shutil.rmtree(target)

            cwd.cleanup_temp_dir(
                profile,
                attempts=5,
                delay=0.1,
                rmtree=flaky_rmtree,
                sleep=sleeps.append,
            )

            self.assertFalse(profile.exists())
            self.assertEqual(attempts, 3)
            self.assertEqual(sleeps, [0.1, 0.1])

    def test_cleanup_temp_dir_tolerates_persistent_errors(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            profile = Path(tmp) / "still-busy"
            profile.mkdir()
            attempts = 0
            sleeps: list[float] = []

            def failing_rmtree(target: Path) -> None:
                nonlocal attempts
                attempts += 1
                raise OSError(errno.ENOTEMPTY, "Directory not empty", str(target))

            cwd.cleanup_temp_dir(
                profile,
                attempts=3,
                delay=0.05,
                rmtree=failing_rmtree,
                sleep=sleeps.append,
            )

            self.assertEqual(attempts, 3)
            self.assertEqual(sleeps, [0.05, 0.05])
            self.assertFalse(profile.exists())


if __name__ == "__main__":
    unittest.main()
