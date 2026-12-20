pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

// Shared singleton store & CLI bridge for both the bar quick-popup (Quibbit.qml)
// and the Omawrite-style fullscreen workspace (QuibbitWorkspace.qml).
Singleton {
  id: store

  property string cliPath: "quibbit-bridge"
  readonly property string homeDir: Quickshell.env("HOME") || ""
  readonly property string dataDir: (Quickshell.env("XDG_DATA_HOME") || (homeDir + "/.local/share")) + "/quibbit-bridge"
  readonly property string stagingDir: dataDir + "/.staging"

  readonly property string resolvedCliPath: {
    var path = String(cliPath || "quibbit-bridge").trim()
    if (path === "") path = "quibbit-bridge"
    if (path === "~") return homeDir
    if (path.indexOf("~/") === 0) return homeDir + path.slice(1)
    return path
  }

  // ---- Collections (matching Quibbit mobile models) ----
  property var notes: []
  property var tasks: []
  property var todayTasks: []
  // Every open task, ignoring the list filter (for the habit link picker).
  property var openTasks: []
  property var habits: []
  property var heatmap: ({ totalHabits: 0, totalChecks: 0, totalFocusSeconds: 0, cells: [], last7Days: [] })
  property var goals: []
  property var bridgeStatus: ({ daemonRunning: false, peers: [], lanIps: [], tailscaleIp: "", rev: 0, synced: false })

  property bool notesLoaded: false
  property bool tasksLoaded: false
  property bool habitsLoaded: false
  property bool goalsLoaded: false
  property string actionError: ""
  // One-line guidance shown as a toast ("Finish the sub-tasks first").
  property string notice: ""
  onActionErrorChanged: if (actionError !== "") noticeTimer.restart()
  // How the typed reminder phrase was understood: { input, ok, label, past }.
  property var reminderPreview: ({ input: "", ok: false, label: "", past: false })
  property string reminderWanted: ""
  property string cliError: ""

  // ---- Shared filter & workspace state ----
  property bool barOpened: false
  property bool workspaceOpen: false
  property string workspaceTab: "notes"   // notes | tasks | habits | goals
  property bool notePageOpen: false       // distraction-free Omawrite page
  property string notePageId: ""          // "" => creating new note
  property bool showPrivateNotes: false
  property string noteCategoryFilter: ""

  property string taskFilter: "all"       // all | today | upcoming | overdue | done
  property string taskSearch: ""
  property string goalFilter: "all"       // all | active | completed | overdue

  // ---- Media / voice recording state ----
  property bool mediaBusy: false
  property string mediaError: ""
  property string recordState: "idle"     // idle | recording | processing
  property double recordStartedAt: 0
  property int recordElapsed: 0
  property string recordingWavPath: ""
  property string recordingOggPath: ""

  signal mediaInserted(string markdown, bool autoSave)
  signal mediaAdded(string path, string kind)
  signal clipboardTextReady(string text)
  signal noteCreated(string id)
  signal storeRefreshed()

  // ---- Color constants matching mobile Quibbit (_kNoteColors / _kGoalCategories) ----
  readonly property var noteColors: [
    { hex: "#4f46e5", val: 0xFF4F46E5, name: "Indigo" },
    { hex: "#10b981", val: 0xFF10B981, name: "Emerald" },
    { hex: "#f59e0b", val: 0xFFF59E0B, name: "Amber" },
    { hex: "#ef4444", val: 0xFFEF4444, name: "Red" },
    { hex: "#8b5cf6", val: 0xFF8B5CF6, name: "Purple" },
    { hex: "#06b6d4", val: 0xFF06B6D4, name: "Cyan" },
    { hex: "#ec4899", val: 0xFFEC4899, name: "Pink" }
  ]
  readonly property var goalCategories: ["Personal", "Career", "Fitness", "Learning", "Finance", "Health"]
  readonly property var noteCategories: ["General", "Work", "Personal", "Ideas", "Study", "Finance"]
  readonly property var repeatKinds: ["", "daily", "weekdays", "weekly", "monthly", "yearly"]

  // ---- Queue & processes ----
  property var pendingOps: []
  property var currentOp: null
  property bool _notesQueued: false
  property bool _tasksQueued: false
  property bool _todayQueued: false
  property bool _habitsQueued: false
  property bool _goalsQueued: false

  function shQuote(value) {
    return "'" + String(value === undefined || value === null ? "" : value).replace(/'/g, "'\\''") + "'"
  }

  function shellCommand(argsText) {
    return ["/bin/sh", "-c", shQuote(resolvedCliPath) + " " + argsText]
  }

  function openWorkspace(tabName, openNewNotePage) {
    var t = String(tabName || "notes").toLowerCase()
    if (t === "newnote") {
      workspaceTab = "notes"
      notePageId = ""
      notePageOpen = true
    } else {
      if (["notes", "tasks", "habits", "goals"].indexOf(t) === -1) t = "notes"
      workspaceTab = t
      if (!openNewNotePage) notePageOpen = false
    }
    workspaceOpen = true
    refreshAll()
  }

  function closeWorkspace() {
    if (recordState !== "idle") cancelRecording()
    workspaceOpen = false
    notePageOpen = false
  }

  function openNewNotePage() {
    workspaceTab = "notes"
    notePageId = ""
    notePageOpen = true
    workspaceOpen = true
  }

  function openNotePage(id) {
    workspaceTab = "notes"
    notePageId = String(id || "")
    notePageOpen = true
    workspaceOpen = true
  }

  // ---- Reads ----
  function refreshAll() {
    refreshNotes()
    refreshTasks()
    refreshTodayTasks()
    refreshHabits()
    refreshGoals()
    refreshStatus()
  }

  function refreshNotes() {
    if (notesProc.running) { _notesQueued = true; return }
    // Private notes come too: the workspace eye toggle decides whether they show.
    notesProc.command = shellCommand("notes list --include-private --json")
    notesProc.running = true
  }

  function refreshTasks() {
    if (tasksProc.running) { _tasksQueued = true; return }
    var parts = ["tasks", "list", "--json"]
    if (taskFilter !== "" && taskFilter !== "all") parts.push("--filter", shQuote(taskFilter))
    var term = String(taskSearch || "").trim()
    if (term !== "") parts.push("--search", shQuote(term))
    tasksProc.command = shellCommand(parts.join(" "))
    tasksProc.running = true
  }

  function refreshTodayTasks() {
    if (todayProc.running) { _todayQueued = true; return }
    todayProc.command = shellCommand("tasks list --filter today --json")
    todayProc.running = true
  }

  function refreshHabits() {
    if (habitsProc.running) { _habitsQueued = true; return }
    habitsProc.command = shellCommand("habits list --json")
    habitsProc.running = true
    if (!heatmapProc.running) {
      heatmapProc.command = shellCommand("habits heatmap --days 91 --json")
      heatmapProc.running = true
    }
  }

  function refreshGoals() {
    if (goalsProc.running) { _goalsQueued = true; return }
    var parts = ["goals", "list", "--json"]
    if (goalFilter !== "" && goalFilter !== "all") parts.push("--filter", shQuote(goalFilter))
    goalsProc.command = shellCommand(parts.join(" "))
    goalsProc.running = true
  }

  property point lastPointer: Qt.point(-1, -1)
  // True only when the mouse really moved, so a list that rebuilds under a
  // resting cursor does not steal the keyboard selection.
  function pointerMoved(area, mouse) {
    var p = area.mapToItem(null, mouse.x, mouse.y)
    var first = lastPointer.x < 0
    if (!first && Math.abs(p.x - lastPointer.x) < 1 && Math.abs(p.y - lastPointer.y) < 1) return false
    lastPointer = Qt.point(p.x, p.y)
    return !first
  }

  function say(text) {
    actionError = ""
    notice = String(text || "")
    noticeTimer.restart()
  }

  // The things that must be ticked to finish a habit or a goal.
  function stepsOf(kind, item) {
    if (!item) return []
    if (kind === "goal")
      return asList(item.linkedTasks).map(function(t) {
        return { kind: "task", owner: item.id, key: t.id, label: t.title, done: t.completed === true }
      })
    var subs = asList(item.subTasks)
    if (subs.length > 0) {
      var checked = asList(item.checkedSubTasksToday)
      return subs.map(function(name) {
        return { kind: "sub", owner: item.id, key: name, label: name, done: checked.indexOf(name) !== -1 }
      })
    }
    return asList(item.linkedTasksToday).map(function(t) {
      return { kind: "count", owner: item.id, key: t.id, label: t.title, done: t.counted === true }
    })
  }

  function toggleStep(step) {
    if (!step) return
    notice = ""
    if (step.kind === "sub") toggleHabitSubtask(step.owner, step.key)
    else if (step.kind === "count")
      enqueue(shellCommand("habits task " + shQuote(String(step.owner)) + " " + shQuote(step.key) + " --json"), "habits")
    else toggleTask({ id: step.key, completed: step.done })
  }

  function checkHabit(id, reason) {
    var parts = ["habits", "check", shQuote(String(id))]
    if (reason) parts.push("--reason", shQuote(reason))
    enqueue(shellCommand(parts.join(" ") + " --json"), "habits")
  }

  function refreshOpenTasks() {
    if (openProc.running) return
    openProc.command = shellCommand("tasks list --filter all --json")
    openProc.running = true
  }

  // ---- First-run setup: shortcuts (only when asked) and the phone ----
  property var shortcutState: ({ available: false, installed: true, dismissed: false, taken: [], appUrl: "" })
  property bool phoneHintDismissed: false

  function refreshShortcuts() {
    if (shortcutProc.running) return
    shortcutProc.command = shellCommand("shortcuts status --json")
    shortcutProc.running = true
  }

  function addShortcuts(replace) {
    enqueue(shellCommand("shortcuts add " + (replace ? "--replace " : "") + "--json"), "shortcuts", "shortcutsAdd")
  }

  function dismissShortcuts() {
    enqueue(shellCommand("shortcuts later --json"), "shortcuts")
  }

  function openPhoneApp() {
    if (shortcutState.appUrl) Quickshell.execDetached(["xdg-open", String(shortcutState.appUrl)])
  }

  function refreshStatus() {
    if (statusProc.running) return
    statusProc.command = shellCommand("status --json")
    statusProc.running = true
  }

  function previewReminder(text) {
    reminderWanted = String(text || "").trim()
    if (reminderWanted === "" || whenProc.running || reminderPreview.input === reminderWanted) return
    whenProc.asked = reminderWanted
    whenProc.command = shellCommand("when " + shQuote(reminderWanted) + " --json")
    whenProc.running = true
  }

  // True when the field is empty or its phrase has been understood.
  function reminderUsable(text) {
    var t = String(text || "").trim()
    return t === "" || (reminderPreview.input === t && reminderPreview.ok)
  }

  function syncNow() {
    enqueue(shellCommand("sync --json"), "all")
  }

  // ---- Write Queue ----
  function enqueue(command, refreshKind, tag) {
    pendingOps.push({ command: command, refresh: refreshKind || "all", tag: tag || "" })
    pump()
  }

  function pump() {
    if (currentOp !== null || pendingOps.length === 0) return
    var op = pendingOps.shift()
    currentOp = op
    mutateProc.command = op.command
    mutateProc.running = true
  }

  function _finishMutation(exitCode, stdoutText) {
    var op = currentOp
    currentOp = null
    if (exitCode !== 0) {
      var reason = ""
      try { reason = String(JSON.parse(String(stdoutText || "")).error || "") } catch (e) {}
      actionError = exitCode === 127
        ? "quibbit-bridge not found"
        : (reason !== "" ? reason : "Action failed (exit " + exitCode + ")")
    } else {
      actionError = ""
      if (op && op.tag === "shortcutsAdd") {
        try {
          var keys = JSON.parse(String(stdoutText || ""))
          if (keys.ok === false) actionError = String(keys.error || "Shortcuts not added")
          else say("Shortcuts added: " + asList(keys.added).join(", "))
        } catch (e) {}
      }
      if (op && op.tag === "noteAdd") {
        try {
          var obj = JSON.parse(String(stdoutText || ""))
          if (obj && obj.id) noteCreated(String(obj.id))
        } catch (e) {}
      }
      if (op) {
        if (op.refresh === "notes") refreshNotes()
        else if (op.refresh === "tasks" || op.refresh === "goals") {
          // Tasks drive goal progress and linked habits, so they refresh together.
          refreshTasks(); refreshTodayTasks(); refreshOpenTasks(); refreshHabits(); refreshGoals()
        }
        else if (op.refresh === "habits") refreshHabits()
        else if (op.refresh === "shortcuts") refreshShortcuts()
        else refreshAll()
      }
    }
    pump()
  }

  // ---- Notes CRUD ----
  function noteById(id) {
    for (var i = 0; i < notes.length; i++) {
      if (String(notes[i].id) === String(id)) return notes[i]
    }
    return null
  }

  function addNote(title, content, category, colorHex, isPinned, isPrivate) {
    var t = String(title || "").trim()
    var b = String(content || "")
    if (t === "") t = firstLine(b) || "Untitled"
    var parts = ["notes", "add", shQuote(b), "--title", shQuote(t)]
    if (category) parts.push("--category", shQuote(category))
    if (colorHex) parts.push("--color", shQuote(colorHex))
    if (isPinned) parts.push("--pinned")
    if (isPrivate) parts.push("--private")
    enqueue(shellCommand(parts.join(" ") + " --json"), "notes", "noteAdd")
  }

  function saveNote(id, title, content, category, colorHex, isPinned, isPrivate) {
    var t = String(title || "").trim() || "Untitled"
    var parts = ["notes", "save", shQuote(id), "--title", shQuote(t), "--content", shQuote(String(content || ""))]
    if (category !== undefined) parts.push("--category", shQuote(String(category || "General")))
    if (colorHex !== undefined) parts.push("--color", shQuote(String(colorHex || "")))
    if (isPinned !== undefined) parts.push("--pinned", isPinned ? "true" : "false")
    if (isPrivate !== undefined) parts.push("--private", isPrivate ? "true" : "false")
    enqueue(shellCommand(parts.join(" ") + " --json"), "notes")
  }

  function togglePinNote(id) {
    enqueue(shellCommand("notes pin " + shQuote(id) + " --json"), "notes")
  }

  function togglePrivateNote(id) {
    enqueue(shellCommand("notes private " + shQuote(id) + " --json"), "notes")
  }

  function deleteNote(id) {
    enqueue(shellCommand("notes rm " + shQuote(id) + " --json"), "notes")
  }

  function toggleNoteChecklist(noteId, lineIndex) {
    var note = noteById(noteId)
    if (!note) return
    var lines = String(note.content || "").split("\n")
    if (lineIndex < 0 || lineIndex >= lines.length) return
    var m = /^(\s*-\s+\[)([ xX])(\])/.exec(lines[lineIndex])
    if (!m) return
    var checked = m[2].toLowerCase() === "x"
    lines[lineIndex] = m[1] + (checked ? " " : "x") + m[3] + lines[lineIndex].slice(m[0].length)
    var updatedContent = lines.join("\n")
    // Optimistic update
    var next = []
    for (var i = 0; i < notes.length; i++) {
      if (notes[i].id === note.id) {
        var c = Object.assign({}, notes[i])
        c.content = updatedContent
        next.push(c)
      } else next.push(notes[i])
    }
    notes = next
    saveNote(note.id, note.title, updatedContent, note.category, note.color, note.isPinned, note.isPrivate)
  }

  // ---- Tasks CRUD (full TaskItem fields) ----
  function taskById(id) {
    for (var i = 0; i < tasks.length; i++) if (String(tasks[i].id) === String(id)) return tasks[i]
    for (var j = 0; j < todayTasks.length; j++) if (String(todayTasks[j].id) === String(id)) return todayTasks[j]
    return null
  }

  function addTask(fields) {
    var title = String(fields.title || "").trim()
    if (title === "") return
    var parts = ["tasks", "add", shQuote(title)]
    if (fields.description) parts.push("--desc", shQuote(fields.description))
    if (fields.reminderAt) parts.push("--due", shQuote(fields.reminderAt))
    if (fields.priority) parts.push("--priority", String(fields.priority))
    var cats = parseCats(fields.categoriesText || "")
    for (var i = 0; i < cats.length; i++) parts.push("--cat", shQuote(cats[i]))
    if (fields.linkedGoalId) parts.push("--goal-id", shQuote(fields.linkedGoalId))
    if (fields.contactName) parts.push("--contact-name", shQuote(fields.contactName))
    if (fields.contactPhone) parts.push("--contact-phone", shQuote(fields.contactPhone))
    if (fields.contactVia) parts.push("--contact-via", shQuote(fields.contactVia))
    if (fields.repeat) {
      parts.push("--repeat", shQuote(fields.repeat))
      if (fields.repeatInterval && Number(fields.repeatInterval) > 1) {
        parts.push("--repeat-interval", String(fields.repeatInterval))
      }
      if (fields.repeatUntil) parts.push("--repeat-until", shQuote(fields.repeatUntil))
    }
    var images = fields.imagePaths || []
    for (var k = 0; k < images.length; k++) parts.push("--image", shQuote(images[k]))
    enqueue(shellCommand(parts.join(" ") + " --json"), "tasks")
  }

  function saveTask(id, fields) {
    var parts = ["tasks", "save", shQuote(id)]
    if (fields.title !== undefined && String(fields.title).trim() !== "") parts.push(shQuote(String(fields.title).trim()))
    if (fields.description !== undefined) parts.push("--desc", shQuote(String(fields.description || "")))
    if (fields.reminderAt !== undefined) parts.push("--due", shQuote(String(fields.reminderAt || "")))
    if (fields.priority !== undefined) parts.push("--priority", String(fields.priority || 4))
    if (fields.categoriesText !== undefined) {
      var cats = parseCats(fields.categoriesText)
      if (cats.length === 0) parts.push("--cat", shQuote(""))
      else for (var i = 0; i < cats.length; i++) parts.push("--cat", shQuote(cats[i]))
    }
    if (fields.linkedGoalId !== undefined) parts.push("--goal-id", shQuote(String(fields.linkedGoalId || "")))
    if (fields.contactName !== undefined) parts.push("--contact-name", shQuote(String(fields.contactName || "")))
    if (fields.contactPhone !== undefined) parts.push("--contact-phone", shQuote(String(fields.contactPhone || "")))
    if (fields.contactVia !== undefined) parts.push("--contact-via", shQuote(String(fields.contactVia || "")))
    if (fields.repeat !== undefined) parts.push("--repeat", shQuote(String(fields.repeat || "")))
    if (fields.repeatInterval !== undefined) parts.push("--repeat-interval", String(Math.max(1, Number(fields.repeatInterval) || 1)))
    if (fields.repeatUntil !== undefined) parts.push("--repeat-until", shQuote(String(fields.repeatUntil || "")))
    if (fields.imagePaths !== undefined) {
      // An empty value clears the list.
      var images = fields.imagePaths.length > 0 ? fields.imagePaths : [""]
      for (var k = 0; k < images.length; k++) parts.push("--image", shQuote(images[k]))
    }
    enqueue(shellCommand(parts.join(" ") + " --json"), "tasks")
  }

  function toggleTask(task) {
    if (!task) return
    var done = task.completed === true || task.done === true
    enqueue(shellCommand((done ? "tasks undone " : "tasks done ") + shQuote(task.id) + " --json"), "tasks")
  }

  function deleteTask(id) {
    enqueue(shellCommand("tasks rm " + shQuote(id) + " --json"), "tasks")
  }

  // ---- Habits CRUD ----
  function addHabit(fields) {
    var name = String(fields.name || "").trim()
    if (name === "") return
    var parts = ["habits", "add", shQuote(name)]
    parts.push("--score", String(Math.max(1, Number(fields.score) || 1)))
    parts.push("--freq", shQuote(String(fields.frequencyType || "daily")))
    if (fields.weekdaysText) parts.push("--weekdays", shQuote(fields.weekdaysText))
    if (fields.monthdaysText) parts.push("--monthdays", shQuote(fields.monthdaysText))
    if (fields.reminderAt) parts.push("--reminder", shQuote(fields.reminderAt))
    parts.push("--type", shQuote(fields.habitType === "focus" ? "focus" : "standard"))
    if (fields.habitType === "focus") parts.push("--focus-min", String(Math.max(1, Number(fields.focusTargetMinutes) || 30)))
    var subs = fields.subTasks || []
    for (var i = 0; i < subs.length; i++) {
      if (String(subs[i]).trim() !== "") parts.push("--subtask", shQuote(String(subs[i]).trim()))
    }
    var linked = fields.linkedTaskIds || []
    for (var j = 0; j < linked.length; j++) parts.push("--linked-task", shQuote(linked[j]))
    if (fields.requiredTaskCount) parts.push("--req-tasks", String(fields.requiredTaskCount))
    enqueue(shellCommand(parts.join(" ") + " --json"), "habits")
  }

  function saveHabit(id, fields) {
    var parts = ["habits", "save", shQuote(String(id))]
    if (fields.name !== undefined) parts.push("--name", shQuote(String(fields.name || "").trim()))
    if (fields.score !== undefined) parts.push("--score", String(Math.max(1, Number(fields.score) || 1)))
    if (fields.frequencyType !== undefined) parts.push("--freq", shQuote(String(fields.frequencyType || "daily")))
    if (fields.weekdaysText !== undefined) parts.push("--weekdays", shQuote(String(fields.weekdaysText || "")))
    if (fields.monthdaysText !== undefined) parts.push("--monthdays", shQuote(String(fields.monthdaysText || "")))
    if (fields.reminderAt !== undefined) parts.push("--reminder", shQuote(String(fields.reminderAt || "")))
    if (fields.habitType !== undefined) parts.push("--type", shQuote(fields.habitType === "focus" ? "focus" : "standard"))
    if (fields.focusTargetMinutes !== undefined) parts.push("--focus-min", String(Math.max(1, Number(fields.focusTargetMinutes) || 30)))
    if (fields.subTasks !== undefined) {
      var subs = fields.subTasks || []
      if (subs.length === 0) parts.push("--subtask", shQuote(""))
      else for (var i = 0; i < subs.length; i++) parts.push("--subtask", shQuote(String(subs[i]).trim()))
    }
    if (fields.linkedTaskIds !== undefined) {
      var linked = fields.linkedTaskIds.length > 0 ? fields.linkedTaskIds : [""]
      for (var j = 0; j < linked.length; j++) parts.push("--linked-task", shQuote(linked[j]))
      parts.push("--req-tasks", String(Number(fields.requiredTaskCount) || 0))
    }
    enqueue(shellCommand(parts.join(" ") + " --json"), "habits")
  }

  function toggleHabit(id, reason) {
    var parts = ["habits", "toggle", shQuote(String(id))]
    if (reason) parts.push("--reason", shQuote(reason))
    enqueue(shellCommand(parts.join(" ") + " --json"), "habits")
  }

  function toggleHabitSubtask(id, name) {
    enqueue(shellCommand("habits subtask " + shQuote(String(id)) + " " + shQuote(name) + " --json"), "habits")
  }

  function logHabitFocus(id, seconds) {
    enqueue(shellCommand("habits focus " + shQuote(String(id)) + " --seconds " + String(Math.max(0, Math.round(seconds))) + " --json"), "habits")
  }

  function pauseHabit(id, start, end, reason) {
    var parts = ["habits", "pause", shQuote(String(id))]
    if (start) parts.push("--start", shQuote(start))
    if (end) parts.push("--end", shQuote(end))
    if (reason) parts.push("--reason", shQuote(reason))
    enqueue(shellCommand(parts.join(" ") + " --json"), "habits")
  }

  function resumeHabit(id) {
    enqueue(shellCommand("habits resume " + shQuote(String(id)) + " --json"), "habits")
  }

  function deleteHabit(id) {
    enqueue(shellCommand("habits rm " + shQuote(String(id)) + " --json"), "habits")
  }

  // ---- Goals CRUD ----
  function addGoal(fields) {
    var title = String(fields.title || "").trim()
    if (title === "") return
    var parts = ["goals", "add", shQuote(title)]
    if (fields.description) parts.push("--desc", shQuote(fields.description))
    if (fields.progress !== undefined) parts.push("--progress", String(Math.max(0, Math.min(1, Number(fields.progress) || 0))))
    if (fields.deadline) parts.push("--deadline", shQuote(fields.deadline))
    if (fields.category) parts.push("--category", shQuote(fields.category))
    if (fields.color) parts.push("--color", shQuote(fields.color))
    var nids = fields.linkedNoteIds || []
    for (var i = 0; i < nids.length; i++) parts.push("--note-id", shQuote(String(nids[i])))
    var ids = fields.taskIds || []
    for (var j = 0; j < ids.length; j++) parts.push("--task", shQuote(String(ids[j])))
    var fresh = fields.newTasks || []
    for (var k = 0; k < fresh.length; k++) parts.push("--new-task", shQuote(String(fresh[k])))
    enqueue(shellCommand(parts.join(" ") + " --json"), "goals")
  }

  function saveGoal(id, fields) {
    var parts = ["goals", "save", shQuote(String(id))]
    if (fields.title !== undefined) parts.push("--title", shQuote(String(fields.title || "").trim()))
    if (fields.description !== undefined) parts.push("--desc", shQuote(String(fields.description || "")))
    if (fields.progress !== undefined) parts.push("--progress", String(Math.max(0, Math.min(1, Number(fields.progress) || 0))))
    if (fields.deadline !== undefined) parts.push("--deadline", shQuote(String(fields.deadline || "")))
    if (fields.category !== undefined) parts.push("--category", shQuote(String(fields.category || "Personal")))
    if (fields.status !== undefined) parts.push("--status", shQuote(String(fields.status || "active")))
    if (fields.color !== undefined) parts.push("--color", shQuote(String(fields.color || "")))
    if (fields.linkedNoteIds !== undefined) {
      var nids = fields.linkedNoteIds || []
      if (nids.length === 0) parts.push("--note-id", shQuote(""))
      else for (var i = 0; i < nids.length; i++) parts.push("--note-id", shQuote(String(nids[i])))
    }
    if (fields.taskIds !== undefined) {
      var ids = fields.taskIds.length > 0 ? fields.taskIds : [""]
      for (var j = 0; j < ids.length; j++) parts.push("--task", shQuote(String(ids[j])))
    }
    var fresh = fields.newTasks || []
    for (var k = 0; k < fresh.length; k++) parts.push("--new-task", shQuote(String(fresh[k])))
    enqueue(shellCommand(parts.join(" ") + " --json"), "goals")
  }

  function setGoalProgress(id, value) {
    var v = Math.max(0.0, Math.min(1.0, Number(value) || 0.0))
    enqueue(shellCommand("goals progress " + shQuote(String(id)) + " " + v.toFixed(2) + " --json"), "goals")
  }

  function deleteGoal(id) {
    enqueue(shellCommand("goals rm " + shQuote(String(id)) + " --json"), "goals")
  }

  // ---- Media & Clipboard & Voice ----
  function handlePaste() {
    if (mediaBusy) return
    mediaError = ""
    pasteTypesProc.command = ["timeout", "3", "wl-paste", "--list-types"]
    pasteTypesProc.running = true
  }

  function runClipboardText() {
    clipTextProc.command = ["/bin/sh", "-c", "wl-paste --no-newline"]
    clipTextProc.running = true
  }

  function pickMedia(kind) {
    if (mediaBusy) return
    mediaError = ""
    var audio = kind === "audio"
    pickerProc.kind = audio ? "audio" : "image"
    pickerProc.command = ["/bin/sh", "-c",
      "omarchy menu file " + shQuote(audio ? "Pick audio" : "Pick image")
      + " " + shQuote(homeDir + (audio ? "/Music" : "/Pictures"))
      + " " + shQuote(audio ? "mp3 ogg m4a wav opus" : "png jpg jpeg webp gif")]
    pickerProc.running = true
  }

  function runMediaAdd(file, kind, tempPath) {
    var path = String(file || "").trim()
    if (path === "") {
      mediaBusy = false
      cleanupTemp(tempPath)
      return
    }
    mediaBusy = true
    mediaError = ""
    mediaAddProc.pendingTemp = String(tempPath || "")
    mediaAddProc.command = shellCommand("media add " + shQuote(path) + " --kind " + shQuote(kind) + " --json")
    mediaAddProc.running = true
  }

  function newStagingPath(prefix, ext) {
    var nonce = Math.floor(Math.random() * 100000)
    return stagingDir + "/" + prefix + "-" + Date.now() + "-" + nonce + "." + ext
  }

  function startRecording() {
    if (recordState !== "idle" || mediaBusy) return
    mediaError = ""
    var stamp = Date.now() + "-" + Math.floor(Math.random() * 100000)
    recordingWavPath = stagingDir + "/rec-" + stamp + ".wav"
    recordingOggPath = stagingDir + "/rec-" + stamp + ".ogg"
    recordProc.command = [resolvedCliPath, "staging", "record", recordingWavPath]
    recordProc.running = true
    recordState = "recording"
    recordStartedAt = Date.now()
    recordElapsed = 0
    recordTimer.restart()
  }

  function sendRecording() {
    if (recordState !== "recording") return
    recordState = "processing"
    recordTimer.stop()
    recordProc.running = false
    convertDelay.restart()
  }

  function cancelRecording() {
    recordTimer.stop()
    if (recordProc.running) recordProc.running = false
    if (convertProc.running) convertProc.running = false
    recordState = "idle"
    recordElapsed = 0
    cleanupRecordingFiles()
  }

  function cleanupTemp(path) {
    var v = String(path || "").trim()
    if (v === "" || v.indexOf(stagingDir + "/") !== 0) return
    Quickshell.execDetached(["rm", "-f", "--", v])
  }

  function cleanupRecordingFiles() {
    var targets = []
    if (recordingWavPath !== "") targets.push(recordingWavPath)
    if (recordingOggPath !== "") targets.push(recordingOggPath)
    recordingWavPath = ""
    recordingOggPath = ""
    if (targets.length > 0) Quickshell.execDetached(["rm", "-f", "--"].concat(targets))
  }

  function cleanupStaleStaging() {
    if (recordState !== "idle" || mediaBusy) return
    Quickshell.execDetached([resolvedCliPath, "staging", "clean", "--json"])
  }

  function openMediaPath(path, audio) {
    var v = String(path || "")
    if (v === "") return
    if (audio) Quickshell.execDetached(["mpv", "--no-video", "--force-window=no", v])
    else Quickshell.execDetached(["xdg-open", v])
  }

  // ---- Pure Helpers ----
  function firstLine(text) {
    var lines = String(text || "").split("\n")
    for (var i = 0; i < lines.length; i++) {
      var line = lines[i].trim()
      if (line !== "") return line
    }
    return ""
  }

  function parseCats(value) {
    var out = []
    var parts = String(value || "").split(",")
    for (var i = 0; i < parts.length && out.length < 12; i++) {
      var c = parts[i].trim().replace(/^#/, "")
      if (c !== "" && out.indexOf(c) === -1) out.push(c)
    }
    return out
  }

  function formatRecordTime(seconds) {
    var v = Math.max(0, Math.floor(Number(seconds) || 0))
    var m = Math.floor(v / 60)
    var s = v % 60
    return (m < 10 ? "0" : "") + m + ":" + (s < 10 ? "0" : "") + s
  }

  function priorityColor(priority, fgDim, urgentColor) {
    var p = Number(priority) || 4
    if (p === 1) return urgentColor
    if (p === 2) return "#e08a3c"
    if (p === 3) return "#3b82f6"
    return fgDim
  }

  function priorityLabel(priority) {
    var p = Number(priority) || 4
    if (p === 1) return "P1 Urgent"
    if (p === 2) return "P2 High"
    if (p === 3) return "P3 Medium"
    return "P4 Normal"
  }

  // "18:05" -> "6:05 PM"
  function clock12(hhmm) {
    var m = /^(\d{1,2}):(\d{2})$/.exec(String(hhmm || "").trim())
    if (!m || Number(m[1]) > 23) return String(hhmm || "")
    var h = Number(m[1])
    return (h % 12 || 12) + ":" + m[2] + (h < 12 ? " AM" : " PM")
  }

  // A stored reminder as editable text with a 12-hour time; the bridge reads it back.
  function dateTimeText(value) {
    var s = String(value || "").trim()
    var m = /^(\d{4}-\d{2}-\d{2})[T ](\d{2}:\d{2})(:\d{2}(\.\d+)?)?$/.exec(s)
    return m ? m[1] + " " + clock12(m[2]) : s
  }

  // The time of day only, for reminders that repeat daily.
  function timeText(value) {
    var s = String(value || "").trim()
    var m = /^\d{4}-\d{2}-\d{2}[T ](\d{2}:\d{2})(:\d{2}(\.\d+)?)?$/.exec(s)
    return clock12(m ? m[1] : s)
  }

  function dueLabel(reminderAt) {
    var s = String(reminderAt || "").trim()
    if (s.length < 10) return ""
    var dpart = s.slice(0, 10)
    var tpart = s.length >= 16 && s.charAt(10) === "T" ? s.slice(11, 16) : ""
    if (!/^\d{4}-\d{2}-\d{2}$/.test(dpart)) return s
    var p = dpart.split("-")
    var target = new Date(Number(p[0]), Number(p[1]) - 1, Number(p[2]))
    var now = new Date()
    var today = new Date(now.getFullYear(), now.getMonth(), now.getDate())
    var diff = Math.round((target.getTime() - today.getTime()) / 86400000)
    var dayTxt = diff === 0 ? "Today" : (diff === 1 ? "Tomorrow" : (diff < 0 ? "Overdue" : Qt.formatDate(target, "d MMM")))
    return tpart && tpart !== "09:00" ? (dayTxt + " " + clock12(tpart)) : dayTxt
  }

  function isOverdue(reminderAt) {
    var s = String(reminderAt || "").trim()
    if (s.length < 10) return false
    return s.slice(0, 10) < Qt.formatDate(new Date(), "yyyy-MM-dd")
  }

  function plainPreviewLine(line) {
    var t = String(line || "").trim()
    t = t.replace(/^#+\s+/, "")
    t = t.replace(/^[-*]\s+\[[ xX]\]\s?/, "")
    t = t.replace(/^[-*]\s+/, "")
    t = t.replace(/\[([^\]]+)\]\([^)]*\)/g, "$1")
    t = t.replace(/\*\*|__|`/g, "")
    return t.trim()
  }

  // The id tells where an item was made: this computer writes 12 hex characters
  // (habits: ids from 5000 up); everything else came from the phone.
  function sourceOf(kind, item) {
    if (!item || item.id === undefined) return ""
    var pc = kind === "habit" ? Number(item.id) >= 5000 : /^[0-9a-f]{12}$/.test(String(item.id))
    return pc ? "PC" : "Phone"
  }

  function sourceTag(kind, item) {
    var from = sourceOf(kind, item)
    return from === "" ? "" : (from === "PC" ? "󰍹 " : "󰄜 ") + from
  }

  function noteTitle(note) {
    if (!note) return ""
    var t = String(note.title || "").trim()
    if (t !== "") return t
    return plainPreviewLine(firstLine(note.content)) || "Untitled"
  }

  function notePreview(note) {
    if (!note) return ""
    var title = noteTitle(note)
    var lines = String(note.content || "").split("\n")
    for (var i = 0; i < lines.length; i++) {
      var l = plainPreviewLine(lines[i])
      if (l !== "" && l !== title) return l
    }
    return ""
  }

  function noteTags(note) {
    if (!note) return []
    var text = String(note.content || "")
    var out = []
    var m
    var rx = /(^|\s)#([A-Za-z0-9][A-Za-z0-9_-]*)/g
    while ((m = rx.exec(text)) !== null) {
      if (out.indexOf(m[2]) === -1 && out.length < 12) out.push(m[2])
    }
    return out
  }

  // Arrays read through a list delegate's modelData fail Array.isArray(), so
  // every list field goes through here. Returns a real array (possibly empty).
  function asList(value) {
    if (!value || typeof value === "string" || value.length === undefined) return []
    var out = []
    for (var i = 0; i < value.length; i++) out.push(value[i])
    return out
  }

  function filePathFromUrl(value) {
    var s = String(value || "")
    if (s.indexOf("file://") !== 0) return ""
    var path = s.slice(7)
    try { path = decodeURIComponent(path) } catch (e) {}
    return path
  }

  function isAudioPath(path) {
    return /\.(mp3|ogg|opus|wav|m4a|flac|webm)$/i.test(String(path || ""))
  }

  function bodyBlocks(note) {
    if (!note) return []
    var lines = String(note.content || "").split("\n")
    var blocks = []
    var md = []
    function flush() {
      if (md.length === 0) return
      blocks.push({ kind: "markdown", text: md.join("\n") })
      md = []
    }
    for (var i = 0; i < lines.length; i++) {
      var chk = /^(\s*)-\s+\[([ xX])\]\s?(.*)$/.exec(lines[i])
      if (chk) {
        flush()
        blocks.push({ kind: "check", checked: chk[2].toLowerCase() === "x", label: chk[3], lineIndex: i })
        continue
      }
      var pieces = lines[i].split(/(!\[[^\]]*\]\(file:\/\/[^)]+\))/)
      if (pieces.length > 1) {
        for (var k = 0; k < pieces.length; k++) {
          var img = /^!\[([^\]]*)\]\((file:\/\/[^)]+)\)$/.exec(pieces[k])
          if (img) {
            flush()
            blocks.push({ kind: "image", path: filePathFromUrl(img[2]), label: img[1] })
          } else if (pieces[k].trim() !== "") {
            md.push(pieces[k])
          }
        }
        continue
      }
      var aud = /^\s*\[([^\]]*)\]\((file:\/\/[^)]+)\)\s*$/.exec(lines[i])
      if (aud) {
        var ap = filePathFromUrl(aud[2])
        if (ap !== "" && isAudioPath(ap)) {
          flush()
          blocks.push({ kind: "audio", path: ap, label: aud[1] })
          continue
        }
      }
      md.push(lines[i])
    }
    flush()
    return blocks
  }

  function sanitizeMarkdown(value) {
    var text = String(value || "")
    text = text.replace(/!\[([^\]]*)\]\([^)]*\)/g, "$1")
    text = text.replace(/<\s*(img|video|audio|iframe|object|embed|source|link)\b[^>]*>/gi, "")
    text = text.replace(/\[\[([^\[\]\n]+)\]\]/g, function(match, title) {
      var trimmed = String(title || "").trim()
      if (trimmed === "") return match
      return "[" + trimmed + "](quibbitnote:" + encodeURIComponent(trimmed) + ")"
    })
    return text
  }

  function parseJsonList(raw) {
    try {
      var d = JSON.parse(String(raw || "").trim())
      return Array.isArray(d) ? d : null
    } catch (e) {
      return null
    }
  }

  // ---- Live .rev watcher (auto-reloads UI on P2P sync from phone!) ----
  FileView {
    id: revWatcher
    path: store.dataDir + "/.rev"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: store.refreshAll()
  }

  Component.onCompleted: {
    Qt.callLater(function() { store.cleanupStaleStaging() })
    store.refreshAll()
  }

  // ---- Child Processes ----
  Process {
    id: notesProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var parsed = store.parseJsonList(text)
        store.notesLoaded = true
        if (parsed !== null) { store.notes = parsed; store.cliError = ""; store.storeRefreshed() }
      }
    }
    onExited: function(code) {
      store.notesLoaded = true
      if (code === 127) store.cliError = "quibbit-bridge not found"
      if (store._notesQueued) { store._notesQueued = false; store.refreshNotes() }
    }
  }

  Process {
    id: tasksProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var parsed = store.parseJsonList(text)
        store.tasksLoaded = true
        if (parsed !== null) { store.tasks = parsed; store.storeRefreshed() }
      }
    }
    onExited: function() {
      store.tasksLoaded = true
      if (store._tasksQueued) { store._tasksQueued = false; store.refreshTasks() }
    }
  }

  Process {
    id: todayProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var parsed = store.parseJsonList(text)
        if (parsed !== null) { store.todayTasks = parsed; store.storeRefreshed() }
      }
    }
    onExited: function() {
      if (store._todayQueued) { store._todayQueued = false; store.refreshTodayTasks() }
    }
  }

  Process {
    id: habitsProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var parsed = store.parseJsonList(text)
        store.habitsLoaded = true
        if (parsed !== null) { store.habits = parsed; store.storeRefreshed() }
      }
    }
    onExited: function() {
      store.habitsLoaded = true
      if (store._habitsQueued) { store._habitsQueued = false; store.refreshHabits() }
    }
  }

  Process {
    id: heatmapProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          var obj = JSON.parse(String(text || "").trim())
          if (obj && Array.isArray(obj.cells)) store.heatmap = obj
        } catch (e) {}
      }
    }
  }

  Process {
    id: goalsProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var parsed = store.parseJsonList(text)
        store.goalsLoaded = true
        if (parsed !== null) { store.goals = parsed; store.storeRefreshed() }
      }
    }
    onExited: function() {
      store.goalsLoaded = true
      if (store._goalsQueued) { store._goalsQueued = false; store.refreshGoals() }
    }
  }

  Process {
    id: shortcutProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          var obj = JSON.parse(String(text || "").trim())
          if (obj && obj.ok) store.shortcutState = obj
        } catch (e) {}
      }
    }
  }

  Process {
    id: statusProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          var obj = JSON.parse(String(text || "").trim())
          if (obj && typeof obj === "object") store.bridgeStatus = obj
        } catch (e) {}
      }
    }
  }

  Timer {
    id: noticeTimer
    interval: 6000
    onTriggered: { store.notice = ""; store.actionError = "" }
  }

  Process {
    id: openProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var parsed = store.parseJsonList(text)
        if (parsed !== null) store.openTasks = parsed
      }
    }
  }

  Process {
    id: whenProc
    property string asked: ""
    stdout: StdioCollector { id: whenOut; waitForEnd: true }
    onExited: function(code) {
      var obj = {}
      try { obj = JSON.parse(String(whenOut.text || "")) } catch (e) {}
      store.reminderPreview = {
        input: whenProc.asked,
        ok: code === 0 && obj.ok === true,
        label: String(obj.label || ""),
        past: obj.past === true
      }
      if (store.reminderWanted !== whenProc.asked) Qt.callLater(function() { store.previewReminder(store.reminderWanted) })
    }
  }

  // Keeps "synced x min ago" current.
  Timer {
    interval: 15000
    repeat: true
    running: true
    onTriggered: store.refreshStatus()
  }

  Process {
    id: mutateProc
    property string lastOut: ""
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: mutateProc.lastOut = text
    }
    stderr: StdioCollector { waitForEnd: true }
    onExited: function(code) {
      var out = mutateProc.lastOut
      mutateProc.lastOut = ""
      store._finishMutation(code, out)
    }
  }

  Process {
    id: pasteTypesProc
    property string lastOut: ""
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: pasteTypesProc.lastOut = text
    }
    onExited: function(code) {
      var raw = pasteTypesProc.lastOut
      pasteTypesProc.lastOut = ""
      if (code !== 0) {
        if (code === 124) store.mediaError = "Clipboard read timed out"
        return
      }
      var types = String(raw || "").split("\n")
      var mime = "", ext = ""
      for (var i = 0; i < types.length; i++) {
        var t = types[i].trim()
        if (t === "image/png") { mime = "image/png"; ext = "png"; break }
        if (t === "image/jpeg" && mime === "") { mime = "image/jpeg"; ext = "jpg" }
        if (t === "image/webp" && mime === "") { mime = "image/webp"; ext = "webp" }
      }
      if (mime === "") {
        store.runClipboardText()
        return
      }
      var temp = store.newStagingPath("paste", ext)
      store.mediaBusy = true
      pasteSaveProc.tempPath = temp
      pasteSaveProc.lastOut = ""
      pasteSaveProc.command = [
        store.resolvedCliPath, "staging", "paste", mime, temp,
        "--max-bytes", "10485760", "--timeout", "5", "--json"
      ]
      pasteSaveProc.running = true
    }
  }

  Process {
    id: pasteSaveProc
    property string tempPath: ""
    property string lastOut: ""
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: pasteSaveProc.lastOut = text
    }
    onExited: function(code) {
      var errMsg = ""
      if (pasteSaveProc.lastOut !== "") {
        try {
          var parsed = JSON.parse(String(pasteSaveProc.lastOut || "").trim())
          if (parsed && parsed.error) errMsg = String(parsed.error)
        } catch (e) {}
      }
      if (code === 0 && pasteSaveProc.tempPath !== "") {
        store.runMediaAdd(pasteSaveProc.tempPath, "image", pasteSaveProc.tempPath)
      } else {
        store.mediaBusy = false
        store.mediaError = errMsg !== "" ? errMsg : "Could not read clipboard image"
        store.cleanupTemp(pasteSaveProc.tempPath)
      }
      pasteSaveProc.tempPath = ""
      pasteSaveProc.lastOut = ""
    }
  }

  Process {
    id: clipTextProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var t = String(text || "")
        if (t !== "") store.clipboardTextReady(t)
      }
    }
  }

  Process {
    id: pickerProc
    property string kind: "image"
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var lines = String(text || "").split("\n")
        var path = ""
        for (var i = 0; i < lines.length; i++) {
          if (lines[i].trim() !== "") path = lines[i].trim()
        }
        if (path !== "" && path.charAt(0) === "/") store.runMediaAdd(path, pickerProc.kind, "")
      }
    }
  }

  Process {
    id: mediaAddProc
    property string pendingTemp: ""
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var ok = false
        try {
          var d = JSON.parse(String(text || "").trim())
          if (d && d.ok && d.markdown) {
            store.mediaInserted(String(d.markdown), true)
          store.mediaAdded(String(d.path || ""), String(d.kind || ""))
            ok = true
          }
        } catch (e) {}
        if (!ok && store.mediaError === "") store.mediaError = "Attachment failed"
        store.mediaBusy = false
        store.cleanupTemp(mediaAddProc.pendingTemp)
        mediaAddProc.pendingTemp = ""
        store.recordState = "idle"
        store.cleanupRecordingFiles()
      }
    }
    onExited: function(code) {
      if (code !== 0) {
        store.mediaBusy = false
        store.mediaError = "Attachment failed"
        store.cleanupTemp(mediaAddProc.pendingTemp)
        mediaAddProc.pendingTemp = ""
        store.recordState = "idle"
        store.cleanupRecordingFiles()
      }
    }
  }

  Process {
    id: recordProc
    onExited: function() {
      if (store.recordState === "recording") {
        store.recordState = "idle"
        recordTimer.stop()
        store.cleanupRecordingFiles()
      }
    }
  }

  Process {
    id: convertProc
    onExited: function(code) {
      if (code === 0 && store.recordingOggPath !== "") {
        store.runMediaAdd(store.recordingOggPath, "audio", store.recordingOggPath)
      } else {
        store.recordState = "idle"
        store.mediaError = "Audio encoding failed"
        store.cleanupRecordingFiles()
      }
    }
  }

  Timer {
    id: convertDelay
    interval: 250
    repeat: false
    onTriggered: {
      if (store.recordingWavPath === "" || store.recordingOggPath === "") return
      convertProc.command = [store.resolvedCliPath, "staging", "encode", store.recordingWavPath, store.recordingOggPath]
      convertProc.running = true
    }
  }

  Timer {
    id: recordTimer
    interval: 250
    repeat: true
    onTriggered: store.recordElapsed = Math.floor((Date.now() - store.recordStartedAt) / 1000)
  }
}
