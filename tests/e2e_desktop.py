#!/usr/bin/env python3
"""End-to-end test of every desktop feature with real keyboard and mouse input on the live shell.

Runs on a throw-away data folder: `quibbit-bridge` on PATH is swapped for a
wrapper while the test runs and restored afterwards. Do not touch the keyboard or mouse.
"""
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from vpointer import Pointer  # noqa: E402

ID = "io.github.cl-ali.quibbit"
REPO = Path(__file__).resolve().parent.parent
CLI = Path.home() / ".local/bin/quibbit-bridge"
SANDBOX = Path(tempfile.mkdtemp(prefix="qb-e2e-"))
SHOTS = Path(os.environ.get("SHOTS") or SANDBOX / "shots")
ENV = {**os.environ, "XDG_DATA_HOME": str(SANDBOX / "data"), "XDG_CONFIG_HOME": str(SANDBOX / "config")}
results: list[tuple[str, bool, str]] = []


class Abort(Exception):
    pass


def sh(*cmd):
    return subprocess.run(cmd, capture_output=True, text=True, timeout=20).stdout


def ipc(*args):
    return sh("omarchy-shell", ID, *args)


def state():
    try:
        return json.loads(ipc("debugState"))
    except json.JSONDecodeError:
        return {}


def q(*args):
    out = subprocess.check_output([sys.executable, str(REPO / "bin/quibbit-bridge"), *args, "--json"], env=ENV, text=True)
    return json.loads(out)


def guard():
    s = state()
    if not (s.get("workspaceOpen") or s.get("opened")):
        raise Abort("Quibbit is not open, refusing to type into another window")


def type_(text, wait=0.35):
    guard()
    subprocess.run(["wtype", "--", text], check=True)
    time.sleep(wait)


def key(name, *mods, wait=0.5):
    guard()
    cmd = ["wtype"]
    for m in mods:
        cmd += ["-M", m]
    cmd += ["-k", name]
    for m in mods:
        cmd += ["-m", m]
    subprocess.run(cmd, check=True)
    time.sleep(wait)


def until(fn, timeout=4.0):
    end = time.time() + timeout
    while time.time() < end:
        try:
            if fn():
                return True
        except (KeyError, IndexError, StopIteration):
            pass
        time.sleep(0.2)
    return False


def check(name, fn, detail="", timeout=4.0):
    ok = until(fn, timeout)
    results.append((name, ok, "" if ok else (detail or json.dumps({k: v for k, v in state().items() if v not in (0, False, "")}))))
    print(("PASS  " if ok else "FAIL  ") + name + ("" if ok else "  " + results[-1][2]), flush=True)
    return ok


def shot(name):
    SHOTS.mkdir(parents=True, exist_ok=True)
    subprocess.run(["grim", str(SHOTS / f"{name}.png")], check=False)


pointer = None


def find(label):
    return json.loads(ipc("locate", label) or "[]")


def click_label(label, nth=0, dx=0, wait=0.8):
    guard()
    if not until(lambda: len(find(label)) > max(nth, 0)):
        raise Abort(f"nothing on screen says {label!r}")
    spot = find(label)[nth]  # nth=-1: the rightmost match
    if nth == -1:
        spot = max(find(label), key=lambda s: s["x"])
    pointer.click(spot["x"] + dx, spot["y"])
    time.sleep(wait)


