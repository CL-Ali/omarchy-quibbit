#!/usr/bin/env python3
"""Unit & integration tests for quibbit-bridge models, CLI, and P2P sync."""
from __future__ import annotations

import http.server
import importlib.machinery
import importlib.util
import json
import os
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import time
import unittest
from pathlib import Path

BRIDGE_PATH = Path(__file__).resolve().parent.parent / "bin" / "quibbit-bridge"


def free_port() -> int:
    s = socket.socket()
    s.bind(("127.0.0.1", 0))
    port = s.getsockname()[1]
    s.close()
    return port


class RefusingServer(http.server.BaseHTTPRequestHandler):
    """A peer that records the request and refuses the pairing code."""

    hits: list[str] = []

    def do_GET(self):
        RefusingServer.hits.append(self.path)
        self.send_response(403)
        self.send_header("Content-Length", "2")
        self.end_headers()
        self.wfile.write(b"{}")

    def log_message(self, *_args):
        pass


def load_bridge_module():
    loader = importlib.machinery.SourceFileLoader("quibbit_bridge", str(BRIDGE_PATH))
    spec = importlib.util.spec_from_loader("quibbit_bridge", loader)
    mod = importlib.util.module_from_spec(spec)
    loader.exec_module(mod)
    return mod


class BridgeTest(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="qb-test-"))
        self.env = {
            **os.environ,
            "XDG_DATA_HOME": str(self.tmp / "data"),
            "XDG_CONFIG_HOME": str(self.tmp / "config"),
        }

    def tearDown(self):
        shutil.rmtree(self.tmp, ignore_errors=True)

    def run_cli(self, *args: str) -> dict | list:
        out = subprocess.check_output(
            [sys.executable, str(BRIDGE_PATH), *args, "--json"],
            env=self.env,
            text=True,
        )
        return json.loads(out)

    def test_split_host_port(self):
        mod = load_bridge_module()
        self.assertEqual(mod.split_host_port("192.168.1.5:1234", 80), ("192.168.1.5", 1234))
        self.assertEqual(mod.split_host_port(" 192.168.1.5 ", 80), ("192.168.1.5", 80))
        self.assertEqual(mod.split_host_port("192.168.1.5:notaport", 80), ("192.168.1.5:notaport", 80))

    def test_manual_peer_with_port_is_dialled_by_plain_sync(self):
        RefusingServer.hits = []
        server = http.server.HTTPServer(("127.0.0.1", 0), RefusingServer)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        port = server.server_address[1]
        cfg_dir = self.tmp / "config" / "quibbit-bridge"
        cfg_dir.mkdir(parents=True, exist_ok=True)
        (cfg_dir / "config.json").write_text(json.dumps({
            "http_port": free_port(), "udp_port": free_port(), "sync_secret": "TEST-CODE-2345",
            "lan_udp_sync": False, "tailscale_sync": False, "manual_peers": [],
        }))
        try:
            self.run_cli("peers", "add", f"127.0.0.1:{port}")
            res = self.run_cli("sync")
        finally:
            server.shutdown()
            server.server_close()
        self.assertTrue(RefusingServer.hits, "sync must dial the port given to peers add")
        self.assertEqual(res["syncedPeers"], [])
        self.assertEqual(len(res["errors"]), 1)
        self.assertEqual(res["errors"][0]["port"], port)
        self.assertEqual(res["errors"][0]["transport"], "manual")

    def test_daemon_uses_a_peer_added_after_it_started(self):
        RefusingServer.hits = []
        server = http.server.HTTPServer(("127.0.0.1", 0), RefusingServer)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        port = server.server_address[1]
        root = self.tmp / "reload"
        (root / "config" / "quibbit-bridge").mkdir(parents=True)
        (root / "data").mkdir(parents=True)
        (root / "config" / "quibbit-bridge" / "config.json").write_text(json.dumps({
            "http_port": free_port(), "udp_port": free_port(), "sync_interval_seconds": 2,
            "sync_secret": "TEST-CODE-2345", "notifications": False,
            "lan_udp_sync": False, "tailscale_sync": False, "manual_peers": [],
        }))
        env = {**os.environ, "XDG_DATA_HOME": str(root / "data"), "XDG_CONFIG_HOME": str(root / "config")}
        daemon = subprocess.Popen([sys.executable, str(BRIDGE_PATH), "daemon"], env=env, stderr=subprocess.DEVNULL)
        try:
            time.sleep(0.7)
            subprocess.check_output(
                [sys.executable, str(BRIDGE_PATH), "peers", "add", f"127.0.0.1:{port}", "--json"],
                env=env, text=True,
            )
            for _ in range(20):
                if RefusingServer.hits:
                    break
                time.sleep(0.25)
        finally:
            daemon.terminate()
            daemon.wait(timeout=3)
            server.shutdown()
            server.server_close()
        self.assertTrue(RefusingServer.hits, "the running daemon must use the peer added to config")

    def test_a_refused_command_exits_nonzero(self):
        refused = subprocess.run(
            [sys.executable, str(BRIDGE_PATH), "notes", "save", "missing", "--title", "x", "--json"],
            env=self.env, capture_output=True, text=True,
        )
        self.assertEqual(refused.returncode, 1)
        self.assertEqual(json.loads(refused.stdout), {"ok": False, "error": "note not found"})
        accepted = subprocess.run(
            [sys.executable, str(BRIDGE_PATH), "notes", "list", "--json"],
            env=self.env, capture_output=True, text=True,
        )
        self.assertEqual(accepted.returncode, 0)

    def test_private_notes_are_hidden_unless_asked(self):
        self.run_cli("notes", "add", "Secret body", "--title", "Private", "--private")
        self.run_cli("notes", "add", "Public body", "--title", "Public")
        self.assertEqual([n["title"] for n in self.run_cli("notes", "list")], ["Public"])
        everything = self.run_cli("notes", "list", "--include-private")
        self.assertEqual(sorted(n["title"] for n in everything), ["Private", "Public"])

    def test_a_task_needs_a_title(self):
        with self.assertRaises(subprocess.CalledProcessError):
            self.run_cli("tasks", "add", "   ")
        self.assertEqual(self.run_cli("tasks", "list"), [])

    def test_v1_migration_and_priority_mapping(self):
        data_dir = self.tmp / "data" / "quibbit-bridge"
        data_dir.mkdir(parents=True)
        (data_dir / "notes.json").write_text(json.dumps([
            {"id": "n1", "title": "Old", "content": "Body", "color": "#4f46e5", "updatedAt": 1795894352910}
        ]))
        (data_dir / "tasks.json").write_text(json.dumps([
            {"id": "t1", "title": "Urgent old", "desc": "D", "due": "2026-12-01", "priority": 3, "cats": ["work"], "done": False, "updatedAt": 1795894352910},
            {"id": "t2", "title": "None old", "desc": "", "due": "", "priority": 0, "cats": [], "done": True, "updatedAt": 1795894352910},
        ]))
        notes = self.run_cli("notes", "list")
        self.assertEqual(len(notes), 1)
        self.assertEqual(notes[0]["colorValue"], 0xFF4F46E5)
        self.assertEqual(notes[0]["category"], "General")

        tasks = self.run_cli("tasks", "list")
        self.assertEqual(len(tasks), 1)
        self.assertEqual(tasks[0]["priority"], 1)  # old 3 -> P1 Urgent
        self.assertEqual(tasks[0]["categories"], ["work"])
        self.assertEqual(tasks[0]["description"], "D")

        done_tasks = self.run_cli("tasks", "list", "--filter", "done")
        self.assertEqual(len(done_tasks), 1)
        self.assertEqual(done_tasks[0]["priority"], 4)  # old 0 -> P4 Normal

    def test_all_four_models_crud_and_repeat_spawn(self):
        # Goal
        g = self.run_cli("goals", "add", "Ship Quibbit", "--desc", "Desktop + Phone", "--category", "Career", "--progress", "0.25", "--deadline", "2026-12-31")
        gid = g["id"]

        # Note linked to goal + pin + private
        n = self.run_cli("notes", "add", "Plan body\n- [ ] Step 1", "--title", "Launch Plan", "--category", "Work", "--pinned", "--color", "#10b981")
        nid = n["id"]
        self.run_cli("goals", "save", gid, "--note-id", nid)
        goals = self.run_cli("goals", "list")
        self.assertEqual(goals[0]["linkedNoteIds"], [nid])

        # Task with full mobile fields + repeat
        t = self.run_cli(
            "tasks", "add", "Call Ahmad @today @18:30",
            "--desc", "Discuss release",
            "--priority", "1",
            "--cat", "Calls",
            "--goal-id", gid,
            "--contact-name", "Ahmad",
            "--contact-phone", "03001234567",
            "--contact-via", "whatsapp",
            "--repeat", "daily",
            "--repeat-interval", "2",
        )
        tid = t["id"]
        tasks = self.run_cli("tasks", "list")
        self.assertEqual(tasks[0]["title"], "Call Ahmad")
        self.assertEqual(tasks[0]["priority"], 1)
        self.assertEqual(tasks[0]["contactVia"], "whatsapp")
        self.assertEqual(tasks[0]["linkedGoalId"], gid)
        self.assertEqual(tasks[0]["repeat"], "daily")

        # Complete repeating task -> spawns next occurrence!
        done_res = self.run_cli("tasks", "done", tid)
        self.assertIn("nextOccurrenceId", done_res)
        open_tasks = self.run_cli("tasks", "list")
        self.assertEqual(len(open_tasks), 1)
        self.assertEqual(open_tasks[0]["id"], done_res["nextOccurrenceId"])

        # Habit with subtasks, focus, check, heatmap
        h = self.run_cli(
            "habits", "add", "Deep Work",
            "--score", "3",
            "--freq", "daily",
            "--weekdays", "1,2,3,4,5",
            "--type", "focus",
            "--focus-min", "45",
            "--subtask", "Outline",
            "--subtask", "Code",
        )
        hid = str(h["id"])
        self.run_cli("habits", "subtask", hid, "Outline")
        self.run_cli("habits", "focus", hid, "--seconds", "1200")
        with self.assertRaises(subprocess.CalledProcessError):
            self.run_cli("habits", "check", hid)  # one sub-task is still open
        self.assertTrue(self.run_cli("habits", "subtask", hid, "Code")["habitChecked"])
        self.run_cli("habits", "check", hid, "--reason", "Finished sprint")
        hlist = self.run_cli("habits", "list")
        self.assertTrue(hlist[0]["checkedToday"])
        self.assertEqual(hlist[0]["streak"], 1)
        self.assertEqual(hlist[0]["focusSecondsToday"], 1200)
        self.assertEqual(hlist[0]["checkedSubTasksToday"], ["Outline", "Code"])

        hm = self.run_cli("habits", "heatmap", "--days", "14")
        self.assertEqual(hm["totalChecks"], 1)
        self.assertEqual(hm["totalFocusSeconds"], 1200)
        self.assertEqual(len(hm["last7Days"]), 7)

    def test_two_peer_live_http_and_udp_sync(self):
        # Spin up two live quibbit-bridge daemon subprocesses on isolated ports & dirs
        def free_port():
            s = socket.socket()
            s.bind(("127.0.0.1", 0))
            p = s.getsockname()[1]
            s.close()
            return p

        p1_http, p2_http = free_port(), free_port()
        udp_port = free_port()

        d1 = self.tmp / "peer1"
        d2 = self.tmp / "peer2"
        for d, hp in ((d1, p1_http), (d2, p2_http)):
            (d / "config" / "quibbit-bridge").mkdir(parents=True)
            (d / "data").mkdir(parents=True)
            (d / "config" / "quibbit-bridge" / "config.json").write_text(json.dumps({
                "http_port": hp,
                "udp_port": udp_port,
                "sync_interval_seconds": 2,
                "lan_udp_sync": False,
                "tailscale_sync": False,
                "manual_peers": [],
            }))

        env1 = {**os.environ, "XDG_DATA_HOME": str(d1 / "data"), "XDG_CONFIG_HOME": str(d1 / "config")}
        env2 = {**os.environ, "XDG_DATA_HOME": str(d2 / "data"), "XDG_CONFIG_HOME": str(d2 / "config")}
        for d in (d1, d2):
            cfg_dir = d / "config" / "quibbit-bridge"
            cfg_dir.mkdir(parents=True, exist_ok=True)
            existing = cfg_dir / "config.json"
            data = json.loads(existing.read_text()) if existing.exists() else {}
            data.update({"sync_secret": "TEST-CODE-2345", "notifications": False, "tailscale_sync": False})
            existing.write_text(json.dumps(data))

        proc1 = subprocess.Popen([sys.executable, str(BRIDGE_PATH), "daemon"], env=env1, stderr=subprocess.DEVNULL)
        proc2 = subprocess.Popen([sys.executable, str(BRIDGE_PATH), "daemon"], env=env2, stderr=subprocess.DEVNULL)
        try:
            time.sleep(0.7)
            # Create note + media on peer1, task + habit + goal on peer2
            img = self.tmp / "sample.png"
            img.write_bytes(b"\x89PNG\r\n\x1a\nFAKEPNGDATA")
            m = json.loads(subprocess.check_output([sys.executable, str(BRIDGE_PATH), "media", "add", str(img), "--json"], env=env1, text=True))
            n = json.loads(subprocess.check_output([sys.executable, str(BRIDGE_PATH), "notes", "add", f"Sync test\n{m['markdown']}", "--title", "From P1", "--json"], env=env1, text=True))
            subprocess.check_output([sys.executable, str(BRIDGE_PATH), "tasks", "add", "From P2 @tomorrow", "--priority", "2", "--json"], env=env2, text=True)
            subprocess.check_output([sys.executable, str(BRIDGE_PATH), "habits", "add", "Read 10 pages", "--json"], env=env2, text=True)
            subprocess.check_output([sys.executable, str(BRIDGE_PATH), "goals", "add", "Read 12 books", "--json"], env=env2, text=True)

            # Sync peer1 <-> peer2 directly
            res = json.loads(subprocess.check_output([sys.executable, str(BRIDGE_PATH), "sync", "--peer", f"127.0.0.1:{p2_http}", "--json"], env=env1, text=True))
            self.assertTrue(res["ok"], res)
            self.assertEqual(len(res.get("syncedPeers", [])), 1, res)

            # Verify both peers now have all 4 collections + media file!
            p1_tasks = json.loads(subprocess.check_output([sys.executable, str(BRIDGE_PATH), "tasks", "list", "--json"], env=env1, text=True))
            p2_notes = json.loads(subprocess.check_output([sys.executable, str(BRIDGE_PATH), "notes", "list", "--json"], env=env2, text=True))
            p1_habits = json.loads(subprocess.check_output([sys.executable, str(BRIDGE_PATH), "habits", "list", "--json"], env=env1, text=True))
            p1_goals = json.loads(subprocess.check_output([sys.executable, str(BRIDGE_PATH), "goals", "list", "--json"], env=env1, text=True))

            self.assertEqual(len(p1_tasks), 1)
            self.assertEqual(p1_tasks[0]["title"], "From P2")
            self.assertEqual(len(p2_notes), 1)
            self.assertEqual(p2_notes[0]["title"], "From P1")
            self.assertEqual(len(p1_habits), 1)
            self.assertEqual(len(p1_goals), 1)
            # Media transferred to peer2!
            p2_media = list((d2 / "data" / "quibbit-bridge" / "media").glob("*.png"))
            self.assertEqual(len(p2_media), 1)

            # Delete note on peer2 -> sync -> note deleted on peer1 via tombstone!
            subprocess.check_output([sys.executable, str(BRIDGE_PATH), "notes", "rm", n["id"], "--json"], env=env2, text=True)
            subprocess.check_output([sys.executable, str(BRIDGE_PATH), "sync", "--peer", f"127.0.0.1:{p2_http}", "--json"], env=env1, text=True)
            p1_notes_after = json.loads(subprocess.check_output([sys.executable, str(BRIDGE_PATH), "notes", "list", "--json"], env=env1, text=True))
            self.assertEqual(len(p1_notes_after), 0)
        finally:
            proc1.terminate()
            proc2.terminate()
            proc1.wait(timeout=3)
            proc2.wait(timeout=3)

    def test_udp_auto_discovery_and_three_way_merge(self):
        mod = load_bridge_module()
        merged = mod.three_way_line_merge("line1\nline2", "line1-desktop\nline2", "line1\nline2-phone")
        self.assertEqual(merged, "line1-desktop\nline2-phone")
        conflict = mod.three_way_line_merge("base", "mine", "theirs")
        self.assertIn("<<<<<<< Desktop", conflict)
        self.assertIn(">>>>>>> Phone", conflict)

        def free_udp_port():
            s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
            s.bind(("0.0.0.0", 0))
            p = s.getsockname()[1]
            s.close()
            return p

        def free_tcp_port():
            s = socket.socket()
            s.bind(("127.0.0.1", 0))
            p = s.getsockname()[1]
            s.close()
            return p

        p1_http, p2_http = free_tcp_port(), free_tcp_port()
        udp_port = free_udp_port()
        d1, d2 = self.tmp / "udp1", self.tmp / "udp2"
        (d1 / "config" / "quibbit-bridge").mkdir(parents=True)
        (d1 / "data").mkdir(parents=True)
        (d1 / "config" / "quibbit-bridge" / "config.json").write_text(json.dumps({
            "http_port": p1_http,
            "udp_port": udp_port,
            "sync_interval_seconds": 2,
            "lan_udp_sync": True,
            "tailscale_sync": False,
            "manual_peers": [],
        }))
        (d2 / "config" / "quibbit-bridge").mkdir(parents=True)
        (d2 / "data").mkdir(parents=True)
        (d2 / "config" / "quibbit-bridge" / "config.json").write_text(json.dumps({
            "http_port": p2_http,
            "udp_port": udp_port,
            "sync_interval_seconds": 2,
            "lan_udp_sync": False,
            "tailscale_sync": False,
            "manual_peers": [],
        }))
        env1 = {**os.environ, "XDG_DATA_HOME": str(d1 / "data"), "XDG_CONFIG_HOME": str(d1 / "config")}
        env2 = {**os.environ, "XDG_DATA_HOME": str(d2 / "data"), "XDG_CONFIG_HOME": str(d2 / "config")}
        for d in (d1, d2):
            cfg_dir = d / "config" / "quibbit-bridge"
            cfg_dir.mkdir(parents=True, exist_ok=True)
            existing = cfg_dir / "config.json"
            data = json.loads(existing.read_text()) if existing.exists() else {}
            data.update({"sync_secret": "TEST-CODE-2345", "notifications": False, "tailscale_sync": False})
            existing.write_text(json.dumps(data))
        proc1 = subprocess.Popen([sys.executable, str(BRIDGE_PATH), "daemon"], env=env1, stderr=subprocess.DEVNULL)
        proc2 = subprocess.Popen([sys.executable, str(BRIDGE_PATH), "daemon"], env=env2, stderr=subprocess.DEVNULL)
        try:
            time.sleep(0.5)
            subprocess.check_output([sys.executable, str(BRIDGE_PATH), "tasks", "add", "Auto UDP Task", "--json"], env=env2, text=True)
            # Simulate phone broadcasting a QUIBBIT_SYNC_V1 UDP beacon on LAN
            usock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
            usock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
            beacon = json.dumps({
                "magic": "QUIBBIT_SYNC_V1",
                "type": "announce",
                "deviceId": "phone-test-id",
                "deviceName": "Test Phone",
                "httpPort": p2_http,
                "rev": 99,
            }).encode("utf-8")
            usock.sendto(beacon, ("127.0.0.1", udp_port))
            usock.close()

            # Wait up to 4s for proc1 to auto-discover proc2 via UDP and pull the task
            synced = []
            for _ in range(16):
                time.sleep(0.25)
                synced = json.loads(subprocess.check_output([sys.executable, str(BRIDGE_PATH), "tasks", "list", "--json"], env=env1, text=True))
                if len(synced) == 1:
                    break
            self.assertEqual(len(synced), 1)
            self.assertEqual(synced[0]["title"], "Auto UDP Task")
        finally:
            proc1.terminate()
            proc2.terminate()
            proc1.wait(timeout=3)
            proc2.wait(timeout=3)


if __name__ == "__main__":
    unittest.main(verbosity=2)
