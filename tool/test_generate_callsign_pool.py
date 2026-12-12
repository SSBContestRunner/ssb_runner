"""Unit tests for tool/generate_callsign_pool.py."""

import contextlib
import io
import os
import sqlite3
import tempfile
import unittest
from pathlib import Path
from unittest import mock

import generate_callsign_pool as gcp

DEFAULT_EXISTING_REL = "existing.txt"
DEFAULT_OUT_REL = "out.txt"
PHONE_FLAG = "--phone-only"
ALL_MODES_FLAG = "--all-modes"
EXISTING_FLAG = "--existing"
OUT_FLAG = "--out"
MIN_RATE_FLAG = "--min-rate"


def _create_scp_db(
    db_path: Path,
    rows: list[tuple[str, int, int]],
    generated: str = "2026-12-01T00:00:00Z",
) -> None:
    """Create a minimal SCP.DB SQLite fixture at db_path."""
    with contextlib.closing(sqlite3.connect(db_path)) as conn:
        conn.execute("CREATE TABLE metadata (key TEXT PRIMARY KEY, value TEXT)")
        conn.execute(
            "CREATE TABLE callsigns ("
            "callsign TEXT PRIMARY KEY, annual_rate INTEGER, modes INTEGER)"
        )
        conn.executemany(
            "INSERT INTO metadata (key, value) VALUES (?, ?)",
            [
                ("generated", generated),
                ("callsigns", str(len(rows))),
                ("total_qsos", "9999"),
            ],
        )
        conn.executemany(
            "INSERT INTO callsigns (callsign, annual_rate, modes) VALUES (?, ?, ?)",
            rows,
        )
        conn.commit()