def mouse_suite():
    print("== mouse: full screen")
    open_ws("tasks")
    for tab, label in (("habits", "3 Habits"), ("goals", "4 Goals"), ("notes", "1 Notes"), ("tasks", "2 Tasks")):
        spot = next((x for x in (find(f"{label} ({n})") for n in range(40)) if x), None)
        if spot:
            pointer.click(spot[0]["x"], spot[0]["y"])
            time.sleep(0.8)
        check(f"click opens the {tab} tab", lambda: state()["workspaceTab"] == tab)
    q("tasks", "add", "Aaa mouse task", "--priority", "1")
    open_ws("tasks")
    click_label("○", wait=1.5)
    check("clicking the circle completes a task (editor stays closed)",
          lambda: not state()["taskEditorOpen"] and any(t["completed"] and t["title"] == "Aaa mouse task" for t in tasks()))
    q("tasks", "add", "Aab mouse edit", "--priority", "1")
    open_ws("tasks")
    click_label("Aab mouse edit")
    check("clicking a task opens its editor", lambda: state()["taskEditorOpen"])
    click_label("Esc")
    check("the Esc button closes the editor", lambda: not state()["taskEditorOpen"])
    click_label("Full Task (n)")
    type_("E2E by mouse")
    click_label("Tomorrow 9 AM")
    click_label("Save", wait=1.5)
    check("new task saved with mouse buttons", lambda: task("E2E by mouse")["reminderAt"].endswith("T09:00:00"))

    q("habits", "add", "Mouse habit", "--subtask", "Alpha", "--subtask", "Beta")
    open_ws("habits")
    type_("/")
    type_("Mouse habit", 0.8)
    key("Return")
    click_label("○", nth=-1, wait=1.2)  # the left panel lists days with the same mark
    check("clicking the habit circle does not skip sub-tasks",
          lambda: not habit("Mouse habit")["checkedToday"] and "sub-tasks" in state()["notice"] and not state()["habitEditorOpen"])
    click_label("○ Alpha", wait=1.4)
    click_label("○ Beta", wait=1.6)
    check("clicking each sub-task completes the habit", lambda: habit("Mouse habit")["checkedToday"])
    shot("mouse-habit")
    click_label("✓ Beta", wait=1.4)
    check("clicking a done sub-task undoes it", lambda: not habit("Mouse habit")["checkedToday"])

    q("goals", "add", "Mouse goal", "--new-task", "Gamma step", "--new-task", "Delta step")
    open_ws("goals")
    click_label("○ Gamma step", wait=1.6)
    check("clicking a goal task ticks it", lambda: goal("Mouse goal")["linkedTaskDoneCount"] == 1)
    click_label("Mouse goal")
    check("clicking a goal opens its editor", lambda: state()["goalEditorOpen"])
    click_label("Unlink", wait=0.5)
    click_label("Save", wait=1.8)
    check("Unlink and Save removes a task from the goal", lambda: goal("Mouse goal")["linkedTaskCount"] == 1)
    click_label("󰅖", wait=0.8)
    check("the close button closes the app", lambda: not state()["workspaceOpen"])


