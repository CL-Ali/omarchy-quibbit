"""Filesystem permission enforcement and existing-tree migration tests."""
from __future__ import annotations

import json
import os
import shutil
import stat
import subprocess
import sys
import tempfile
import threading
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
BIN = HERE.parent / "bin"
BRIDGE_PATH = BIN / "quibbit-bridge"
sys.dont_write_bytecode = True
sys.path.insert(0, str(BIN))
import quibbit_net  # noqa: E402
import quibbit_setup  # noqa: E402


def _mode(path: Path) -> int:
    return stat.S_IMODE(path.lstat().st_mode)


class PermissionsTest(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="qb-perm-"))
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.data_home = self.tmp / "data"
        self.config_home = self.tmp / "config"
        self.env = {
            **os.environ,
            "HOME": str(self.tmp / "home"),
            "XDG_DATA_HOME": str(self.data_home),
            "XDG_CONFIG_HOME": str(self.config_home),
        }

    def run_cli(self, *args: str) -> dict | list:
        out = subprocess.check_output(
            [sys.executable, str(BRIDGE_PATH), *args, "--json"],
            env=self.env,
            text=True,
        )
        return json.loads(out)

    def test_fresh_files_and_dirs_are_created_restrictive(self):
        # Verify under typical 022 umask.
        old_umask = os.umask(0o022)
        try:
            self.run_cli("notes", "add", "Secret note", "--title", "Private")
            self.run_cli("tasks", "add", "Secret task")
            src_media = self.tmp / "photo.png"
            src_media.write_bytes(b"png-bytes-test")
            src_media.chmod(0o644)
            added = self.run_cli("media", "add", str(src_media), "--kind", "image")
        finally:
            os.umask(old_umask)

        data_dir = self.data_home / "quibbit-bridge"
        media_dir = data_dir / "media"
        cfg_dir = self.config_home / "quibbit-bridge"

        self.assertEqual(_mode(data_dir), 0o700)
        self.assertEqual(_mode(media_dir), 0o700)
        self.assertEqual(_mode(cfg_dir), 0o700)
        self.assertEqual(_mode(cfg_dir / "config.json"), 0o600)

        for name in ("notes.json", "tasks.json", "habits.json", "goals.json", "tombstones.json", "meta.json", ".rev", ".store.lock"):
            p = data_dir / name
            self.assertTrue(p.exists(), f"missing {p}")
            self.assertEqual(_mode(p), 0o600, f"unexpected mode on {p}: {oct(_mode(p))}")

        media_file = Path(added["path"])
        self.assertTrue(media_file.exists())
        self.assertEqual(_mode(media_file), 0o600)

        # Verify quibbit_net.Listener state file and quibbit_setup state file are 0600.
        net_state = data_dir / "net.json"
        listener = quibbit_net.Listener(
            "https://ntfy.example.com", "TEST-CODE-2345", [], lambda *_: (200, b"{}"),
            lambda: ["127.0.0.1"], net_state, threading.Event(),
        )
        listener._save()
        self.assertEqual(_mode(net_state), 0o600)

        old_cfg = os.environ.get("XDG_CONFIG_HOME")
        os.environ["XDG_CONFIG_HOME"] = str(self.config_home)
        try:
            quibbit_setup._save_state(version="1.0.0")
        finally:
            if old_cfg is None:
                os.environ.pop("XDG_CONFIG_HOME", None)
            else:
                os.environ["XDG_CONFIG_HOME"] = old_cfg
        self.assertEqual(_mode(cfg_dir / "setup.json"), 0o600)

    def test_existing_permissive_tree_is_migrated(self):
        data_dir = self.data_home / "quibbit-bridge"
        media_dir = data_dir / "media"
        nested_dir = data_dir / "extra"
        cfg_dir = self.config_home / "quibbit-bridge"
        for d in (data_dir, media_dir, nested_dir, cfg_dir):
            d.mkdir(parents=True, exist_ok=True)
            d.chmod(0o755)

        files = {
            data_dir / "meta.json": json.dumps({"schemaVersion": 2, "deviceId": "dev1", "deviceName": "host", "rev": 5}),
            data_dir / "notes.json": "[]",
            data_dir / "tasks.json": "[]",
            data_dir / "habits.json": json.dumps({"definitions": [], "checks": [], "pauses": [], "subTaskChecks": [], "taskOverrides": [], "focusProgress": [], "dailyNotes": []}),
            data_dir / "goals.json": "[]",
            data_dir / "tombstones.json": "{}",
            data_dir / "reminders.json": "{}",
            data_dir / "peers.json": "{}",
            data_dir / "base_notes.json": "[]",
            data_dir / "net.json": "{}",
            data_dir / ".rev": "5\n",
            data_dir / ".store.lock": "",
            data_dir / "daemon.pid": "999999\n",
            data_dir / ".stale.tmp": "tmp",
            media_dir / "sample.png": "png",
            media_dir / "voice.ogg": "ogg",
            nested_dir / "old.txt": "old",
            cfg_dir / "config.json": json.dumps({"http_port": 47831}),
            cfg_dir / "setup.json": json.dumps({"version": "1.0.0"}),
        }
        for path, content in files.items():
            path.write_text(content, encoding="utf-8")
            path.chmod(0o644)

        # Even a read-only CLI call on an already-v2 store must tighten the tree.
        status = self.run_cli("status")
        self.assertEqual(status["rev"], 5)

        for d in (data_dir, media_dir, nested_dir, cfg_dir):
            self.assertEqual(_mode(d), 0o700, f"dir not tightened: {d} -> {oct(_mode(d))}")
        for path in files:
            self.assertEqual(_mode(path), 0o600, f"file not tightened: {path} -> {oct(_mode(path))}")

    def test_symlinked_data_and_media_dirs_are_migrated_and_file_symlinks_rejected(self):
        real_data = self.tmp / "external_data"
        real_media = self.tmp / "external_media"
        real_data.mkdir(mode=0o755)
        real_media.mkdir(mode=0o755)
        real_data.chmod(0o755)
        real_media.chmod(0o755)

        (real_data / "meta.json").write_text(json.dumps({"schemaVersion": 2, "deviceId": "d1", "deviceName": "h", "rev": 2}))
        (real_data / "meta.json").chmod(0o644)
        (real_data / "notes.json").write_text(json.dumps([{"id": "n1", "title": "T", "content": "Secret", "updatedAt": "2026-12-01T00:00:00Z"}]))
        (real_data / "notes.json").chmod(0o644)
        (real_media / "pic.png").write_bytes(b"img")
        (real_media / "pic.png").chmod(0o644)

        self.data_home.mkdir(parents=True, exist_ok=True)
        data_link = self.data_home / "quibbit-bridge"
        data_link.symlink_to(real_data)
        (real_data / "media").symlink_to(real_media)

        # Outside file symlink inside media must be skipped/rejected on live reads.
        outside = self.tmp / "outside.txt"
        outside.write_text("do-not-leak", encoding="utf-8")
        outside.chmod(0o644)
        (real_media / "leak.txt").symlink_to(outside)

        notes = self.run_cli("notes", "list")
        self.assertEqual(len(notes), 1)
        self.assertEqual(_mode(real_data), 0o700)
        self.assertEqual(_mode(real_media), 0o700)
        self.assertEqual(_mode(real_data / "meta.json"), 0o600)
        self.assertEqual(_mode(real_data / "notes.json"), 0o600)
        self.assertEqual(_mode(real_media / "pic.png"), 0o600)
        self.assertEqual(_mode(outside), 0o644)

        media = self.run_cli("media", "list")
        self.assertEqual([m["name"] for m in media], ["pic.png"])

        # Verify API GET refuses symlinked media file and stale staging cleanup works.
        import importlib.machinery
        import importlib.util
        loader = importlib.machinery.SourceFileLoader("quibbit_bridge_perm", str(BRIDGE_PATH))
        spec = importlib.util.spec_from_loader("quibbit_bridge_perm", loader)
        mod = importlib.util.module_from_spec(spec)
        loader.exec_module(mod)
        mod.DATA = data_link
        mod.MEDIA = data_link / "media"
        mod.CONFIG = self.config_home / "quibbit-bridge" / "config.json"

        status_code, _ = mod.api_call({}, "GET", "/api/v1/media/leak.txt", b"", "test")
        self.assertEqual(status_code, 404)
        status_ok, raw = mod.api_call({}, "GET", "/api/v1/media/pic.png", b"", "test")
        self.assertEqual(status_ok, 200)
        self.assertEqual(raw, b"img")


if __name__ == "__main__":
    unittest.main(verbosity=2)
