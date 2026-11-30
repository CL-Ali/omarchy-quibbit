import QtQuick
import QtQuick.Controls
import Quickshell
import qs.Ui
import qs.Commons
import qs.Commons as Commons

// Quibbit bar widget + quick popup (Screenshot 2 inspired) + host for the
// Omawrite-style fullscreen workspace (QuibbitWorkspace.qml).
Panel {
  id: root
  moduleName: "io.github.cl-ali.quibbit"
  ipcTarget: "io.github.cl-ali.quibbit"
  manageIpc: false

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  // ---- Settings from shell.json ----
  readonly property string cliPath: {
    var v = String(root.setting("cliPath", "quibbit-bridge")).trim()
    return v === "" ? "quibbit-bridge" : v
  }
  readonly property int panelWidth: {
    var v = Number(root.setting("panelWidth", 420))
    if (isNaN(v)) v = 420
    return Math.max(300, Math.min(760, Math.round(v)))
  }
  readonly property int maxRows: {
    var v = Number(root.setting("maxRows", 10))
    if (isNaN(v)) v = 10
    return Math.max(3, Math.min(20, Math.round(v)))
  }
  readonly property string iconGlyph: {
    var v = String(root.setting("icon", "󰎞"))
    return v === "" ? "󰎞" : v
  }
  readonly property string defaultTab: {
    var v = String(root.setting("defaultTab", "today"))
    return ["today", "tasks", "notes", "habits", "goals"].indexOf(v) !== -1 ? v : "today"
  }

  onCliPathChanged: QuibbitStore.cliPath = root.cliPath
  Component.onCompleted: QuibbitStore.cliPath = root.cliPath

  // ---- First-run setup ----
  readonly property bool offerShortcuts: {
    var s = QuibbitStore.shortcutState
    return s.available === true && !s.installed && !s.dismissed
  }
  readonly property var takenShortcuts: QuibbitStore.asList(QuibbitStore.shortcutState.taken)
  readonly property bool offerPhone: {
    var st = QuibbitStore.bridgeStatus
    return st.daemonRunning === true && !st.lastSyncAt && !!st.pairingCode && !QuibbitStore.phoneHintDismissed
  }

  // ---- Theme ----
  readonly property color fg: root.bar ? root.bar.foreground : Commons.Color.foreground
  readonly property color dim: Qt.darker(root.fg, 1.55)
  readonly property color accent: Commons.Color.accent
  readonly property color urgent: Commons.Color.urgent
  readonly property string fontFamily: root.bar ? root.bar.fontFamily : Style.font.family

  // ---- Quick popup state ----
  property string tab: "today"       // today | tasks | notes | habits | goals
  property string requestedTab: ""
  property int rowIndex: 0
  property string searchText: ""
  property string confirmKind: ""
  property string confirmId: ""
  property string confirmLabel: ""
  property bool enterHandled: false
  property bool showHelp: false

  // Combined rows for the active quick-popup tab
  readonly property var visibleRows: {
    var q = root.searchText.trim().toLowerCase()
    var out = []
    if (root.tab === "today") {
      for (var i = 0; i < QuibbitStore.todayTasks.length; i++) {
        var t = QuibbitStore.todayTasks[i]
        if (q !== "" && String(t.title || "").toLowerCase().indexOf(q) === -1) continue
        out.push({ kind: "task", item: t, title: String(t.title || ""), done: t.completed === true || t.done === true, rightText: QuibbitStore.dueLabel(t.reminderAt), priority: Number(t.priority) || 4 })
      }
      for (var j = 0; j < QuibbitStore.habits.length; j++) {
        var h = QuibbitStore.habits[j]
        if (!h.dueToday) continue
        if (q !== "" && String(h.name || "").toLowerCase().indexOf(q) === -1) continue
        out.push({ kind: "habit", item: h, title: String(h.name || ""), done: h.checkedToday === true, rightText: root.habitRight(h), priority: 4 })
        root.pushSteps(out, "habit", h, h.checkedToday === true)
      }
    } else if (root.tab === "tasks") {
      for (var k = 0; k < QuibbitStore.tasks.length; k++) {
        var tk = QuibbitStore.tasks[k]
        out.push({ kind: "task", item: tk, title: String(tk.title || ""), done: tk.completed === true || tk.done === true, rightText: QuibbitStore.dueLabel(tk.reminderAt), priority: Number(tk.priority) || 4 })
      }
    } else if (root.tab === "notes") {
      for (var m = 0; m < QuibbitStore.notes.length; m++) {
        var nt = QuibbitStore.notes[m]
        if (!QuibbitStore.showPrivateNotes && nt.isPrivate) continue
        var nTitle = QuibbitStore.noteTitle(nt)
        if (q !== "" && (nTitle + " " + String(nt.content || "")).toLowerCase().indexOf(q) === -1) continue
        out.push({ kind: "note", item: nt, title: nTitle, done: false, rightText: nt.isPinned ? "󰐃" : String(nt.category || ""), priority: 4 })
      }
    } else if (root.tab === "habits") {
      for (var p = 0; p < QuibbitStore.habits.length; p++) {
        var hb = QuibbitStore.habits[p]
        if (q !== "" && String(hb.name || "").toLowerCase().indexOf(q) === -1) continue
        out.push({ kind: "habit", item: hb, title: String(hb.name || ""), done: hb.checkedToday === true, rightText: root.habitRight(hb), priority: 4 })
        root.pushSteps(out, "habit", hb, hb.checkedToday === true)
      }
    } else if (root.tab === "goals") {
      for (var g = 0; g < QuibbitStore.goals.length; g++) {
        var gl = QuibbitStore.goals[g]
        if (q !== "" && String(gl.title || "").toLowerCase().indexOf(q) === -1) continue
        var pct = Math.round(Number(gl.effectiveProgress !== undefined ? gl.effectiveProgress : (gl.progress || 0)) * 100)
        out.push({ kind: "goal", item: gl, title: String(gl.title || ""), done: gl.effectiveStatus === "completed", rightText: pct + "%", priority: 4 })
        root.pushSteps(out, "goal", gl, gl.effectiveStatus === "completed")
      }
    }
    return out
  }

  // Unfinished habits and goals list their steps right under them.
  function habitRight(h) {
    return ((h.stepsNeeded || 0) > 0 ? h.stepsDone + "/" + h.stepsNeeded + " · " : "") + "🔥 " + (h.streak || 0)
  }

  function pushSteps(out, kind, item, done) {
    if (done) return
    var steps = QuibbitStore.stepsOf(kind, item)
    for (var i = 0; i < steps.length; i++)
      out.push({ kind: "step", ownerKind: kind, item: item, step: steps[i], title: steps[i].label, done: steps[i].done, rightText: "", priority: 4 })
  }

  function clampIndex() {
    if (root.visibleRows.length === 0) root.rowIndex = 0
    else root.rowIndex = Math.max(0, Math.min(root.visibleRows.length - 1, root.rowIndex))
  }

  function setTab(name) {
    var t = String(name || "today").toLowerCase()
    if (["today", "tasks", "notes", "habits", "goals"].indexOf(t) === -1) t = "today"
    root.tab = t
    root.rowIndex = 0
    root.confirmKind = ""
    QuibbitStore.refreshAll()
  }

  function cycleTab(dir) {
    var tabs = ["today", "tasks", "notes", "habits", "goals"]
    var i = tabs.indexOf(root.tab)
    root.setTab(tabs[(i + dir + tabs.length) % tabs.length])
  }

  function toggleCurrentRow() {
    root.clampIndex()
    var row = root.visibleRows[root.rowIndex]
    if (!row) return
    if (row.kind === "task") QuibbitStore.toggleTask(row.item)
    else if (row.kind === "step") QuibbitStore.toggleStep(row.step)
    else if (row.kind === "habit") {
      if (!row.done && String(row.item.blocker || "") !== "") {
        // Go to the first unfinished step instead of ticking the habit.
        for (var i = root.rowIndex + 1; i < root.visibleRows.length && root.visibleRows[i].kind === "step"; i++) {
          if (root.visibleRows[i].done) continue
          root.rowIndex = i
          QuibbitStore.say(row.item.blocker)
          return
        }
        QuibbitStore.say("This habit needs linked tasks first: press Enter to open it")
        return
      }
      QuibbitStore.toggleHabit(row.item.id, "")
    }
    else if (row.kind === "note") {
      root.close()
      QuibbitStore.openNotePage(row.item.id)
    } else if (row.kind === "goal") {
      root.close()
      QuibbitStore.openWorkspace("goals", false)
    }
  }

  function openCurrentRowInWorkspace() {
    root.clampIndex()
    var row = root.visibleRows[root.rowIndex]
    root.close()
    if (!row) {
      QuibbitStore.openWorkspace(root.tab === "today" ? "tasks" : root.tab, false)
      return
    }
    if (row.kind === "note") QuibbitStore.openNotePage(row.item.id)
    else if (row.kind === "task") QuibbitStore.openWorkspace("tasks", false)
    else if (row.kind === "habit" || row.ownerKind === "habit") QuibbitStore.openWorkspace("habits", false)
    else if (row.kind === "goal" || row.ownerKind === "goal") QuibbitStore.openWorkspace("goals", false)
  }

  function openFullscreen(targetTab) {
    root.close()
    var t = targetTab || (root.tab === "today" ? "tasks" : root.tab)
    QuibbitStore.openWorkspace(t, false)
  }

  function requestDeleteRow() {
    var row = root.visibleRows[root.rowIndex]
    if (!row || row.kind === "step") return
    root.confirmKind = row.kind
    root.confirmId = String(row.item.id)
    root.confirmLabel = row.title
  }

  function confirmDelete() {
    var k = root.confirmKind, id = root.confirmId
    root.confirmKind = ""; root.confirmId = ""; root.confirmLabel = ""
    if (k === "task") QuibbitStore.deleteTask(id)
    else if (k === "note") QuibbitStore.deleteNote(id)
    else if (k === "habit") QuibbitStore.deleteHabit(id)
    else if (k === "goal") QuibbitStore.deleteGoal(id)
  }

  function toggleFromIpc(tabName) {
    var name = String(tabName || "").toLowerCase()
    if (!root.opened) {
      root.requestedTab = name
      root.open()
      return
    }
    if (name === "" || root.tab === name) root.close()
    else root.setTab(name)
  }

  function workspaceFromIpc(tabName) {
    var name = String(tabName || "notes").toLowerCase()
    if (root.opened) root.close()
    if (name === "newnote") {
      if (QuibbitStore.workspaceOpen && QuibbitStore.workspaceTab === "notes" && QuibbitStore.notePageOpen) {
        QuibbitStore.closeWorkspace()
      } else {
        QuibbitStore.openNewNotePage()
      }
      return
    }
    if (QuibbitStore.workspaceOpen && (name === "" || (QuibbitStore.workspaceTab === name && !QuibbitStore.notePageOpen))) {
      QuibbitStore.closeWorkspace()
    } else {
      QuibbitStore.openWorkspace(name, false)
    }
  }

  onOpenedChanged: {
    QuibbitStore.barOpened = opened
    if (!opened) return
    root.tab = root.requestedTab !== "" ? root.requestedTab : root.defaultTab
    root.requestedTab = ""
    root.rowIndex = 0
    root.searchText = ""
    root.confirmKind = ""
    root.showHelp = false
    QuibbitStore.notice = ""
    QuibbitStore.actionError = ""
    QuibbitStore.taskSearch = ""
    QuibbitStore.refreshAll()
    QuibbitStore.refreshShortcuts()
    focusRetry.attempts = 0
    focusRetry.restart()
  }

  onSearchTextChanged: {
    root.rowIndex = 0
    if (root.tab === "tasks") {
      QuibbitStore.taskSearch = root.searchText
      searchDebounce.restart()
    }
  }

  onVisibleRowsChanged: root.clampIndex()

  Timer {
    id: searchDebounce
    interval: 160
    repeat: false
    onTriggered: QuibbitStore.refreshTasks()
  }

  Timer {
    id: focusRetry
    interval: 100
    repeat: true
    property int attempts: 0
    onTriggered: {
      attempts++
      var c = panel.loadedContent
      if (c && c.focusKeys) {
        c.focusKeys()
        c.clearInputs()
        stop()
      } else if (attempts > 12) {
        stop()
      }
    }
  }

  // ---- Bar Button ----
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.iconGlyph
    tooltipText: "Quibbit (Right-click: Fullscreen)"
    onPressed: function(buttonCode) {
      if (buttonCode === Qt.RightButton) root.workspaceFromIpc("notes")
      else root.toggle()
    }
  }

  // ---- Quick Bar Popup (Screenshot 2 inspired) ----
  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Style.space(root.panelWidth))
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight, Style.space(620))

    content: PanelKeyCatcher {
      id: keyCatcher
      implicitHeight: col.implicitHeight
      anchors.fill: parent
      blocked: quickSearchField.activeFocus || quickTaskField.activeFocus

      onMoveRequested: function(dx, dy) {
        if (dx !== 0 && root.confirmKind === "") root.cycleTab(dx)
        if (dy !== 0 && root.visibleRows.length > 0) {
          root.rowIndex = Math.max(0, Math.min(root.visibleRows.length - 1, root.rowIndex + dy))
        }
      }
      onReturnRequested: {
        root.enterHandled = true
        Qt.callLater(function() { root.enterHandled = false })
        if (root.confirmKind !== "") root.confirmDelete()
        else root.openCurrentRowInWorkspace()
      }
      onActivateRequested: {
        if (root.enterHandled) return
        if (root.confirmKind !== "") root.confirmDelete()
        else root.toggleCurrentRow()
      }
      onCloseRequested: {
        if (root.showHelp) { root.showHelp = false; return }
        if (root.confirmKind !== "") { root.confirmKind = ""; return }
        if (root.searchText !== "") { quickSearchField.text = ""; root.searchText = ""; return }
        root.close()
      }
      onDeleteRequested: root.requestDeleteRow()
      onTabRequested: function(dir) { root.cycleTab(dir) }
      onTextKey: function(textKey, modifiers) {
        var ctrl = !!(modifiers & Qt.ControlModifier)
        if (textKey === "?") { root.showHelp = !root.showHelp; return }
        if (textKey >= "1" && textKey <= "5" && textKey.length === 1) {
          root.showHelp = false
          root.setTab(["today", "tasks", "notes", "habits", "goals"][Number(textKey) - 1])
          return
        }
        if (textKey === "a" && root.offerShortcuts) { QuibbitStore.addShortcuts(true); return }
        if (textKey === "s" && root.offerShortcuts) { QuibbitStore.dismissShortcuts(); return }
        if (textKey === "e") { root.openCurrentRowInWorkspace(); return }
        if (textKey === "/" || (ctrl && (textKey === "f" || textKey.charCodeAt(0) === 6))) {
          Qt.callLater(function() { quickSearchField.forceActiveFocus() })
          return
        }
        if (textKey === "n") {
          root.close()
          QuibbitStore.openNewNotePage()
          return
        }
        if (textKey === "t") {
          Qt.callLater(function() { quickTaskField.forceActiveFocus() })
          return
        }
        if (textKey === "f" || textKey === "w") {
          root.openFullscreen()
          return
        }
        if (textKey === "d") {
          root.requestDeleteRow()
          return
        }
      }

      function focusKeys() { keyCatcher.forceActiveFocus() }
      function clearInputs() {
        quickSearchField.text = ""
        quickTaskField.text = ""
      }

      Column {
        id: col
        width: keyCatcher.width
        spacing: Style.space(8)

        // Header: Title + Fullscreen + Sync
        Item {
          width: col.width
          height: Style.space(28)

          Text {
            textFormat: Text.PlainText
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            text: strings.t("tab." + root.tab)
            color: root.accent
            font.family: root.fontFamily
            font.pixelSize: Style.font.heading
            font.bold: true
          }

          Row {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(6)

            Button {
              text: "? Keys"
              active: root.showHelp
              bordered: true
              foreground: root.fg
              fontFamily: root.fontFamily
              fontSize: Style.font.caption
              horizontalPadding: Style.spacing.xs
              onClicked: root.showHelp = !root.showHelp
            }

            Button {
              text: "New note (n)"
              bordered: true
              foreground: root.fg
              fontFamily: root.fontFamily
              fontSize: Style.font.caption
              horizontalPadding: Style.spacing.xs
              onClicked: { root.close(); QuibbitStore.openNewNotePage() }
            }

            Button {
              text: "󰊓 Full (f)"
              active: true
              bordered: true
              foreground: root.fg
              fontFamily: root.fontFamily
              fontSize: Style.font.caption
              horizontalPadding: Style.spacing.xs
              onClicked: root.openFullscreen()
            }
          }
        }

        // Mini Tabs (keys 1-5)
        Row {
          id: miniTabs
          width: col.width
          spacing: Style.space(4)
          Repeater {
            model: [
              { k: "today", l: "Today" },
              { k: "tasks", l: "Tasks" },
              { k: "notes", l: "Notes" },
              { k: "habits", l: "Habits" },
              { k: "goals", l: "Goals" }
            ]
            delegate: Item {
              required property var modelData
              required property int index
              width: Math.floor((miniTabs.width - miniTabs.spacing * 4) / 5)
              height: tabButton.implicitHeight
              Button {
                id: tabButton
                width: parent.width
                text: parent.modelData.l
                active: root.tab === parent.modelData.k
                bordered: true
                foreground: root.fg
                fontFamily: root.fontFamily
                fontSize: Style.font.caption
                horizontalPadding: Style.space(2)
                onClicked: { root.showHelp = false; root.setTab(parent.modelData.k) }
              }
              Text {
                textFormat: Text.PlainText
                anchors.left: parent.left; anchors.top: parent.top
                anchors.leftMargin: Style.space(4); anchors.topMargin: Style.space(1)
                text: parent.index + 1
                color: root.dim; font.family: root.fontFamily; font.pixelSize: Style.space(8)
              }
            }
          }
        }

        // Shortcuts change your Hyprland config, so they are added only on request.
        Column {
          id: shortcutCard
          width: col.width
          visible: !root.showHelp && root.offerShortcuts
          spacing: Style.space(6)
          Text {
            textFormat: Text.PlainText
            width: parent.width
            wrapMode: Text.WordWrap
            text: strings.t("setup.shortcuts")
            color: root.fg
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
          }
          Text {
            textFormat: Text.PlainText
            width: parent.width
            wrapMode: Text.WordWrap
            visible: root.takenShortcuts.length > 0
            text: strings.t("setup.taken").arg(root.takenShortcuts.map(function(t) { return t.combo + " (" + t.usedBy + ")" }).join(", "))
            color: root.urgent
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
          }
          Flow {
            width: parent.width
            spacing: Style.space(8)
            Button {
              text: strings.t(root.takenShortcuts.length > 0 ? "setup.replace" : "setup.add")
              active: true; foreground: root.fg; fontFamily: root.fontFamily; fontSize: Style.font.caption
              onClicked: QuibbitStore.addShortcuts(true)
            }
            Button {
              visible: root.takenShortcuts.length > 0 && root.takenShortcuts.length < 5
              text: strings.t("setup.freeOnly")
              bordered: true; foreground: root.fg; fontFamily: root.fontFamily; fontSize: Style.font.caption
              onClicked: QuibbitStore.addShortcuts(false)
            }
            Button {
              text: strings.t("setup.later")
              bordered: true; foreground: root.fg; fontFamily: root.fontFamily; fontSize: Style.font.caption
              onClicked: QuibbitStore.dismissShortcuts()
            }
          }
        }

        // Until the first sync: how to connect the phone.
        Column {
          id: phoneCard
          width: col.width
          visible: !root.showHelp && root.offerPhone
          spacing: Style.space(6)
          Text {
            textFormat: Text.PlainText
            width: parent.width
            wrapMode: Text.WordWrap
            text: strings.t("setup.phone").arg(String(QuibbitStore.bridgeStatus.pairingCode || ""))
              + (QuibbitStore.bridgeStatus.firewallBlocksLan ? "\n" + strings.t("setup.firewall") : "")
            color: root.fg
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
          }
          Flow {
            width: parent.width
            spacing: Style.space(8)
            Button {
              text: strings.t("setup.getApp")
              bordered: true; foreground: root.fg; fontFamily: root.fontFamily; fontSize: Style.font.caption
              onClicked: { root.close(); QuibbitStore.openPhoneApp() }
            }
            Button {
              text: strings.t("setup.hide")
              bordered: true; foreground: root.fg; fontFamily: root.fontFamily; fontSize: Style.font.caption
              onClicked: QuibbitStore.phoneHintDismissed = true
            }
          }
        }

        ShortcutSheet {
          width: col.width
          visible: root.showHelp
          compact: true
          fg: root.fg; accent: root.accent; dim: root.dim; fontFamily: root.fontFamily
        }

        // Search box (Down/Up works directly from inside search!)
        TextField {
          id: quickSearchField
          visible: !root.showHelp
          width: col.width
          placeholderText: "Search (/)"
          foreground: root.fg
          accent: root.accent
          onTextChanged: if (text !== root.searchText) root.searchText = text
          Keys.priority: Keys.BeforeItem
          Keys.onPressed: function(event) {
            if (event.key === Qt.Key_Down) {
              if (root.visibleRows.length > 0) root.rowIndex = Math.min(root.visibleRows.length - 1, root.rowIndex + 1)
              keyCatcher.forceActiveFocus()
              event.accepted = true
            } else if (event.key === Qt.Key_Up) {
              if (root.visibleRows.length > 0) root.rowIndex = Math.max(0, root.rowIndex - 1)
              keyCatcher.forceActiveFocus()
              event.accepted = true
            } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
              keyCatcher.forceActiveFocus()
              event.accepted = true
            } else if (event.key === Qt.Key_Escape) {
              quickSearchField.text = ""
              root.searchText = ""
              keyCatcher.forceActiveFocus()
              event.accepted = true
            } else if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_Space) {
              root.toggleCurrentRow()
              event.accepted = true
            }
          }
        }

        // Quick Add Task row
        TextField {
          id: quickTaskField
          width: col.width
          visible: !root.showHelp && (root.tab === "today" || root.tab === "tasks")
          placeholderText: "+ Quick task (t): kal 6pm Ali ko call"
          foreground: root.fg
          accent: root.accent
          onAccepted: {
            if (text.trim() !== "") {
              QuibbitStore.addTask({ title: text.trim(), priority: 4 })
              text = ""
            }
            keyCatcher.forceActiveFocus()
          }
          Keys.priority: Keys.BeforeItem
          Keys.onPressed: function(event) {
            if (event.key === Qt.Key_Escape) {
              quickTaskField.text = ""
              keyCatcher.forceActiveFocus()
              event.accepted = true
            }
          }
        }

        // Confirm bar
        Row {
          width: col.width
          visible: root.confirmKind !== ""
          spacing: Style.space(8)
          Text {
            textFormat: Text.PlainText
            text: strings.t("confirm.delete").arg(root.confirmLabel)
            color: root.urgent
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            anchors.verticalCenter: parent.verticalCenter
          }
          Button { text: "Yes"; active: true; foreground: root.urgent; fontFamily: root.fontFamily; onClicked: root.confirmDelete() }
          Button { text: "No"; foreground: root.fg; fontFamily: root.fontFamily; onClicked: root.confirmKind = "" }
        }

        // Rows List (Screenshot 2 crisp monospace list!)
        Flickable {
          visible: !root.showHelp
          width: col.width
          // The setup cards take their room from the list, so the popup keeps its height.
          readonly property real room: Math.max(Style.space(86), Style.space(340)
            - (shortcutCard.visible ? shortcutCard.height + col.spacing : 0)
            - (phoneCard.visible ? phoneCard.height + col.spacing : 0))
          height: Math.min(room, Math.max(Style.space(42), rowsCol.implicitHeight))
          clip: true
          contentWidth: width
          contentHeight: rowsCol.implicitHeight

          Column {
            id: rowsCol
            width: parent.width
            spacing: Style.space(2)

            Text {
              visible: root.visibleRows.length === 0
              textFormat: Text.PlainText
              width: parent.width
              horizontalAlignment: Text.AlignHCenter
              text: "No items"
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
              padding: Style.space(12)
            }

            Repeater {
              model: root.visibleRows
              delegate: CursorSurface {
                required property var modelData
                required property int index
                hasCursor: root.rowIndex === index
                foreground: root.fg
                fill: Style.hoverFillFor(root.fg, root.accent)
                width: rowsCol.width
                implicitHeight: Style.space(32)

                readonly property bool isStep: modelData.kind === "step"
                readonly property real leftPad: Style.space(isStep ? 28 : 4)

                Row {
                  anchors.fill: parent
                  anchors.leftMargin: parent.leftPad
                  anchors.rightMargin: Style.space(8)
                  spacing: Style.space(8)

                  Text {
                    textFormat: Text.PlainText
                    width: Style.space(24)
                    anchors.verticalCenter: parent.verticalCenter
                    horizontalAlignment: Text.AlignHCenter
                    text: modelData.kind === "note" ? "›" : (modelData.kind === "goal" ? "◎" : (modelData.done ? "✓" : "○"))
                    color: modelData.done || modelData.kind === "goal" ? root.accent : root.fg
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.title
                  }

                  Rectangle {
                    visible: modelData.kind === "task"
                    width: Style.space(6); height: width; radius: width / 2
                    color: QuibbitStore.priorityColor(modelData.priority, root.dim, root.urgent)
                    anchors.verticalCenter: parent.verticalCenter
                  }

                  Text {
                    textFormat: Text.PlainText
                    // The other columns plus the gaps between them, so the row ends inside the border.
                    width: Math.max(80, parent.width - Style.space(modelData.kind === "task" ? 24 + 6 + 44 + 108 + 4 * 8 : 24 + 44 + 108 + 3 * 8))
                    anchors.verticalCenter: parent.verticalCenter
                    text: modelData.title
                    color: modelData.done ? root.dim : root.fg
                    font.family: root.fontFamily
                    font.pixelSize: isStep ? Style.font.caption : Style.font.body
                    font.strikeout: modelData.done
                    elide: Text.ElideRight
                  }

                  Text {
                    textFormat: Text.PlainText
                    width: Style.space(44)
                    anchors.verticalCenter: parent.verticalCenter
                    horizontalAlignment: Text.AlignRight
                    text: isStep ? "" : QuibbitStore.sourceOf(modelData.kind, modelData.item)
                    color: root.dim
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                  }

                  Text {
                    textFormat: Text.PlainText
                    width: Style.space(108)
                    anchors.verticalCenter: parent.verticalCenter
                    horizontalAlignment: Text.AlignRight
                    text: modelData.rightText
                    color: root.dim
                    font.family: root.fontFamily
                    font.pixelSize: Style.font.caption
                    elide: Text.ElideRight
                  }
                }

                MouseArea {
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onPositionChanged: function(mouse) { if (QuibbitStore.pointerMoved(this, mouse)) root.rowIndex = index }
                  onClicked: function(mouse) {
                    root.rowIndex = index
                    var onBox = mouse.x < parent.leftPad + Style.space(30)
                    if (isStep || (onBox && (modelData.kind === "task" || modelData.kind === "habit"))) root.toggleCurrentRow()
                    else root.openCurrentRowInWorkspace()
                  }
                }
              }
            }
          }
        }

        // Messages and errors
        Text {
          textFormat: Text.PlainText
          width: col.width
          visible: text !== ""
          wrapMode: Text.WordWrap
          text: QuibbitStore.actionError !== "" ? QuibbitStore.actionError : QuibbitStore.notice
          color: QuibbitStore.actionError !== "" ? root.urgent : root.accent
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
        }

        // Bottom hint strip
        Text {
          textFormat: Text.PlainText
          width: col.width
          color: root.dim
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          wrapMode: Text.WordWrap
          text: "Space tick · Enter open · ? all keys · Super+Alt+Q"
        }
      }
    }
  }

  // ---- Omawrite-style Fullscreen Workspace ----
  QuibbitWorkspace { id: workspace }

  // ---- IPC ----
  ShellIpc {
    enabled: root.ipcTarget !== ""
    target: root.ipcTarget

    function open(): void { root.open() }
    function close(): void { root.close() }
    function show(): void { root.open() }
    function hide(): void { root.close() }
    function toggle(tab: string): void { root.toggleFromIpc(tab) }
    function workspace(tab: string): void { root.workspaceFromIpc(tab) }
    function closeWorkspace(): void { QuibbitStore.closeWorkspace() }
    function sync(): void { QuibbitStore.syncNow() }
    // For the mouse tests: screen centres of the visible items showing `label`.
    function locate(label: string): string {
      var out = []
      function walk(item) {
        if (!item || !item.visible) return
        if (item.width > 0 && item.height > 0 && (String(item.text) === label || String(item.placeholderText) === label || String(item.iconText) === label)) {
          var p = item.mapToItem(null, item.width / 2, item.height / 2)
          out.push({ x: Math.round(p.x), y: Math.round(p.y), w: Math.round(item.width) })
        }
        var kids = item.children || []
        for (var i = 0; i < kids.length; i++) walk(kids[i])
      }
      walk(root.opened ? panel.loadedContent : workspace.contentRoot)
      return JSON.stringify(out)
    }
    function debugState(): string {
      return JSON.stringify({
        opened: root.opened,
        workspaceOpen: QuibbitStore.workspaceOpen,
        tab: root.tab,
        workspaceTab: QuibbitStore.workspaceTab,
        notePageOpen: QuibbitStore.notePageOpen,
        notePagePreview: workspace.notePagePreview,
        rowIndex: root.rowIndex,
        wsNoteIndex: workspace.noteIndex,
        wsTaskIndex: workspace.taskIndex,
        wsHabitIndex: workspace.habitIndex,
        wsGoalIndex: workspace.goalIndex,
        wsStepIndex: workspace.stepIndex,
        notice: QuibbitStore.notice,
        popupHelp: root.showHelp,
        wsHelp: workspace.showHelp,
        visibleRowsCount: root.visibleRows.length,
        notesCount: QuibbitStore.notes.length,
        tasksCount: QuibbitStore.tasks.length,
        habitsCount: QuibbitStore.habits.length,
        goalsCount: QuibbitStore.goals.length,
        searchText: root.searchText,
        daemonRunning: QuibbitStore.bridgeStatus.daemonRunning === true,
        taskEditorOpen: workspace.taskEditorOpen,
        habitEditorOpen: workspace.habitEditorOpen,
        goalEditorOpen: workspace.goalEditorOpen,
        confirmKind: workspace.confirmKind,
        focusHabitId: workspace.activeFocusHabitId,
        recordState: QuibbitStore.recordState,
        mediaBusy: QuibbitStore.mediaBusy,
        mediaError: QuibbitStore.mediaError,
        actionError: QuibbitStore.actionError
      })
    }
  }
}