def mouse_popup_suite():
    print("== mouse and keyboard: top bar popup")
    ipc("closeWorkspace")
    q("habits", "add", "Bar habit", "--subtask", "One", "--subtask", "Two")
    ipc("toggle", "habits")
    check("popup opens on habits", lambda: state()["opened"])
    time.sleep(1.0)
    type_("/")
    type_("Bar habit", 0.8)
    key("Return")
    key("space", wait=1.0)
    check("popup Space does not skip sub-tasks", lambda: not habit("Bar habit")["checkedToday"] and "sub-tasks" in state()["notice"])
    shot("popup-habits")
    key("space", wait=1.4)
    key("Down")
    key("space", wait=1.6)
    check("popup ticks sub-tasks and completes the habit", lambda: habit("Bar habit")["checkedToday"])
    click_label("Goals", wait=1.2)
    check("clicking a popup tab switches it", lambda: state()["tab"] == "goals")
    shot("popup-goals")
    click_label("Today", wait=1.2)
    shot("popup-today")
    click_label("Tasks", wait=1.2)
    q("tasks", "add", "Bar task")
    ipc("close")
    ipc("toggle", "tasks")
    time.sleep(1.2)
    spot = find("Bar task")
    if spot:
        pointer.click(spot[0]["x"] - spot[0]["w"] // 2 - 22, spot[0]["y"])
        time.sleep(1.5)
    check("clicking the popup checkbox completes the task",
          lambda: state()["opened"] and any(t["completed"] and t["title"] == "Bar task" for t in tasks()))
    ipc("close")
    ipc("toggle", "today")
    time.sleep(1.2)
    for number, tab in enumerate(["today", "tasks", "notes", "habits", "goals"], 1):
        type_(str(number), 0.5)
        check(f"popup key {number} opens {tab}", lambda: state()["tab"] == tab)
    type_("?", 0.8)
    check("popup ? shows the shortcuts", lambda: state()["popupHelp"])
    shot("popup-keys")
    key("Escape")
    check("Esc closes only the shortcuts", lambda: state()["opened"] and not state()["popupHelp"])
    type_("4", 0.8)
    shot("popup-habits-final")
    type_("1", 0.8)
    shot("popup-today-final")
    open_ws("habits")
    type_("?", 0.8)
    check("full screen ? shows the shortcuts", lambda: state()["wsHelp"])
    shot("workspace-keys")
    key("Escape")
    check("Esc closes the shortcut list first", lambda: state()["workspaceOpen"] and not state()["wsHelp"])
    open_ws("goals")
    shot("workspace-goals")
    ipc("closeWorkspace")
    ipc("toggle", "habits")
    time.sleep(1.2)
    click_label("󰊓 Full (f)", wait=1.2)
    check("Full button opens the full screen app", lambda: state()["workspaceOpen"] and not state()["opened"])
    ipc("closeWorkspace")


def open_ws(tab):
    ipc("close")
    ipc("closeWorkspace")
    time.sleep(0.4)
    ipc("workspace", tab)
    if not until(lambda: state()["workspaceOpen"]):
        raise Abort("workspace did not open")
    time.sleep(1.0)


def tasks():
    return q("tasks", "list", "--filter", "all") + q("tasks", "list", "--filter", "done")


def task(title):
    return next(t for t in tasks() if t["title"] == title)


def has_task(title):
    return any(t["title"] == title for t in tasks())


def note(title):
    return next(n for n in q("notes", "list", "--include-private") if n["title"] == title)


def habit(name):
    return next(h for h in q("habits", "list") if h["name"] == name)


def goal(title):
    return next(g for g in q("goals", "list") if g["title"] == title)


def png(path):
    subprocess.run(["magick", "-size", "320x180", "gradient:#4f46e5-#10b981", str(path)], check=True)


def clipboard_image(path):
    with open(path, "rb") as fh:
        subprocess.run(["wl-copy", "--type", "image/png"], stdin=fh, check=True,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    time.sleep(0.3)


def preview_suite():
    print("== note preview")
    open_ws("notes")
    type_("n", 0.8)
    type_("Preview note")
    key("e", "ctrl")
    check("Ctrl+E from the title shows the preview", lambda: state()["notePagePreview"])
    key("e", "ctrl")
    check("Ctrl+E goes back to the editor", lambda: not state()["notePagePreview"])
    type_("# Heading")
    key("Return")
    type_("- [ ] buy milk")
    key("e", "ctrl")
    check("Ctrl+E from the body shows the preview", lambda: state()["notePagePreview"])
    shot("note-preview")
    key("e", "ctrl")
    type_(" and bread")
    key("s", "ctrl", wait=1.2)
    check("typing continues in the editor after preview", lambda: "buy milk and bread" in note("Preview note")["content"])
    check("save closes the page", lambda: not state()["notePageOpen"])
    type_("e", 0.8)
    key("e", "ctrl")
    key("Escape")
    check("Esc closes the page from the preview", lambda: not state()["notePageOpen"])


def notes_suite():
    print("== notes")
    img = SANDBOX / "clip.png"
    png(img)
    open_ws("notes")
    type_("n", 0.8)
    check("n opens a new note page", lambda: state()["notePageOpen"])
    type_("E2E note")
    key("Tab")
    type_("first line")
    key("Return")
    clipboard_image(img)
    key("v", "ctrl", wait=1.5)
    key("Return")
    type_("- [ ] buy milk")
    shot("note-editor-with-image")
    key("s", "ctrl", wait=1.2)
    check("Ctrl+S saves the note", lambda: "first line" in note("E2E note")["content"])
    check("Ctrl+V pastes an image into the note", lambda: "![" in note("E2E note")["content"])
    check("save closes the page", lambda: not state()["notePageOpen"])
    time.sleep(0.8)
    shot("note-reader-with-image")
    key("Return", wait=0.8)
    check("Enter opens the selected note", lambda: state()["notePageOpen"])
    key("Escape")
    check("Esc leaves the note page", lambda: not state()["notePageOpen"] and state()["workspaceOpen"])
    key("p", "ctrl", wait=0.8)
    check("Ctrl+P pins", lambda: note("E2E note")["isPinned"])
    open_ws("notes")
    type_("n", 0.8)
    type_("E2E voice")
    key("Tab")
    key("r", "ctrl", wait=1.8)
    check("Ctrl+R starts recording", lambda: state()["recordState"] == "recording")
    key("r", "ctrl", wait=2.0)
    key("s", "ctrl", wait=1.2)
    check("voice note is attached", lambda: ".ogg" in note("E2E voice")["content"], timeout=6)
    type_("/")
    type_("E2E voice", 0.6)
    key("Return")
    shot("note-reader-audio")
    type_("d", 0.5)
    check("d asks before deleting", lambda: state()["confirmKind"] == "note")
    type_("y", 1.0)
    check("y deletes the note", lambda: not any(n["title"] == "E2E voice" for n in q("notes", "list", "--include-private")))


def tasks_suite():
    print("== tasks")
    open_ws("tasks")
    type_("t")
    type_("E2E quick tomorrow 6pm p1")
    key("Return", wait=1.2)
    check("quick add understands time and priority",
          lambda: task("E2E quick")["priority"] == 1 and task("E2E quick")["reminderAt"].endswith("T18:00:00"))
    key("Escape")
    check("Esc leaves quick add, not the app", lambda: state()["workspaceOpen"])
    open_ws("tasks")
    type_("/")
    type_("E2E quick", 0.8)
    key("Return")
    type_("3", 1.0)
    check("number key sets priority", lambda: task("E2E quick")["priority"] == 3)
    key("space", wait=1.0)
    check("Space completes a task", lambda: task("E2E quick")["completed"])
    open_ws("tasks")
    type_("n", 0.8)
    check("n opens the task editor", lambda: state()["taskEditorOpen"])
    type_("E2E editor")
    key("Return", wait=1.2)
    check("Enter in the title saves the task", lambda: has_task("E2E editor"))
    check("editor closes after save", lambda: not state()["taskEditorOpen"])
    open_ws("tasks")
    type_("n", 0.8)
    key("Escape")
    check("Esc closes the task editor", lambda: not state()["taskEditorOpen"] and state()["workspaceOpen"])
    open_ws("tasks")
    type_("n", 0.8)
    type_("E2E photo")
    clipboard_image(SANDBOX / "clip.png")
    key("v", "ctrl", wait=2.0)
    shot("task-editor-with-image")
    key("Return", "ctrl", wait=1.5)
    check("Ctrl+V attaches an image to a task", lambda: len(task("E2E photo")["imagePaths"]) == 1)
    check("pasting an image keeps the title", lambda: has_task("E2E photo"))
    open_ws("tasks")
    type_("/")
    type_("E2E photo", 0.8)
    key("Return")
    shot("task-list-with-image")
    type_("e", 1.0)
    shot("task-editor-reopened")
    key("Return", wait=1.5)
    check("editing keeps the task image", lambda: len(task("E2E photo")["imagePaths"]) == 1)
    type_("d", 0.5)
    type_("y", 1.2)
    check("d then y deletes a task", lambda: not has_task("E2E photo"))


def habits_suite():
    print("== habits")
    q("tasks", "add", "E2E linkable")
    open_ws("habits")
    type_("n", 0.8)
    check("n opens the habit editor", lambda: state()["habitEditorOpen"])
    type_("E2E habit")
    key("Return", wait=1.2)
    check("Enter in the name saves the habit", lambda: habit("E2E habit"))
    open_ws("habits")
    type_("/")
    type_("E2E habit", 0.8)
    key("Return")
    key("space", wait=1.2)
    check("Space checks in", lambda: habit("E2E habit")["checkedToday"])
    key("space", wait=1.2)
    check("Space again unchecks", lambda: not habit("E2E habit")["checkedToday"])
    type_("r", 0.6)
    type_("felt good")
    key("Return", wait=1.2)
    check("r saves a check-in with a reason", lambda: habit("E2E habit")["checkedToday"])
    type_("p", 1.2)
    check("p pauses", lambda: habit("E2E habit")["pausedToday"])
    type_("p", 1.2)
    check("p resumes", lambda: not habit("E2E habit")["pausedToday"])
    type_("e", 0.8)
    check("e edits a habit", lambda: state()["habitEditorOpen"])
    shot("habit-editor")
    key("Escape")
    check("Esc closes the habit editor", lambda: not state()["habitEditorOpen"] and state()["workspaceOpen"])
    q("habits", "add", "E2E prayers", "--subtask", "Fajr 5:30am", "--subtask", "Dhuhr 13:00")
    check("sub-task times become reminders",
          lambda: habit("E2E prayers")["subTaskReminders"] == {"Fajr": "05:30", "Dhuhr": "13:00"})
    open_ws("habits")
    type_("/")
    type_("E2E prayers", 0.8)
    key("Return")
    shot("habit-card-subtasks")
    type_("e", 1.0)
    shot("habit-editor-subtasks")
    key("Return", wait=1.5)
    check("editing keeps sub-task reminders",
          lambda: not state()["habitEditorOpen"] and habit("E2E prayers")["subTaskReminders"] == {"Fajr": "05:30", "Dhuhr": "13:00"}
          and habit("E2E prayers")["subTasks"] == ["Fajr", "Dhuhr"])
    open_ws("habits")
    type_("/")
    type_("E2E prayers", 0.8)
    key("Return")
    type_("e", 0.8)
    key("Escape")
    key("space", wait=1.0)
    check("Space does not finish a habit with open sub-tasks",
          lambda: not habit("E2E prayers")["checkedToday"] and habit("E2E prayers")["checkedSubTasksToday"] == []
          and state()["wsStepIndex"] == 0 and "sub-tasks" in state()["notice"])
    shot("habit-blocked")
    type_("r", 0.8)
    check("r does not finish it either", lambda: not habit("E2E prayers")["checkedToday"] and not state()["habitEditorOpen"])
    key("space", wait=1.3)
    check("Space then ticks the first sub-task and moves on",
          lambda: habit("E2E prayers")["checkedSubTasksToday"] == ["Fajr"] and state()["wsStepIndex"] == 1
          and not habit("E2E prayers")["checkedToday"])
    key("space", wait=1.5)
    check("the last sub-task completes the habit",
          lambda: habit("E2E prayers")["checkedToday"] and state()["wsStepIndex"] == -1)
    shot("habit-done")
    key("Right")
    key("space", wait=1.5)
    check("unticking a sub-task re-opens the habit",
          lambda: not habit("E2E prayers")["checkedToday"] and habit("E2E prayers")["checkedSubTasksToday"] == ["Dhuhr"])
    key("Escape")
    check("Esc leaves the sub-tasks, not the app", lambda: state()["wsStepIndex"] == -1 and state()["workspaceOpen"])
    link = q("tasks", "add", "E2E linkable work")["id"]
    q("habits", "add", "E2E linked", "--linked-task", link, "--req-tasks", "1")
    open_ws("habits")
    type_("/")
    type_("E2E linked", 0.8)
    key("Return")
    key("space", wait=1.0)
    check("a habit with a linked task is not finished by one Space",
          lambda: not habit("E2E linked")["checkedToday"] and state()["wsStepIndex"] == 0)
    key("space", wait=1.5)
    check("counting the linked task completes it", lambda: habit("E2E linked")["checkedToday"])
    q("habits", "add", "E2E focus", "--type", "focus", "--focus-min", "1")
    open_ws("habits")
    type_("/")
    type_("E2E focus", 0.8)
    key("Return")
    type_("f", 2.5)
    check("f starts the focus timer", lambda: state()["focusHabitId"] != -1)
    type_("f", 1.5)
    check("f again saves focus time", lambda: habit("E2E focus")["focusSecondsToday"] >= 1)
    shot("habits")
    type_("d", 0.5)
    type_("y", 1.2)
    check("d then y deletes a habit", lambda: not any(h["name"] == "E2E focus" for h in q("habits", "list")))


def goals_suite():
    print("== goals")
    open_ws("goals")
    type_("n", 0.8)
    check("n opens the goal editor", lambda: state()["goalEditorOpen"])
    type_("E2E goal")
    key("Return", wait=1.2)
    check("Enter in the title saves the goal", lambda: goal("E2E goal"))
    open_ws("goals")
    key("Right", wait=1.2)
    check("Right raises progress", lambda: goal("E2E goal")["progress"] > 0.01)
    key("Left", wait=1.2)
    check("Left lowers progress", lambda: goal("E2E goal")["progress"] < 0.01)
    type_("n", 0.8)
    type_("E2E dated")
    key("Tab")
    key("Tab")
    key("a", "ctrl")
    type_("not a date", 0.8)
    key("Return", wait=1.2)
    check("a bad deadline is not saved and the editor stays",
          lambda: state()["goalEditorOpen"] and not any(g["title"] == "E2E dated" for g in q("goals", "list")))
    key("a", "ctrl")
    type_("friday", 0.8)
    key("Return", wait=1.5)
    check("a deadline in words is saved", lambda: goal("E2E dated")["deadline"].endswith("T09:00:00"))
    q("goals", "rm", goal("E2E dated")["id"])
    open_ws("goals")
    key("Return", wait=0.8)
    check("Enter edits a goal", lambda: state()["goalEditorOpen"])
    shot("goal-editor")
    key("Escape")
    check("Esc closes the goal editor", lambda: not state()["goalEditorOpen"] and state()["workspaceOpen"])
    q("tasks", "add", "E2E existing chore")
    open_ws("goals")
    key("Return", wait=1.0)
    click_label("+ New task for this goal, press Enter")
    type_("E2E milestone one")
    key("Return", wait=0.6)
    check("Enter adds a goal task and keeps the editor open", lambda: state()["goalEditorOpen"])
    type_("E2E milestone two")
    key("Return", wait=0.6)
    click_label("Link an existing task: type to search, then click it")
    type_("existing chore", 0.8)
    key("Return", wait=0.6)
    shot("goal-editor-tasks")
    key("Return", "ctrl", wait=1.8)
    check("saving a goal creates and links its tasks",
          lambda: goal("E2E goal")["linkedTaskCount"] == 3 and has_task("E2E milestone two"))
    open_ws("goals")
    key("space", wait=0.8)
    check("Space on a goal selects its first open task", lambda: state()["wsStepIndex"] == 0)
    key("space", wait=1.5)
    check("Space ticks the goal task and progress follows",
          lambda: goal("E2E goal")["linkedTaskDoneCount"] == 1 and state()["wsStepIndex"] != 0)
    shot("goal-card-tasks")
    key("Escape")
    type_("d", 0.5)
    type_("y", 1.2)
    check("d then y deletes a goal", lambda: not q("goals", "list"))
    key("Escape")
    check("Esc on the list closes the app", lambda: not state()["workspaceOpen"])


def popup_suite():
    print("== bar popup")
    ipc("closeWorkspace")
    ipc("toggle", "tasks")
    check("popup opens", lambda: state()["opened"])
    time.sleep(0.6)
    type_("t")
    type_("E2E popup in 2h")
    key("Return", wait=1.2)
    check("popup quick add sets a reminder", lambda: task("E2E popup")["reminderAt"])
    type_("/")
    type_("E2E popup", 0.8)
    key("Down")
    key("space", wait=1.2)
    check("popup search then Space completes", lambda: task("E2E popup")["completed"])
    shot("popup")
    ipc("close")


def main():
    global pointer
    monitor = next(m for m in json.loads(sh("hyprctl", "monitors", "-j")) if m["focused"])
    pointer = Pointer(round(monitor["width"] / monitor["scale"]), round(monitor["height"] / monitor["scale"]))
    # The command is normally a link into the plugin: never write through it.
    link = os.readlink(CLI) if CLI.is_symlink() else None
    original = CLI.read_bytes()
    (SANDBOX / "config/quibbit-bridge").mkdir(parents=True)
    (SANDBOX / "config/quibbit-bridge/config.json").write_text(json.dumps(
        {"http_port": 47998, "udp_port": 47999, "notifications": False, "tailscale_sync": False, "lan_udp_sync": False}))
    CLI.unlink()
    CLI.write_text(f"#!/bin/sh\nexport XDG_DATA_HOME='{ENV['XDG_DATA_HOME']}' XDG_CONFIG_HOME='{ENV['XDG_CONFIG_HOME']}'\n"
                   f"exec python3 '{REPO}/bin/quibbit-bridge' \"$@\"\n")
    CLI.chmod(0o755)
    try:
        wanted = sys.argv[1:] or ["notes", "tasks", "habits", "goals", "popup", "mouse", "mouse_popup"]
        for name in wanted:
            try:
                globals()[f"{name}_suite"]()
            except Abort as exc:
                results.append((f"{name} suite", False, str(exc)))
                print(f"ABORT {name}: {exc}")
            except Exception as exc:  # keep testing the other screens
                results.append((f"{name} suite", False, repr(exc)))
                print(f"ERROR {name}: {exc!r}")
    finally:
        ipc("close")
        ipc("closeWorkspace")
        CLI.unlink()
        if link:
            CLI.symlink_to(link)
        else:
            CLI.write_bytes(original)
            CLI.chmod(0o755)
        if not os.environ.get("SHOTS"):
            print("screenshots:", SHOTS)
        else:
            shutil.rmtree(SANDBOX, ignore_errors=True)
    failed = [r for r in results if not r[1]]
    print(f"\nPASS {len(results) - len(failed)}  FAIL {len(failed)}")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
