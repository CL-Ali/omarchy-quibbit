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

    def test_symlinked_data_and_media_dirs_are_refused_without_touching_target(self):
        # 1. Symlinked DATA root must be refused and target permissions left untouched.
        shared_dir = self.tmp / "shared_library"
        shared_dir.mkdir(mode=0o755)
        shared_dir.chmod(0o755)
        script = shared_dir / "tool.sh"
        script.write_text("#!/bin/sh\necho ok\n", encoding="utf-8")
        script.chmod(0o755)
        (shared_dir / "notes.json").write_text("[]", encoding="utf-8")
        (shared_dir / "notes.json").chmod(0o644)

        self.data_home.mkdir(parents=True, exist_ok=True)
        data_link = self.data_home / "quibbit-bridge"
        data_link.symlink_to(shared_dir)

        proc = subprocess.run(
            [sys.executable, str(BRIDGE_PATH), "notes", "list", "--json"],
            env=self.env, capture_output=True, text=True,
        )
        self.assertNotEqual(proc.returncode, 0)
        self.assertEqual(_mode(shared_dir), 0o755)
        self.assertEqual(_mode(script), 0o755)
        self.assertEqual(_mode(shared_dir / "notes.json"), 0o644)

        # 2. Symlinked MEDIA subdir inside real DATA must also be refused.
        data_link.unlink()
        data_link.mkdir(mode=0o700)
        (data_link / "media").symlink_to(shared_dir)
        proc2 = subprocess.run(
            [sys.executable, str(BRIDGE_PATH), "media", "list", "--json"],
            env=self.env, capture_output=True, text=True,
        )
        self.assertNotEqual(proc2.returncode, 0)
        self.assertEqual(_mode(shared_dir), 0o755)
        self.assertEqual(_mode(script), 0o755)

        # 3. Real DATA & MEDIA skip/refuse file symlinks inside MEDIA.
        (data_link / "media").unlink()
        (data_link / "media").mkdir(mode=0o700)
        outside = self.tmp / "outside.txt"
        outside.write_text("do-not-leak", encoding="utf-8")
        outside.chmod(0o644)
        (data_link / "media" / "leak.txt").symlink_to(outside)
        (data_link / "media" / "pic.png").write_bytes(b"img")
        (data_link / "media" / "pic.png").chmod(0o644)

        media = self.run_cli("media", "list")
        self.assertEqual([m["name"] for m in media], ["pic.png"])
        self.assertEqual(_mode(data_link / "media" / "pic.png"), 0o600)
        self.assertEqual(_mode(outside), 0o644)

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

    def test_staging_clean_preserves_open_and_unrelated_files(self):
        staging = self.data_home / "quibbit-bridge" / ".staging"
        staging.mkdir(parents=True, mode=0o700)
        orphaned = staging / "rec-1000-1.wav"
        orphaned.write_bytes(b"stale")
        orphaned.chmod(0o600)
        active = staging / "rec-1000-2.wav"
        active.write_bytes(b"recording")
        active.chmod(0o600)
        unrelated = staging / "keep-me.txt"
        unrelated.write_text("unrelated", encoding="utf-8")
        unrelated.chmod(0o600)

        with open(active, "rb"):
            res = self.run_cli("staging", "clean", "--min-age", "0")

        self.assertTrue(res["ok"])
        self.assertEqual(res["removed"], 1)
        self.assertFalse(orphaned.exists())
        self.assertTrue(active.exists())
        self.assertTrue(unrelated.exists())

    def test_staging_record_encode_and_paste_enforce_validated_dir(self):
        stubs = self.tmp / "stubs"
        stubs.mkdir()
        called = self.tmp / "called"
        for tool, body in (
            ("pw-record", f'#!/bin/sh\necho "pw-record $*" >> "{called}"\nprintf "wav" > "$5"\n'),
            ("ffmpeg", f'#!/bin/sh\necho "ffmpeg $*" >> "{called}"\nprintf "ogg" > "$8"\n'),
            ("wl-paste", f'#!/bin/sh\necho "wl-paste $*" >> "{called}"\nprintf "pngdata"\n'),
        ):
            p = stubs / tool
            p.write_text(body, encoding="utf-8")
            p.chmod(0o755)
        env = {**self.env, "PATH": f"{stubs}:{os.environ['PATH']}"}

        # 1. Symlinked .staging must fail closed before invoking tools or touching target modes.
        data_dir = self.data_home / "quibbit-bridge"
        data_dir.mkdir(parents=True, mode=0o700)
        target_dir = self.tmp / "redirected_staging"
        target_dir.mkdir(mode=0o755)
        target_dir.chmod(0o755)
        (data_dir / ".staging").symlink_to(target_dir)

        for args in (
            ["staging", "record", str(data_dir / ".staging" / "rec-1-1.wav")],
            ["staging", "paste", "image/png", str(data_dir / ".staging" / "paste-1-1.png")],
        ):
            res = subprocess.run([sys.executable, str(BRIDGE_PATH), *args, "--json"], env=env, capture_output=True, text=True)
            self.assertNotEqual(res.returncode, 0)
        self.assertFalse(called.exists())
        self.assertEqual(_mode(target_dir), 0o755)

        # 2. Real .staging directory allows paste, record, and encode with 0700/0600 modes.
        (data_dir / ".staging").unlink()
        paste_file = data_dir / ".staging" / "paste-2-1.png"
        wav_file = data_dir / ".staging" / "rec-2-1.wav"
        ogg_file = data_dir / ".staging" / "rec-2-1.ogg"

        p_res = subprocess.check_output(
            [sys.executable, str(BRIDGE_PATH), "staging", "paste", "image/png", str(paste_file), "--json"],
            env=env, text=True,
        )
        self.assertTrue(json.loads(p_res)["ok"])
        subprocess.check_call([sys.executable, str(BRIDGE_PATH), "staging", "record", str(wav_file)], env=env)
        subprocess.check_call([sys.executable, str(BRIDGE_PATH), "staging", "encode", str(wav_file), str(ogg_file)], env=env)

        self.assertEqual(_mode(data_dir / ".staging"), 0o700)
        for f in (paste_file, wav_file, ogg_file):
            self.assertTrue(f.is_file())
            self.assertEqual(_mode(f), 0o600)

    def test_staging_paste_enforces_byte_cap_and_deadline_and_kills_child(self):
        stubs = self.tmp / "paste_stubs"
        stubs.mkdir()
        pid_file = self.tmp / "wl_paste.pid"
        mode_file = self.tmp / "wl_paste.mode"
        wl_paste = stubs / "wl-paste"
        wl_paste.write_text(
            f"""#!/usr/bin/env python3
import os, sys, time
open({str(pid_file)!r}, "w").write(str(os.getpid()))
mode = open({str(mode_file)!r}).read().strip()
if mode == "oversized":
    # Stream 10 MiB + 1 byte in 64 KiB chunks, then linger if not killed.
    chunk = b"x" * 65536
    for _ in range(160):
        sys.stdout.buffer.write(chunk)
    sys.stdout.buffer.write(b"x")
    sys.stdout.buffer.flush()
    time.sleep(5)
elif mode == "stalled":
    time.sleep(10)
""",
            encoding="utf-8",
        )
        wl_paste.chmod(0o755)
        env = {**self.env, "PATH": f"{stubs}:{os.environ['PATH']}"}
        staging = self.data_home / "quibbit-bridge" / ".staging"
        target = staging / "paste-99-1.png"

        # 1. Oversized default cap (>10 MiB) aborts early, leaves no file or .tmp, kills wl-paste.
        mode_file.write_text("oversized", encoding="utf-8")
        res_big = subprocess.run(
            [sys.executable, str(BRIDGE_PATH), "staging", "paste", "image/png", str(target), "--json"],
            env=env, capture_output=True, text=True, timeout=5,
        )
        self.assertNotEqual(res_big.returncode, 0)
        self.assertIn("limit", json.loads(res_big.stdout)["error"])
        self.assertFalse(target.exists())
        self.assertEqual(list(staging.iterdir()), [])
        big_pid = int(pid_file.read_text().strip())
        with self.assertRaises(ProcessLookupError):
            os.kill(big_pid, 0)

        # 2. Stalled clipboard source aborts at deadline, leaves no file or .tmp, kills wl-paste.
        mode_file.write_text("stalled", encoding="utf-8")
        res_slow = subprocess.run(
            [sys.executable, str(BRIDGE_PATH), "staging", "paste", "image/png", str(target), "--timeout", "0.2", "--json"],
            env=env, capture_output=True, text=True, timeout=5,
        )
        self.assertNotEqual(res_slow.returncode, 0)
        self.assertIn("deadline", json.loads(res_slow.stdout)["error"])
        self.assertFalse(target.exists())
        self.assertEqual(list(staging.iterdir()), [])
        slow_pid = int(pid_file.read_text().strip())
        with self.assertRaises(ProcessLookupError):
            os.kill(slow_pid, 0)


if __name__ == "__main__":
    unittest.main(verbosity=2)
