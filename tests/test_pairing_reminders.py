#!/usr/bin/env python3
"""Pairing, natural-language reminder and notification tests (temp data only)."""
import datetime as dt
import importlib.util
import os
import shutil
import tempfile
import threading
import unittest
from importlib.machinery import SourceFileLoader
from pathlib import Path

TMP = Path(tempfile.mkdtemp(prefix="qb-pair-"))
os.environ["XDG_DATA_HOME"] = str(TMP / "data")
os.environ["XDG_CONFIG_HOME"] = str(TMP / "config")
loader = SourceFileLoader("qb", str(Path(__file__).parent.parent / "bin" / "quibbit-bridge"))
qb = importlib.util.module_from_spec(importlib.util.spec_from_loader("qb", loader))
loader.exec_module(qb)

NOW = dt.datetime(2026, 11, 30, 12, 0)  # a Monday


def tearDownModule():
    shutil.rmtree(TMP, ignore_errors=True)


class NaturalDates(unittest.TestCase):
    def check(self, text, title, when, prio=None, repeat=None):
        self.assertEqual(qb.parse_natural(text, NOW), (title, when, prio, repeat), text)

    def test_phrases(self):
        self.check("Pay bill tomorrow 9am", "Pay bill", "2026-12-01T09:00:00")
        self.check("kal 6 baje Ahmad ko call", "Ahmad ko call", "2026-11-30T18:00:00".replace("11-30", "12-01"))
        self.check("walk har roz subah 7 baje", "walk", "2026-12-01T07:00:00", repeat="daily")
        self.check("report friday 3pm p1", "report", "2026-12-04T15:00:00", prio=1)
        self.check("tea in 20m", "tea", "2026-11-30T12:20:00")
        self.check("gym 6pm", "gym", "2026-11-30T18:00:00")
        self.check("standup 9am", "standup", "2026-12-01T09:00:00")
        self.check("aaj raat 9 baje dawai", "dawai", "2026-11-30T21:00:00")

    def test_misspelt_tomorrow_and_subtask_times(self):
        self.check("tommorow call Rehmat", "call Rehmat", "2026-12-01T09:00:00")
        self.assertEqual(qb.parse_subtasks(["Fajr 5:30am", "Read 10", "Walk"]),
                         (["Fajr", "Read 10", "Walk"], {"Fajr": "05:30"}))

    def test_plain_titles_untouched(self):
        for title in ("Buy 2 apples", "Daily standup notes", "Sat down with team", "Read chapter 5"):
            self.check(title, title, "")

    def test_reminder_field(self):
        self.assertEqual(qb._normalize_reminder_input("2026-12-01 18:30"), "2026-12-01T18:30:00")
        self.assertTrue(qb._normalize_reminder_input("tomorrow 9am").endswith("T09:00:00"))
        for bad in ("someday", "25:99", "6pm please"):
            with self.assertRaises(ValueError, msg=bad):
                qb._normalize_reminder_input(bad)


class Pairing(unittest.TestCase):
    def test_unpaired_and_wrong_code_rejected(self):
        port = 0
        cfg = {**qb.DEFAULT_CONFIG, "sync_secret": "AAAA-BBBB-CCCC", "tailscale_sync": False}
        handler = type("H", (qb._SyncHTTPHandler,), {"cfg": cfg})
        server = qb._ThreadingHTTPServer(("127.0.0.1", port), handler)
        port = server.server_address[1]
        threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
            self.assertTrue(qb.verified_hello("127.0.0.1", port, cfg)["ok"])
            self.assertTrue(qb.verified_hello("127.0.0.1", port, {**cfg, "sync_secret": "aaaabbbbcccc"})["ok"])
            for code in ("", "ZZZZ-ZZZZ-ZZZZ"):
                with self.assertRaises(RuntimeError):
                    qb.verified_hello("127.0.0.1", port, {**cfg, "sync_secret": code})
            for path, method in (("/api/v1/state", "GET"), ("/api/v1/sync", "POST")):
                with self.assertRaises(qb.urllib.error.HTTPError) as caught:
                    qb.urllib.request.urlopen(qb.urllib.request.Request(
                        f"http://127.0.0.1:{port}{path}", data=b"{}" if method == "POST" else None), timeout=2)
                self.assertEqual(caught.exception.code, 403)
            server.RequestHandlerClass.cfg = {**cfg, "sync_secret": ""}
            with self.assertRaises(RuntimeError):
                qb.verified_hello("127.0.0.1", port, cfg)
        finally:
            server.shutdown()
            server.server_close()

    def test_pairing_code_is_generated_once(self):
        cfg = qb.load_config()
        code = qb.ensure_pairing(cfg)
        self.assertRegex(code, r"^\w{4}-\w{4}-\w{4}$")
        self.assertEqual(qb.ensure_pairing(qb.load_config()), code)


