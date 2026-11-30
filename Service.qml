import QtQuick
import Quickshell
import Quickshell.Io

// Background work for Quibbit.
//
// At start it runs `quibbit-bridge setup`, which installs the command and the
// sync service when they are new or the plugin was updated. Then it runs
// `quibbit-bridge sync` once a minute. Every failure is swallowed on purpose —
// a missing CLI or an offline sync must never disturb the shell.
Item {
  id: service

  property string cliPath: "quibbit-bridge"
  property string configPath: Quickshell.env("HOME") + "/.config/omarchy/shell.json"
  property int intervalSec: 60

  function shQuote(value) {
    return "'" + String(value).replace(/'/g, "'\\''") + "'"
  }

  function resolveCli() {
    var path = String(service.cliPath || "").trim()
    if (path === "") path = "quibbit-bridge"
    var home = Quickshell.env("HOME") || ""
    if (path === "~") return home
    if (path.indexOf("~/") === 0) return home + path.slice(1)
    return path
  }

  function syncNow() {
    if (syncProc.running) return
    syncProc.command = ["/bin/sh", "-c", service.shQuote(service.resolveCli()) + " sync"]
    syncProc.running = true
  }

  // The widget's cliPath setting lives on its bar layout entry in shell.json;
  // follow it so a custom path does not leave the background sync behind on the
  // default command. Unreadable config just keeps the default.
  function readCliSetting(raw) {
    try {
      var config = JSON.parse(String(raw || ""))
      var layout = config && config.bar && config.bar.layout ? config.bar.layout : null
      if (!layout) return
      for (var section in layout) {
        var entries = layout[section]
        if (!Array.isArray(entries)) continue
        for (var i = 0; i < entries.length; i++) {
          var entry = entries[i]
          if (!entry || String(entry.id || "") !== "io.github.cl-ali.quibbit") continue
          var value = String(entry.cliPath || "").trim()
          if (value !== "") service.cliPath = value
        }
      }
    } catch (error) {
      // Keep the default.
    }
  }

  FileView {
    id: configFile
    path: service.configPath
    watchChanges: true
    printErrors: false
    onLoaded: service.readCliSetting(text())
    onFileChanged: reload()
    onLoadFailed: service.readCliSetting("")
  }

  // The copy that ships with the plugin, so nothing has to be installed first.
  readonly property string bundledCli: decodeURIComponent(
    String(Qt.resolvedUrl("bin/quibbit-bridge")).replace(/^file:\/\//, ""))

  Component.onCompleted: setupProc.running = true

  Process {
    id: setupProc
    command: [service.bundledCli, "setup", "--json"]
    stdout: StdioCollector { waitForEnd: true }
    stderr: StdioCollector { waitForEnd: true }
    onExited: function(exitCode) {
      if (exitCode !== 0) console.warn("Quibbit setup failed: " + setupProc.stderr.text)
    }
  }

  Timer {
    interval: Math.max(15, service.intervalSec) * 1000
    running: true
    repeat: true
    onTriggered: service.syncNow()
  }

  Process {
    id: syncProc
    stdout: StdioCollector { waitForEnd: true }
    stderr: StdioCollector { waitForEnd: true }
  }
}
