"""Installing Quibbit on this computer, and removing it again.

`setup` runs by itself when the plugin starts. It only creates files that belong
to Quibbit (a command link and a user service). Anything that edits the user's
own configuration, such as keyboard shortcuts, runs only when the user asks.
"""
from __future__ import annotations

import json
import os
import shutil
import subprocess
import time
from pathlib import Path
from typing import Any

PLUGIN_ID = "io.github.cl-ali.quibbit"
SERVICE = "quibbit-bridge.service"
APP_URL = "https://play.google.com/store/apps/details?id=com.stuckmedia.quibbit"
UNIT_MARK = "# Managed by the Quibbit plugin"
# Units written by hand from earlier instructions are ours to keep up to date.
OLD_UNITS = ("Description=Quibbit Bridge Real-Time Sync Daemon", "Description=Quibbit sync and reminders")
BEGIN = "-- >>> Quibbit shortcuts (remove with: quibbit-bridge shortcuts remove)"
END = "-- <<< Quibbit shortcuts"
SUPER_ALT = 64 + 8
SHORTCUTS = [
    ("Q", "Quibbit popup", "toggle today"),
    ("N", "Quibbit new note", "workspace newnote"),
    ("T", "Quibbit tasks", "workspace tasks"),
    ("H", "Quibbit habits", "workspace habits"),
    ("O", "Quibbit goals", "workspace goals"),
]
OPTIONAL_TOOLS = {"wl-paste": "wl-clipboard", "notify-send": "libnotify",
                  "pw-record": "pipewire", "mpv": "mpv"}


def _home() -> Path:
    return Path.home()


def _config_home() -> Path:
    return Path(os.environ.get("XDG_CONFIG_HOME", _home() / ".config"))


def _run(*command: str) -> subprocess.CompletedProcess[str]:
    try:
        return subprocess.run(command, capture_output=True, text=True, timeout=30)
    except (OSError, subprocess.SubprocessError) as exc:
        return subprocess.CompletedProcess(command, 127, "", str(exc))


def _read(path: Path) -> str:
    try:
        return path.read_text(encoding="utf-8", errors="replace")
    except OSError:
        return ""


def _state_path() -> Path:
    return _config_home() / "quibbit-bridge" / "setup.json"


def _state() -> dict[str, Any]:
    try:
        value = json.loads(_read(_state_path()))
        return value if isinstance(value, dict) else {}
    except ValueError:
        return {}


def _save_state(**changes: Any) -> None:
    path = _state_path()
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps({**_state(), **changes}, indent=2) + "\n", encoding="utf-8")


def plugin_version(bridge: Path) -> str:
    try:
        manifest = json.loads(_read(bridge.parent.parent / "manifest.json"))
    except ValueError:
        return ""
    return str(manifest.get("version") or "") if manifest.get("id") == PLUGIN_ID else ""


# ------------------------------------------------------------------ setup ---

def _link_command(bridge: Path, warnings: list[str]) -> tuple[Path, bool]:
    """Put `quibbit-bridge` on the PATH as a link, so updates apply by themselves."""
    link = _home() / ".local/bin/quibbit-bridge"
    if link.is_symlink():
        if Path(os.readlink(link)) == bridge:
            return link, False
        if "quibbit" not in os.readlink(link):
            warnings.append(f"{link} points somewhere else, so it was left alone")
            return link, False
    elif link.exists() and "quibbit-bridge" not in _read(link)[:600]:
        warnings.append(f"{link} is not Quibbit's file, so it was left alone")
        return link, False
    link.parent.mkdir(parents=True, exist_ok=True)
    link.unlink(missing_ok=True)
    link.symlink_to(bridge)
    # An earlier installer copied this module next to the command.
    stale = link.parent / "quibbit_net.py"
    if stale.is_file() and not stale.is_symlink() and "Quibbit sync over the internet" in _read(stale)[:200]:
        stale.unlink()
    return link, True


def unit_text(bridge: Path) -> str:
    try:
        shown = "%h/" + str(bridge.relative_to(_home()))
    except ValueError:
        shown = str(bridge)
    return f"""{UNIT_MARK}
[Unit]
Description=Quibbit sync and reminders
After=network-online.target
# Stays off once the plugin has been removed.
ConditionPathExists={shown}

[Service]
ExecStart="{shown}" daemon
Restart=on-failure
RestartSec=3

[Install]
WantedBy=default.target
"""


def _unit_path() -> Path:
    return _config_home() / "systemd/user" / SERVICE


def _ours(unit: str) -> bool:
    return unit.startswith(UNIT_MARK) or any(mark in unit for mark in OLD_UNITS)


