"""First-run setup and shortcuts, in a throwaway home with stand-in system tools."""
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

REPO = Path(__file__).parent.parent
PLUGIN_ID = "io.github.cl-ali.quibbit"
STUB = """#!/bin/sh
echo "$(basename "$0") $*" >> "$HOME/calls"
case "$(basename "$0") $*" in
  "hyprctl binds -j") cat "$HOME/binds.json" 2>/dev/null || echo "[]" ;;
  "hyprctl configerrors") if [ -f "$HOME/reject" ] && grep -q ">>> Quibbit" "$HOME/.config/hypr/bindings.lua"; then echo "error: bad"; fi ;;
  "systemctl --user is-active quibbit-bridge.service") echo active ;;
esac
"""


class Setup(unittest.TestCase):
    def setUp(self):
        self.home = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.home, True)
        self.plugin = self.home / ".config/omarchy/plugins" / PLUGIN_ID
        shutil.copytree(REPO / "bin", self.plugin / "bin", ignore=shutil.ignore_patterns("__pycache__"))
        shutil.copy(REPO / "manifest.json", self.plugin)
        stubs = self.home / "stubs"
        stubs.mkdir()
        for name in ("systemctl", "hyprctl", "notify-send"):
            (stubs / name).write_text(STUB)
            (stubs / name).chmod(0o755)
        self.env = {"HOME": str(self.home), "PATH": f"{stubs}:{os.environ['PATH']}"}
        self.link = self.home / ".local/bin/quibbit-bridge"
        self.unit = self.home / ".config/systemd/user/quibbit-bridge.service"
        self.bindings = self.home / ".config/hypr/bindings.lua"
        self.bindings.parent.mkdir(parents=True)
        self.bindings.write_text('o.bind("SUPER + X", "mine", "true")\n')

    def run_cli(self, *args, command=None):
        out = subprocess.run([sys.executable, str(command or self.plugin / "bin/quibbit-bridge"), *args, "--json"],
                             env=self.env, capture_output=True, text=True, timeout=60)
        self.assertTrue(out.stdout, out.stderr)
        return json.loads(out.stdout)

    def calls(self):
        path = self.home / "calls"
        text = path.read_text() if path.exists() else ""
        path.unlink(missing_ok=True)
        return text

    def test_first_start_installs_and_the_next_does_nothing(self):
        result = self.run_cli("setup")
        self.assertTrue(result["ok"] and result["firstRun"] and result["serviceActive"], result)
        self.assertEqual(os.readlink(self.link), str(self.plugin / "bin/quibbit-bridge"))
        unit = self.unit.read_text()
        self.assertIn('ExecStart="%h/.config/omarchy/plugins/' + PLUGIN_ID + '/bin/quibbit-bridge" daemon', unit)
        calls = self.calls()
        self.assertIn("systemctl --user enable quibbit-bridge.service", calls)
        self.assertIn("notify-send", calls)
        self.assertEqual(self.bindings.read_text(), 'o.bind("SUPER + X", "mine", "true")\n')
        again = self.run_cli("setup")
        self.assertFalse(again["changed"] or again["firstRun"], again)
        self.assertNotIn("restart", self.calls())
        self.assertFalse(list(self.plugin.rglob("__pycache__")), "would make the shell reload the plugin")
        # The installed command finds its modules through the link.
        self.assertTrue(self.run_cli("net", command=self.link)["ready"] in (True, False))

    def test_an_update_restarts_without_enabling_again(self):
        self.run_cli("setup")
        self.calls()
        manifest = self.plugin / "manifest.json"
        data = json.loads(manifest.read_text())
        manifest.write_text(json.dumps({**data, "version": "99.0.0"}))
        self.assertTrue(self.run_cli("setup")["changed"])
        calls = self.calls()
        self.assertIn("try-restart", calls)
        self.assertNotIn("enable", calls)

    def test_an_older_manual_install_is_taken_over(self):
        self.link.parent.mkdir(parents=True)
        shutil.copy(REPO / "bin/quibbit-bridge", self.link)
        stale = self.link.parent / "quibbit_net.py"
        shutil.copy(REPO / "bin/quibbit_net.py", stale)
        self.unit.parent.mkdir(parents=True)
        self.unit.write_text("[Unit]\nDescription=Quibbit sync and reminders\n[Service]\nExecStart=x daemon\n")
        self.run_cli("setup")
        self.assertTrue(self.link.is_symlink())
        self.assertFalse(stale.exists())
        self.assertIn("Managed by the Quibbit plugin", self.unit.read_text())

    def test_files_you_wrote_are_left_alone(self):
        self.link.parent.mkdir(parents=True)
        self.link.write_text("#!/bin/sh\necho my own tool\n")
        self.unit.parent.mkdir(parents=True)
        self.unit.write_text("[Service]\nExecStart=/usr/bin/true\n")
        result = self.run_cli("setup")
        self.assertEqual(len(result["warnings"]), 2, result)
        self.assertIn("my own tool", self.link.read_text())
        self.assertIn("/usr/bin/true", self.unit.read_text())

    def test_shortcuts_skip_or_replace_taken_keys(self):
        (self.home / "binds.json").write_text(json.dumps(
            [{"modmask": 72, "key": "N", "description": "Notifications"},
             {"modmask": 64, "key": "Q", "description": "Close"}]))
        status = self.run_cli("shortcuts", "status")
        self.assertEqual([t["combo"] for t in status["taken"]], ["Super+Alt+N"])
        self.assertFalse(status["installed"])
        added = self.run_cli("shortcuts", "add")
        self.assertEqual(added["skipped"], ["Super+Alt+N"])
        text = self.bindings.read_text()
        self.assertEqual(text.count("o.bind(\"SUPER + ALT"), 4)
        self.assertNotIn("ALT + N", text)
        self.assertTrue(Path(added["backup"]).read_text().startswith('o.bind("SUPER + X"'))
        self.assertEqual(self.run_cli("shortcuts", "add")["added"], [], "never added twice")
        self.assertTrue(self.run_cli("shortcuts", "remove")["removed"])
        self.assertEqual(self.bindings.read_text().strip(), 'o.bind("SUPER + X", "mine", "true")')
        replaced = self.run_cli("shortcuts", "add", "--replace")
        self.assertEqual(len(replaced["added"]), 5)
        self.assertIn('o.rebind("SUPER + ALT + N"', self.bindings.read_text())

    def test_rejected_shortcuts_restore_the_file(self):
        (self.home / "reject").touch()
        before = self.bindings.read_text()
        self.assertFalse(self.run_cli("shortcuts", "add")["ok"])
        self.assertEqual(self.bindings.read_text(), before)

    def test_later_is_remembered(self):
        self.assertTrue(self.run_cli("shortcuts", "later")["dismissed"])
        self.assertTrue(self.run_cli("shortcuts", "status")["dismissed"])

    def test_uninstall_removes_only_what_was_added(self):
        self.run_cli("setup")
        self.run_cli("shortcuts", "add")
        self.run_cli("tasks", "add", "keep me")
        self.run_cli("uninstall")
        self.assertFalse(self.link.exists() or self.link.is_symlink())
        self.assertFalse(self.unit.exists())
        self.assertNotIn(PLUGIN_ID, self.bindings.read_text())
        self.assertIn("keep me", (self.home / ".local/share/quibbit-bridge/tasks.json").read_text())


if __name__ == "__main__":
    unittest.main()