class Reminders(unittest.TestCase):
    def test_due_fire_once_snooze_and_done_button(self):
        cfg = qb.load_config()
        past = (dt.datetime.now() - dt.timedelta(minutes=2)).strftime("%Y-%m-%dT%H:%M")
        parser = qb.build_parser()
        run = lambda *a: (lambda ns: ns.fn(ns, cfg))(parser.parse_args(list(a)))
        tid = run("tasks", "add", "Due now", "--due", past)["id"]
        run("tasks", "add", "Later", "--due", "2099-01-01 09:00")
        hid = run("habits", "add", "Water", "--reminder", past)["id"]
        first = qb.reminder_tick(cfg)
        self.assertEqual(sorted(i["title"] for i in first), ["Due now", "Water"])
        self.assertEqual(qb.reminder_tick(cfg), [], "must not repeat")
        fake = TMP / "notify.sh"
        fake.write_text("#!/bin/sh\necho done\n")
        fake.chmod(0o755)
        os.environ["QUIBBIT_NOTIFY_CMD"] = str(fake)
        for item in first:
            qb._show_reminder(item, cfg)
        self.assertTrue(next(t for t in qb.load_tasks() if t["id"] == tid)["completed"])
        self.assertTrue(any(c["habitId"] == hid for c in qb.load_habits_bundle()["checks"]))
        tid2 = run("tasks", "add", "Snooze me", "--due", past)["id"]
        item = qb.reminder_tick(cfg)[0]
        fake.write_text("#!/bin/sh\necho snooze\n")
        qb._show_reminder(item, cfg)
        later = dt.datetime.now() + dt.timedelta(minutes=11)
        self.assertEqual(qb.reminder_tick(cfg), [])
        self.assertEqual([i["id"] for i in qb.reminder_tick(cfg, later)], [tid2])

    def test_resumed_pause_stays_resumed(self):
        cfg = qb.load_config()
        parser = qb.build_parser()
        run = lambda *a: (lambda ns: ns.fn(ns, cfg))(parser.parse_args(list(a)))
        hid = run("habits", "add", "Run")["id"]
        run("habits", "pause", str(hid))
        stale = qb.export_sync_snapshot()
        run("habits", "resume", str(hid))
        qb.merge_remote_snapshot(stale)
        self.assertEqual([p for p in qb.load_habits_bundle()["pauses"] if p["habit_id"] == hid], [])


class HabitStepsAndGoalTasks(unittest.TestCase):
    def setUp(self):
        self.cfg = qb.load_config()
        parser = qb.build_parser()
        self.run_ = lambda *a: (lambda ns: ns.fn(ns, self.cfg))(parser.parse_args(list(a)))

    def habit(self, hid):
        return next(h for h in self.run_("habits", "list") if h["id"] == hid)

    def goal(self, gid):
        return next(g for g in self.run_("goals", "list") if g["id"] == gid)

    def test_habit_needs_every_subtask(self):
        hid = self.run_("habits", "add", "Prayers", "--subtask", "Fajr", "--subtask", "Isha")["id"]
        for command in ("toggle", "check"):
            with self.assertRaisesRegex(ValueError, "sub-tasks first"):
                self.run_("habits", command, str(hid))
        self.assertFalse(self.run_("habits", "subtask", str(hid), "Fajr")["habitChecked"])
        self.assertTrue(self.run_("habits", "subtask", str(hid), "Isha")["habitChecked"])
        self.assertTrue(self.habit(hid)["checkedToday"])
        self.assertFalse(self.run_("habits", "subtask", str(hid), "Isha")["habitChecked"])
        self.assertFalse(self.habit(hid)["checkedToday"])

    def test_habit_with_linked_tasks_and_sync(self):
        tid = self.run_("tasks", "add", "Write report")["id"]
        hid = self.run_("habits", "add", "Work", "--linked-task", tid, "--req-tasks", "1")["id"]
        with self.assertRaisesRegex(ValueError, "linked tasks first"):
            self.run_("habits", "toggle", str(hid))
        self.run_("tasks", "done", tid)
        self.assertTrue(self.habit(hid)["checkedToday"])
        stale = qb.export_sync_snapshot()
        self.run_("tasks", "undone", tid)
        self.assertFalse(self.habit(hid)["checkedToday"])
        qb.merge_remote_snapshot(stale)  # an old copy must not bring it back
        self.assertFalse(self.habit(hid)["checkedToday"])
        self.assertEqual(self.habit(hid)["stepsDone"], 0)
        self.assertTrue(self.run_("habits", "task", str(hid), tid)["habitChecked"])
        picked = qb.export_sync_snapshot()
        bundle = qb.load_habits_bundle()
        bundle["taskOverrides"] = []
        qb.save_habits_bundle(bundle)
        qb.merge_remote_snapshot(picked)  # a pick made on the phone arrives
        self.assertEqual(self.habit(hid)["stepsDone"], 1)

    def test_goal_tasks_drive_progress(self):
        old = self.run_("tasks", "add", "Existing")["id"]
        gid = self.run_("goals", "add", "Launch", "--task", old, "--new-task", "Draft page")["id"]
        g = self.goal(gid)
        self.assertEqual((g["linkedTaskCount"], g["effectiveProgress"]), (2, 0.0))
        with self.assertRaisesRegex(ValueError, "linked tasks"):
            self.run_("goals", "progress", gid, "0.5")
        self.run_("tasks", "done", old)
        self.assertEqual(self.goal(gid)["effectiveProgress"], 0.5)
        self.run_("goals", "save", gid, "--title", "Launch v2")
        titles = {t.get("linkedGoalTitle") for t in qb.load_tasks() if t.get("linkedGoalId") == gid}
        self.assertEqual(titles, {"Launch v2"})
        self.run_("goals", "save", gid, "--task", old)
        self.assertEqual(self.goal(gid)["linkedTaskCount"], 1)
        self.run_("goals", "rm", gid)
        self.assertFalse([t for t in qb.load_tasks() if t.get("linkedGoalId") == gid])


if __name__ == "__main__":
    unittest.main()