def setup(bridge: Path) -> dict[str, Any]:
    """Safe to run at every start: it acts only when something is new."""
    bridge = bridge.absolute()
    version = plugin_version(bridge)
    if not version:
        return {"ok": False, "error": "run this from the Quibbit plugin folder"}
    warnings: list[str] = []
    state = _state()
    first = not state.get("version")
    _, linked = _link_command(bridge, warnings)

    unit, wanted = _unit_path(), unit_text(bridge)
    current = _read(unit)
    changed = False
    if current and not _ours(current):
        warnings.append(f"{unit} was written by you, so it was left alone")
    elif current != wanted:
        unit.parent.mkdir(parents=True, exist_ok=True)
        unit.write_text(wanted, encoding="utf-8")
        changed = True

    updated = state.get("version") != version
    if changed or linked or updated:
        if changed:
            _run("systemctl", "--user", "daemon-reload")
        # Enabled once; if you later disable the service, it stays disabled.
        if first or (changed and not current):
            _run("systemctl", "--user", "enable", SERVICE)
            result = _run("systemctl", "--user", "restart", SERVICE)
        else:
            result = _run("systemctl", "--user", "try-restart", SERVICE)
        if result.returncode != 0:
            warnings.append("the sync service did not start: " + result.stderr.strip()[:200])
        else:
            _save_state(version=version)
    if first:
        _run("notify-send", "-a", "Quibbit", "Quibbit is ready",
             "Click the Quibbit icon in the bar to add shortcuts and connect your phone.")
    return {"ok": True, "version": version, "firstRun": first,
            "changed": changed or linked or updated,
            "serviceActive": _run("systemctl", "--user", "is-active", SERVICE).stdout.strip() == "active",
            "missing": [package for tool, package in OPTIONAL_TOOLS.items() if not shutil.which(tool)],
            "warnings": warnings}


def uninstall() -> dict[str, Any]:
    """Removes what setup and the shortcuts added. Notes and tasks are kept."""
    removed: list[str] = []
    unit = _unit_path()
    if _ours(_read(unit)):
        _run("systemctl", "--user", "disable", "--now", SERVICE)
        unit.unlink(missing_ok=True)
        _run("systemctl", "--user", "daemon-reload")
        removed.append(str(unit))
    if shortcuts_remove()["removed"]:
        removed.append("keyboard shortcuts")
    link = _home() / ".local/bin/quibbit-bridge"
    if link.is_symlink() and "quibbit" in os.readlink(link):
        link.unlink()
        removed.append(str(link))
    _state_path().unlink(missing_ok=True)
    return {"ok": True, "removed": removed,
            "next": f"omarchy plugin remove {PLUGIN_ID}"}


# -------------------------------------------------------------- shortcuts ---

def _bindings() -> Path:
    return _config_home() / "hypr" / "bindings.lua"


def _taken() -> list[dict[str, str]]:
    """Our key combinations that something else already uses."""
    try:
        binds = json.loads(_run("hyprctl", "binds", "-j").stdout or "[]")
    except ValueError:
        return []
    ours = {key for key, _, _ in SHORTCUTS}
    out = {}
    for bind in binds:
        key = str(bind.get("key", "")).upper()
        what = str(bind.get("description") or bind.get("dispatcher") or "another action")
        if bind.get("modmask") == SUPER_ALT and key in ours and not what.startswith("Quibbit"):
            out[key] = what
    return [{"key": key, "combo": f"Super+Alt+{key}", "usedBy": out[key]} for key in sorted(out)]


def shortcuts_status() -> dict[str, Any]:
    text = _read(_bindings())
    return {"ok": True, "available": _bindings().is_file(),
            "installed": PLUGIN_ID in text,
            "dismissed": bool(_state().get("shortcutsDismissed")),
            "taken": _taken(), "appUrl": APP_URL}


def shortcuts_later() -> dict[str, Any]:
    _save_state(shortcutsDismissed=True)
    return shortcuts_status()


def shortcuts_add(replace: bool = False) -> dict[str, Any]:
    """`replace` takes over combinations in use; otherwise they are skipped."""
    path = _bindings()
    if not path.is_file():
        return {"ok": False, "error": f"{path} not found; add the shortcuts by hand"}
    original = _read(path)
    if PLUGIN_ID in original:
        return {**shortcuts_status(), "added": [], "skipped": []}
    taken = {item["key"] for item in _taken()}
    lines, added, skipped = [BEGIN], [], []
    for key, title, action in SHORTCUTS:
        if key in taken and not replace:
            skipped.append(f"Super+Alt+{key}")
            continue
        verb = "rebind" if key in taken else "bind"
        lines.append(f'o.{verb}("SUPER + ALT + {key}", "{title}", "omarchy-shell {PLUGIN_ID} {action}")')
        added.append(f"Super+Alt+{key}")
    if not added:
        return {"ok": False, "error": "all Quibbit shortcuts are already in use"}
    lines.append(END)
    backup = path.with_name(f"{path.name}.bak-quibbit-{time.strftime('%Y%m%d%H%M%S')}")
    shutil.copy2(path, backup)
    errors_before = _run("hyprctl", "configerrors").stdout.strip()
    with path.open("a", encoding="utf-8") as handle:
        handle.write(("" if original.endswith("\n") else "\n") + "\n" + "\n".join(lines) + "\n")
    _run("hyprctl", "reload")
    errors_after = _run("hyprctl", "configerrors").stdout.strip()
    if errors_after and errors_after != errors_before:
        path.write_text(original, encoding="utf-8")
        _run("hyprctl", "reload")
        return {"ok": False, "error": "Hyprland rejected the shortcuts; your file was restored"}
    return {**shortcuts_status(), "added": added, "skipped": skipped, "backup": str(backup)}


def shortcuts_remove() -> dict[str, Any]:
    """Removes only the block Quibbit added; lines you wrote are not touched."""
    path = _bindings()
    text = _read(path)
    start, end = text.find(BEGIN), text.find(END)
    if start < 0 or end < start:
        return {"ok": True, "removed": False}
    kept = text[:start].rstrip("\n") + "\n" + text[end + len(END):].lstrip("\n")
    path.write_text(kept, encoding="utf-8")
    _run("hyprctl", "reload")
    return {"ok": True, "removed": True}