class GenerateCallsignPoolTests(unittest.TestCase):
    def setUp(self) -> None:
        self._orig_cwd = os.getcwd()
        self._tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self._cleanup)
        self.root = Path(self._tmp.name)
        self.workspace = self.root / "workspace"
        self.workspace.mkdir()
        os.chdir(self.workspace)

    def _cleanup(self) -> None:
        os.chdir(self._orig_cwd)
        self._tmp.cleanup()

    def _run_main(
        self,
        argv: list[str],
        env: dict[str, str],
    ) -> str:
        buf = io.StringIO()
        with (
            mock.patch.dict(os.environ, env, clear=True),
            contextlib.redirect_stdout(buf),
        ):
            gcp.main(argv)
        return buf.getvalue()

    def test_merge_dedup_filtering_and_normalisation(self) -> None:
        db_path = self.root / "SCP.DB"
        _create_scp_db(
            db_path,
            [
                ("k1abc", 150, 2),
                ("W6XYZ!", 200, 3),
                ("n0cw", 300, 1),
                ("VE3LOW", 50, 2),
                ("...", 500, 2),
                ("DL1DUP", 120, 2),
            ],
        )
        existing_file = self.workspace / DEFAULT_EXISTING_REL
        existing_file.write_text("dl1dup\n  ja1/p \n***\n\nk9old\n", encoding="utf-8")

        output = self._run_main(
            [
                EXISTING_FLAG,
                DEFAULT_EXISTING_REL,
                MIN_RATE_FLAG,
                "100",
                PHONE_FLAG,
                OUT_FLAG,
                DEFAULT_OUT_REL,
            ],
            {gcp.SCP_DB_ENV: str(db_path)},
        )

        result = (self.workspace / DEFAULT_OUT_REL).read_text(encoding="utf-8")
        self.assertEqual(result, "DL1DUP\nJA1/P\nK1ABC\nK9OLD\nW6XYZ\n")
        self.assertIn("SCP metadata.generated  : 2026-12-01T00:00:00Z", output)
        self.assertIn("illegal chars cleaned   : 3", output)
        self.assertIn("empty after normalise   : 2", output)

    def test_all_modes_includes_non_phone_entries(self) -> None:
        db_path = self.root / "SCP.DB"
        _create_scp_db(db_path, [("N0CW", 300, 1), ("K1SSB", 300, 2)])
        (self.workspace / DEFAULT_EXISTING_REL).write_text("", encoding="utf-8")

        self._run_main(
            [
                EXISTING_FLAG,
                DEFAULT_EXISTING_REL,
                ALL_MODES_FLAG,
                OUT_FLAG,
                DEFAULT_OUT_REL,
            ],
            {gcp.SCP_DB_ENV: str(db_path)},
        )

        result = (self.workspace / DEFAULT_OUT_REL).read_text(encoding="utf-8")
        self.assertEqual(result, "K1SSB\nN0CW\n")

    def test_s8707_rejects_path_traversal_on_existing_and_out(self) -> None:
        db_path = self.root / "SCP.DB"
        _create_scp_db(db_path, [("K1ABC", 150, 2)])
        (self.workspace / DEFAULT_EXISTING_REL).write_text("K1ABC\n", encoding="utf-8")

        outside = self.root / "outside.txt"
        outside.write_text("SECRET\n", encoding="utf-8")
        sibling = self.root / "workspace-sibling"
        sibling.mkdir()
        sibling_file = sibling / "file.txt"
        sibling_file.write_text("SIBLING\n", encoding="utf-8")

        bad_paths = [
            "../outside.txt",
            str(outside),
            ".",
            str(sibling_file),
            "../workspace-sibling/file.txt",
        ]

        for bad in bad_paths:
            with self.subTest(arg="existing", path=bad), self.assertRaises(ValueError):
                self._run_main(
                    [EXISTING_FLAG, bad, OUT_FLAG, DEFAULT_OUT_REL],
                    {gcp.SCP_DB_ENV: str(db_path)},
                )
            with self.subTest(arg="out", path=bad), self.assertRaises(ValueError):
                self._run_main(
                    [EXISTING_FLAG, DEFAULT_EXISTING_REL, OUT_FLAG, bad],
                    {gcp.SCP_DB_ENV: str(db_path)},
                )

        self.assertEqual(outside.read_text(encoding="utf-8"), "SECRET\n")
        self.assertEqual(sibling_file.read_text(encoding="utf-8"), "SIBLING\n")

    def test_s8706_scp_db_env_validation(self) -> None:
        (self.workspace / DEFAULT_EXISTING_REL).write_text("K1ABC\n", encoding="utf-8")
        missing_file = self.root / "does_not_exist.db"
        invalid_envs: list[dict[str, str]] = [
            {},
            {gcp.SCP_DB_ENV: "   "},
            {gcp.SCP_DB_ENV: str(missing_file)},
            {gcp.SCP_DB_ENV: str(self.root)},
        ]

        for env in invalid_envs:
            with self.subTest(env=env), self.assertRaises(SystemExit) as ctx:
                self._run_main(
                    [
                        EXISTING_FLAG,
                        DEFAULT_EXISTING_REL,
                        OUT_FLAG,
                        DEFAULT_OUT_REL,
                    ],
                    env,
                )
            self.assertIsInstance(ctx.exception.code, str)
            self.assertIn(gcp.SCP_DB_ENV, ctx.exception.code)
        self.assertFalse(missing_file.exists())

    def test_s8706_opens_scp_db_read_only_without_modifying_file(self) -> None:
        db_path = self.root / "readonly.db"
        _create_scp_db(db_path, [("K1RO", 150, 2)])
        before_bytes = db_path.read_bytes()
        before_mtime = db_path.stat().st_mtime_ns
        (self.workspace / DEFAULT_EXISTING_REL).write_text("", encoding="utf-8")

        self._run_main(
            [EXISTING_FLAG, DEFAULT_EXISTING_REL, OUT_FLAG, DEFAULT_OUT_REL],
            {gcp.SCP_DB_ENV: str(db_path)},
        )

        self.assertEqual(db_path.read_bytes(), before_bytes)
        self.assertEqual(db_path.stat().st_mtime_ns, before_mtime)
        self.assertFalse(Path(f"{db_path}-wal").exists())


if __name__ == "__main__":
    unittest.main()
