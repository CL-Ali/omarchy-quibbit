import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Wayland
import qs.Ui
import qs.Commons
import qs.Commons as Commons

// Full-screen Omawrite-style workspace for Quibbit (Notes, Tasks, Habits, Goals).
// Inspired by the user's attached minimalist monospace layouts and themed via
// Omarchy's active palette (Commons.Color + Style tokens).
OverlayWindow {
  id: ws

  shown: QuibbitStore.workspaceOpen
  readonly property alias contentRoot: wsCatcher
  WlrLayershell.namespace: "omarchy-quibbit-workspace"

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  readonly property color bg: Commons.Color.menu.background
  readonly property color fg: Commons.Color.foreground
  readonly property color dim: Qt.darker(fg, 1.55)
  readonly property color dimmer: Qt.darker(fg, 2.2)
  readonly property color accent: Commons.Color.accent
  readonly property color urgent: Commons.Color.urgent
  readonly property color borderCol: Commons.Color.menu.border
  readonly property color cardFill: Qt.rgba(1, 1, 1, 0.03)
  readonly property color selFill: Style.selectedFillFor(fg, accent)
  readonly property string fontFamily: Style.font.family

  // ---- Navigation & selection indices ----
  property int noteIndex: 0
  property int taskIndex: 0
  property int habitIndex: 0
  property int goalIndex: 0
  property int heatmapDayIndex: 6

  property string noteSearch: ""
  property string habitSearch: ""
  property string goalSearch: ""
  property string confirmKind: ""   // note | task | habit | goal
  property string confirmId: ""
  property string confirmLabel: ""

  // ---- Note page drafts (Omawrite-style full page) ----
  property bool notePagePreview: false
  property string noteDraftTitle: ""
  property string noteDraftBody: ""
  property string noteDraftCategory: "General"
  property string noteDraftColor: ""
  property bool noteDraftPinned: false
  property bool noteDraftPrivate: false

  // ---- Task form drafts (full TaskItem parity) ----
  property bool taskEditorOpen: false
  property string editingTaskId: ""
  property string tdTitle: ""
  property string tdDesc: ""
  property string tdCats: "Main tasks"
  property int tdPriority: 4
  property string tdReminder: ""
  property string tdReminderStored: ""
  property var tdImages: []
  property var pasteTarget: null
  property string tdRepeat: ""
  property int tdRepeatInterval: 1
  property string tdRepeatUntil: ""
  property string tdGoalId: ""
  property string tdContactName: ""
  property string tdContactPhone: ""
  property string tdContactVia: ""

  // ---- Habit form drafts (full HabitDefinition parity) ----
  property bool habitEditorOpen: false
  property string editingHabitId: ""
  property string hdName: ""
  property int hdScore: 1
  property string hdFreq: "daily"
  property var hdWeekdays: [1, 2, 3, 4, 5, 6, 7]
  property string hdMonthdays: ""
  property string hdReminder: ""
  property string hdReminderShown: ""
  property string hdType: "standard"
  property int hdFocusMin: 30
  property string hdSubTasks: ""
  property int hdReqTasks: 0
  property var hdLinkedTasks: []
  property bool habitReasonPrompt: false
  property string habitReasonText: ""
  property int activeFocusHabitId: -1
  property int activeFocusSeconds: 0

  // ---- Goal form drafts (full GoalItem parity) ----
  property bool goalEditorOpen: false
  property string editingGoalId: ""
  property string gdTitle: ""
  property string gdDesc: ""
  property real gdProgress: 0.0
  property string gdDeadline: ""
  property string gdStatus: "active"
  property string gdCategory: "Personal"
  property string gdColor: ""
  property var gdLinkedNotes: []
  property var gdTasks: []      // existing tasks linked to the goal: {id, title, completed}
  property var gdNewTasks: []   // titles to create when the goal is saved
  readonly property bool gdHasTasks: gdTasks.length + gdNewTasks.length > 0
  readonly property var gdCandidates: {
    var q = gdTaskFilter.text.trim().toLowerCase()
    var mine = gdTasks.map(function(t) { return t.id })
    return QuibbitStore.openTasks.filter(function(t) {
      return mine.indexOf(t.id) === -1 && (q === "" || String(t.title).toLowerCase().indexOf(q) !== -1)
    }).slice(0, 12)
  }

  function addGoalTaskDraft() {
    var title = gdNewTaskField.text.trim()
    if (title === "") return false
    gdNewTasks = gdNewTasks.concat([title])
    gdNewTaskField.text = ""
    return true
  }

  // Rendered Markdown with checklists, images and audio.
  component NoteBlocks: Column {
    id: noteBlocks
    property var note: null
    property bool interactive: false
    spacing: Style.space(10)

    Repeater {
      model: QuibbitStore.bodyBlocks(noteBlocks.note)
      delegate: Item {
        required property var modelData
        width: noteBlocks.width
        implicitHeight: modelData.kind === "markdown"
          ? mdText.implicitHeight
          : (modelData.kind === "check" ? chkRow.implicitHeight : (modelData.kind === "image" ? imgBox.height : audBox.height))

        Text {
          id: mdText
          visible: modelData.kind === "markdown"
          width: parent.width
          textFormat: Text.MarkdownText
          text: QuibbitStore.sanitizeMarkdown(modelData.text || "")
          color: ws.fg
          font.family: ws.fontFamily
          font.pixelSize: Style.font.body
          lineHeight: 1.35
          wrapMode: Text.WordWrap
          onLinkActivated: function(link) {
            if (link.indexOf("quibbitnote:") === 0) {
              var want = decodeURIComponent(link.slice(12)).toLowerCase()
              for (var i = 0; i < QuibbitStore.notes.length; i++) {
                if (QuibbitStore.noteTitle(QuibbitStore.notes[i]).toLowerCase() === want) {
                  QuibbitStore.openNotePage(QuibbitStore.notes[i].id)
                  return
                }
              }
            } else if (/^https?:\/\//i.test(link)) {
              Quickshell.execDetached(["xdg-open", link])
            }
          }
        }

        Row {
          id: chkRow
          visible: modelData.kind === "check"
          width: parent.width
          spacing: Style.space(8)
          Text {
            textFormat: Text.PlainText
            text: modelData.checked ? "󰄲" : "󰄱"
            color: modelData.checked ? ws.dim : ws.accent
            font.family: ws.fontFamily
            font.pixelSize: Style.font.title
          }
          Text {
            textFormat: Text.PlainText
            width: Math.max(0, parent.width - Style.space(32))
            text: modelData.label || ""
            color: modelData.checked ? ws.dim : ws.fg
            font.family: ws.fontFamily
            font.pixelSize: Style.font.body
            font.strikeout: modelData.checked === true
            wrapMode: Text.WordWrap
          }
          // Handlers, not a MouseArea: a Row cannot hold an anchored child.
          HoverHandler { cursorShape: Qt.PointingHandCursor }
          TapHandler { enabled: noteBlocks.interactive; onTapped: if (noteBlocks.note) QuibbitStore.toggleNoteChecklist(noteBlocks.note.id, modelData.lineIndex) }
        }

        Rectangle {
          id: imgBox
          visible: modelData.kind === "image"
          width: Math.min(parent.width, Style.space(480))
          height: Style.space(220)
          radius: Style.cornerRadius
          color: ws.cardFill
          Image {
            anchors.fill: parent
            source: modelData.kind === "image" && modelData.path ? ("file://" + modelData.path) : ""
            fillMode: Image.PreserveAspectFit
            asynchronous: true
            cache: false
          }
          MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: QuibbitStore.openMediaPath(modelData.path, false)
          }
        }

        BorderSurface {
          id: audBox
          visible: modelData.kind === "audio"
          width: parent.width
          height: Style.space(36)
          radius: Style.cornerRadius
          color: ws.cardFill
          borderSpec: Border.controlSpec("normal", ws.fg, ws.accent)
          Row {
            anchors.centerIn: parent
            spacing: Style.space(8)
            Text { textFormat: Text.PlainText; text: "󰝚 " + (modelData.label || "Audio") + " (click to play)"; color: ws.fg; font.family: ws.fontFamily; font.pixelSize: Style.font.body }
          }
          MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: QuibbitStore.openMediaPath(modelData.path, true)
          }
        }
      }
    }
  }

  component StepChips: Flow {
    id: chips
    property var steps: []
    property int cursor: -1
    signal picked(int i)
    visible: steps.length > 0
    spacing: Style.space(6)
    Repeater {
      model: chips.steps
      delegate: Item {
        required property var modelData
        required property int index
        width: chip.implicitWidth
        height: chip.implicitHeight
        Button {
          id: chip
          text: (parent.modelData.done ? "✓ " : "○ ") + parent.modelData.label
          active: parent.modelData.done
          bordered: true; foreground: ws.fg; fontFamily: ws.fontFamily; fontSize: Style.font.caption
          horizontalPadding: Style.spacing.sm; verticalPadding: Style.space(4)
          onClicked: chips.picked(parent.index)
        }
        Rectangle {
          anchors.fill: parent
          anchors.margins: -2
          visible: chips.cursor === parent.index
          color: "transparent"
          radius: Style.cornerRadius
          border.width: 2
          border.color: ws.accent
        }
      }
    }
  }

  // ---- Filtered lists ----
  readonly property var filteredNotes: {
    var q = noteSearch.trim().toLowerCase()
    var cat = QuibbitStore.noteCategoryFilter
    var out = []
    for (var i = 0; i < QuibbitStore.notes.length; i++) {
      var n = QuibbitStore.notes[i]
      if (!QuibbitStore.showPrivateNotes && n.isPrivate) continue
      if (cat !== "" && String(n.category || "General") !== cat) continue
      if (q !== "") {
        var hay = (QuibbitStore.noteTitle(n) + " " + String(n.content || "") + " " + String(n.category || "")).toLowerCase()
        if (hay.indexOf(q) === -1) continue
      }
      out.push(n)
    }
    return out
  }

  readonly property var filteredHabits: {
    var q = habitSearch.trim().toLowerCase()
    var out = []
    for (var i = 0; i < QuibbitStore.habits.length; i++) {
      var h = QuibbitStore.habits[i]
      if (q !== "" && String(h.name || "").toLowerCase().indexOf(q) === -1) continue
      out.push(h)
    }
    return out
  }

  readonly property var filteredGoals: {
    var q = goalSearch.trim().toLowerCase()
    var out = []
    for (var i = 0; i < QuibbitStore.goals.length; i++) {
      var g = QuibbitStore.goals[i]
      if (q !== "") {
        var hay = (String(g.title || "") + " " + String(g.description || "") + " " + String(g.category || "")).toLowerCase()
        if (hay.indexOf(q) === -1) continue
      }
      out.push(g)
    }
    return out
  }

  readonly property var currentNote: filteredNotes.length > 0
    ? filteredNotes[Math.max(0, Math.min(filteredNotes.length - 1, noteIndex))] : null
  readonly property var currentTask: QuibbitStore.tasks.length > 0
    ? QuibbitStore.tasks[Math.max(0, Math.min(QuibbitStore.tasks.length - 1, taskIndex))] : null
  readonly property var currentHabit: filteredHabits.length > 0
    ? filteredHabits[Math.max(0, Math.min(filteredHabits.length - 1, habitIndex))] : null
  readonly property var currentGoal: filteredGoals.length > 0
    ? filteredGoals[Math.max(0, Math.min(filteredGoals.length - 1, goalIndex))] : null

  readonly property bool anyModalOpen: confirmKind !== "" || taskEditorOpen || habitEditorOpen || goalEditorOpen || habitReasonPrompt || QuibbitStore.notePageOpen
  readonly property bool anyInputFocused: wsSearchField.activeFocus || quickAddField.activeFocus
    || notePageTitleField.activeFocus || notePageBodyField.activeFocus
    || tdTitleField.activeFocus || tdDescField.activeFocus || tdCatsField.activeFocus || tdRemField.activeFocus || tdRepUntilField.activeFocus || tdCNameField.activeFocus || tdCPhoneField.activeFocus
    || hdNameField.activeFocus || hdMonthField.activeFocus || hdRemField.activeFocus || hdSubsField.activeFocus || habitReasonField.activeFocus
    || gdTitleField.activeFocus || gdDescField.activeFocus || gdDeadField.activeFocus || gdNewTaskField.activeFocus || gdTaskFilter.activeFocus

  function clampAll() {
    noteIndex = Math.max(0, Math.min(Math.max(0, filteredNotes.length - 1), noteIndex))
    taskIndex = Math.max(0, Math.min(Math.max(0, QuibbitStore.tasks.length - 1), taskIndex))
    habitIndex = Math.max(0, Math.min(Math.max(0, filteredHabits.length - 1), habitIndex))
    goalIndex = Math.max(0, Math.min(Math.max(0, filteredGoals.length - 1), goalIndex))
  }

  function focusListKeys() {
    wsCatcher.forceActiveFocus()
  }

  function focusSearchBox() {
    if (QuibbitStore.workspaceTab === "notes" && QuibbitStore.notePageOpen) return
    Qt.callLater(function() { wsSearchField.forceActiveFocus() })
  }

  function moveSelection(dy) {
    if (QuibbitStore.workspaceTab === "notes") {
      if (filteredNotes.length > 0) noteIndex = Math.max(0, Math.min(filteredNotes.length - 1, noteIndex + dy))
    } else if (QuibbitStore.workspaceTab === "tasks") {
      if (QuibbitStore.tasks.length > 0) taskIndex = Math.max(0, Math.min(QuibbitStore.tasks.length - 1, taskIndex + dy))
    } else if (QuibbitStore.workspaceTab === "habits") {
      if (filteredHabits.length > 0) habitIndex = Math.max(0, Math.min(filteredHabits.length - 1, habitIndex + dy))
    } else if (QuibbitStore.workspaceTab === "goals") {
      if (filteredGoals.length > 0) goalIndex = Math.max(0, Math.min(filteredGoals.length - 1, goalIndex + dy))
    }
  }

  function switchTab(t) {
    stepIndex = -1
    if (QuibbitStore.notePageOpen) QuibbitStore.notePageOpen = false
    taskEditorOpen = false
    habitEditorOpen = false
    goalEditorOpen = false
    confirmKind = ""
    QuibbitStore.workspaceTab = t
    if (t === "notes") wsSearchField.text = noteSearch
    else if (t === "tasks") wsSearchField.text = QuibbitStore.taskSearch
    else if (t === "habits") wsSearchField.text = habitSearch
    else if (t === "goals") wsSearchField.text = goalSearch
    focusListKeys()
  }

  function cycleTab(dir) {
    var tabs = ["notes", "tasks", "habits", "goals"]
    var idx = tabs.indexOf(QuibbitStore.workspaceTab)
    switchTab(tabs[(idx + dir + tabs.length) % tabs.length])
  }

  // ---- Note Page Helpers ----
  function loadNoteDraftFromId(id) {
    var n = id !== "" ? QuibbitStore.noteById(id) : null
    noteDraftTitle = n ? String(n.title || "") : ""
    noteDraftBody = n ? String(n.content || "") : ""
    noteDraftCategory = n ? String(n.category || "General") : "General"
    noteDraftColor = n ? String(n.color || "") : ""
    noteDraftPinned = n ? (n.isPinned === true) : false
    noteDraftPrivate = n ? (n.isPrivate === true) : false
    notePageTitleField.text = noteDraftTitle
    notePageBodyField.text = noteDraftBody
    notePagePreview = false
    Qt.callLater(function() {
      if (id === "") notePageTitleField.forceActiveFocus()
      else notePageBodyField.forceActiveFocus()
    })
  }

  function openNewNote() {
    QuibbitStore.openNewNotePage()
    loadNoteDraftFromId("")
  }

  function openSelectedNotePage() {
    if (!currentNote) return
    QuibbitStore.openNotePage(currentNote.id)
    loadNoteDraftFromId(currentNote.id)
  }

  function saveNotePage() {
    if (QuibbitStore.notePageId === "") {
      QuibbitStore.addNote(noteDraftTitle, noteDraftBody, noteDraftCategory, noteDraftColor, noteDraftPinned, noteDraftPrivate)
    } else {
      QuibbitStore.saveNote(QuibbitStore.notePageId, noteDraftTitle, noteDraftBody, noteDraftCategory, noteDraftColor, noteDraftPinned, noteDraftPrivate)
    }
    QuibbitStore.notePageOpen = false
    focusListKeys()
  }

  // Focus follows the view, so typing and the next Ctrl+E keep working.
  function toggleNotePreview() {
    notePagePreview = !notePagePreview
    Qt.callLater(function() {
      if (ws.notePagePreview) ws.focusListKeys()
      else notePageBodyField.forceActiveFocus()
    })
  }

  function insertIntoNoteEditor(snippet) {
    var pos = notePageBodyField.cursorPosition
    var cur = notePageBodyField.text || ""
    var before = cur.slice(0, pos)
    var after = cur.slice(pos)
    var pad = (before.length > 0 && !before.endsWith("\n")) ? "\n" : ""
    notePageBodyField.text = before + pad + snippet + (after.length > 0 && !after.startsWith("\n") ? "\n" : "") + after
    notePageBodyField.cursorPosition = before.length + pad.length + snippet.length
    noteDraftBody = notePageBodyField.text
  }

  function reminderHint(text) {
    var p = QuibbitStore.reminderPreview
    if (p.input !== String(text).trim()) return "Checking time…"
    if (!p.ok) return "Time not understood. Try 6pm, tomorrow 9am, kal 6 baje, in 2h"
    return (p.past ? "This time has passed: " : "Reminds you: ") + p.label
  }

  property bool showHelp: false
  property var pendingSave: null

  // Which sub-task / linked task of the selected habit or goal has the cursor (-1: none).
  property int stepIndex: -1
  readonly property var currentSteps: QuibbitStore.workspaceTab === "habits"
    ? QuibbitStore.stepsOf("habit", currentHabit)
    : (QuibbitStore.workspaceTab === "goals" ? QuibbitStore.stepsOf("goal", currentGoal) : [])
  onHabitIndexChanged: stepIndex = -1
  onGoalIndexChanged: stepIndex = -1

  function firstOpenStep(steps, skip) {
    for (var i = 0; i < steps.length; i++) if (!steps[i].done && i !== skip) return i
    return -1
  }

  // Tick a habit; one with unfinished steps moves the cursor to them instead.
  function activateHabit(h) {
    if (!h) return
    if (!h.checkedToday && String(h.blocker || "") !== "") {
      var steps = QuibbitStore.stepsOf("habit", h)
      if (steps.length === 0) {
        QuibbitStore.say("This habit needs linked tasks first: press e and pick them")
        return
      }
      stepIndex = Math.max(0, firstOpenStep(steps, -1))
      QuibbitStore.say(h.blocker + " · Space ticks the highlighted one")
      return
    }
    QuibbitStore.toggleHabit(h.id, "")
  }

  function spaceOnSteps() {
    var steps = currentSteps
    if (stepIndex >= 0 && stepIndex < steps.length) {
      var step = steps[stepIndex]
      QuibbitStore.toggleStep(step)
      if (!step.done) stepIndex = firstOpenStep(steps, stepIndex)
      return
    }
    if (QuibbitStore.workspaceTab === "habits") { activateHabit(currentHabit); return }
    if (!currentGoal) return
    if (steps.length === 0) {
      QuibbitStore.say("No tasks linked yet: press e to add them, or use ←/→ for progress")
      return
    }
    stepIndex = Math.max(0, firstOpenStep(steps, -1))
    QuibbitStore.say("Space ticks the highlighted task · ←/→ choose · Esc back")
  }

  function moveStep(dx) {
    if (currentSteps.length === 0) return false
    stepIndex = Math.max(-1, Math.min(currentSteps.length - 1, stepIndex + dx))
    return true
  }

  // True when `text` is usable now; otherwise saves again once it is checked.
  function reminderReady(text, retry) {
    if (QuibbitStore.reminderUsable(text)) return true
    if (QuibbitStore.reminderPreview.input === String(text).trim()) {
      QuibbitStore.actionError = "Not saved: check the time you typed"
    } else {
      pendingSave = retry
      QuibbitStore.previewReminder(text)
    }
    return false
  }

  // Ctrl+V in a task field: a copied picture is attached, text is pasted.
  function taskPasteKey(event, field) {
    var mods = event.modifiers
    if (!(mods & Qt.ControlModifier)) return
    if (event.key === Qt.Key_V && !(mods & Qt.ShiftModifier)) {
      pasteTarget = field; QuibbitStore.handlePaste(); event.accepted = true
    } else if (event.key === Qt.Key_I && (mods & Qt.ShiftModifier)) {
      QuibbitStore.pickMedia("image"); event.accepted = true
    }
  }

  // ---- Task Editor Helpers ----
  function openTaskEditor(task) {
    editingTaskId = task ? String(task.id) : ""
    tdTitle = task ? String(task.title || "") : ""
    tdDesc = task ? String(task.description || task.desc || "") : ""
    var cats = task ? QuibbitStore.asList(task.categories) : []
    if (cats.length === 0) cats = ["Main tasks"]
    tdCats = cats.join(", ")
    tdPriority = task ? (Number(task.priority) || 4) : 4
    tdReminder = task ? String(task.reminderAt || "") : ""
    tdRepeat = task ? String(task.repeat || "") : ""
    tdRepeatInterval = task ? (Number(task.repeatInterval) || 1) : 1
    tdRepeatUntil = task ? String(task.repeatUntil || "") : ""
    tdGoalId = task ? String(task.linkedGoalId || "") : ""
    tdContactName = task ? String(task.contactName || "") : ""
    tdContactPhone = task ? String(task.contactPhone || "") : ""
    tdContactVia = task ? String(task.contactVia || "") : ""
    tdImages = task ? QuibbitStore.asList(task.imagePaths) : []

    tdTitleField.text = tdTitle
    tdDescField.text = tdDesc
    tdCatsField.text = tdCats
    tdReminderStored = tdReminder
    tdRemField.text = QuibbitStore.dateTimeText(tdReminderStored)
    tdRepUntilField.text = tdRepeatUntil
    tdCNameField.text = tdContactName
    tdCPhoneField.text = tdContactPhone
    taskEditorOpen = true
    Qt.callLater(function() { tdTitleField.forceActiveFocus() })
  }

  function saveTaskEditor() {
    if (!reminderReady(tdRemField.text, saveTaskEditor)) return
    QuibbitStore.actionError = ""
    var fields = {
      title: tdTitle,
      description: tdDesc,
      categoriesText: tdCats,
      priority: tdPriority,
      // An untouched reminder is saved exactly as it was.
      reminderAt: tdReminder === QuibbitStore.dateTimeText(tdReminderStored) ? tdReminderStored : tdReminder,
      repeat: tdRepeat,
      repeatInterval: tdRepeatInterval,
      repeatUntil: tdRepeatUntil,
      linkedGoalId: tdGoalId,
      contactName: tdContactName,
      contactPhone: tdContactPhone,
      contactVia: tdContactVia,
      imagePaths: tdImages
    }
    if (editingTaskId === "") QuibbitStore.addTask(fields)
    else QuibbitStore.saveTask(editingTaskId, fields)
    taskEditorOpen = false
    focusListKeys()
  }

  // ---- Habit Editor Helpers ----
  function openHabitEditor(h) {
    editingHabitId = h ? String(h.id) : ""
    hdName = h ? String(h.name || "") : ""
    hdScore = h ? (Number(h.score) || 1) : 1
    hdFreq = h ? String(h.frequencyType || "daily") : "daily"
    hdWeekdays = h && QuibbitStore.asList(h.allowedWeekdays).length > 0 ? QuibbitStore.asList(h.allowedWeekdays) : [1, 2, 3, 4, 5, 6, 7]
    hdMonthdays = h ? QuibbitStore.asList(h.allowedMonthDays).join(",") : ""
    hdReminder = h ? String(h.reminderAt || "") : ""
    hdType = h && h.habitType === "focus" ? "focus" : "standard"
    hdFocusMin = h ? (Number(h.focusTargetMinutes) || 30) : 30
    hdSubTasks = h ? QuibbitStore.asList(h.subTasks).join(", ") : ""
    hdReqTasks = h ? (Number(h.requiredTaskCount) || 0) : 0
    hdLinkedTasks = h ? QuibbitStore.asList(h.linkedTaskIds) : []
    QuibbitStore.refreshOpenTasks()

    hdNameField.text = hdName
    hdMonthField.text = hdMonthdays
    hdReminderShown = QuibbitStore.timeText(hdReminder)
    hdRemField.text = hdReminderShown
    hdSubsField.text = (h ? QuibbitStore.asList(h.subTasks) : []).map(function(name) {
      var time = h.subTaskReminders ? h.subTaskReminders[name] : ""
      return time ? name + " " + QuibbitStore.timeText(time) : name
    }).join(", ")
    habitEditorOpen = true
    Qt.callLater(function() { hdNameField.forceActiveFocus() })
  }

  function saveHabitEditor() {
    if (!reminderReady(hdRemField.text, saveHabitEditor)) return
    QuibbitStore.actionError = ""
    var subs = []
    var rawSubs = hdSubsField.text.split(",")
    for (var i = 0; i < rawSubs.length; i++) {
      if (rawSubs[i].trim() !== "") subs.push(rawSubs[i].trim())
    }
    var fields = {
      name: hdNameField.text,
      score: hdScore,
      frequencyType: hdFreq,
      weekdaysText: hdWeekdays.join(","),
      monthdaysText: hdMonthField.text.trim(),
      reminderAt: hdRemField.text.trim() === hdReminderShown ? hdReminder : hdRemField.text.trim(),
      habitType: hdType,
      focusTargetMinutes: hdFocusMin,
      subTasks: subs,
      linkedTaskIds: hdLinkedTasks,
      // Keeps a phone-chosen count; otherwise every linked task is needed.
      requiredTaskCount: hdReqTasks > 0 && hdReqTasks <= hdLinkedTasks.length ? hdReqTasks : hdLinkedTasks.length
    }
    if (editingHabitId === "") QuibbitStore.addHabit(fields)
    else QuibbitStore.saveHabit(editingHabitId, fields)
    habitEditorOpen = false
    focusListKeys()
  }

  // ---- Goal Editor Helpers ----
  function openGoalEditor(g) {
    editingGoalId = g ? String(g.id) : ""
    gdTitle = g ? String(g.title || "") : ""
    gdDesc = g ? String(g.description || "") : ""
    gdProgress = g ? Number(g.progress || 0) : 0.0
    gdDeadline = g ? String(g.deadline || "").slice(0, 10) : Qt.formatDate(new Date(Date.now() + 30 * 86400000), "yyyy-MM-dd")
    gdStatus = g ? String(g.status || "active") : "active"
    gdCategory = g ? String(g.category || "Personal") : "Personal"
    gdColor = g ? String(g.color || "#4f46e5") : "#4f46e5"
    gdLinkedNotes = g ? QuibbitStore.asList(g.linkedNoteIds) : []
    gdTasks = g ? QuibbitStore.asList(g.linkedTasks).map(function(t) { return { id: t.id, title: t.title, completed: t.completed === true } }) : []
    gdNewTasks = []
    gdNewTaskField.text = ""
    gdTaskFilter.text = ""
    QuibbitStore.refreshOpenTasks()

    gdTitleField.text = gdTitle
    gdDescField.text = gdDesc
    gdDeadField.text = gdDeadline
    goalEditorOpen = true
    Qt.callLater(function() { gdTitleField.forceActiveFocus() })
  }

  function saveGoalEditor() {
    if (!reminderReady(gdDeadField.text, saveGoalEditor)) return
    QuibbitStore.actionError = ""
    if (gdTitleField.text.trim() === "") { QuibbitStore.say("Give the goal a title first"); return }
    addGoalTaskDraft()
    var fields = {
      taskIds: gdTasks.map(function(t) { return t.id }),
      newTasks: gdNewTasks,
      title: gdTitleField.text,
      description: gdDescField.text,
      progress: gdProgress,
      deadline: gdDeadField.text.trim(),
      status: gdStatus,
      category: gdCategory,
      color: gdColor,
      linkedNoteIds: gdLinkedNotes
    }
    if (editingGoalId === "") QuibbitStore.addGoal(fields)
    else QuibbitStore.saveGoal(editingGoalId, fields)
    goalEditorOpen = false
    focusListKeys()
  }

  // ---- Delete confirmation ----
  function requestDelete() {
    if (QuibbitStore.workspaceTab === "notes" && currentNote) {
      confirmKind = "note"; confirmId = currentNote.id; confirmLabel = QuibbitStore.noteTitle(currentNote)
    } else if (QuibbitStore.workspaceTab === "tasks" && currentTask) {
      confirmKind = "task"; confirmId = currentTask.id; confirmLabel = currentTask.title
    } else if (QuibbitStore.workspaceTab === "habits" && currentHabit) {
      confirmKind = "habit"; confirmId = String(currentHabit.id); confirmLabel = currentHabit.name
    } else if (QuibbitStore.workspaceTab === "goals" && currentGoal) {
      confirmKind = "goal"; confirmId = currentGoal.id; confirmLabel = currentGoal.title
    }
  }

  function confirmDelete() {
    var k = confirmKind, id = confirmId
    confirmKind = ""; confirmId = ""; confirmLabel = ""
    if (k === "note") QuibbitStore.deleteNote(id)
    else if (k === "task") QuibbitStore.deleteTask(id)
    else if (k === "habit") QuibbitStore.deleteHabit(id)
    else if (k === "goal") QuibbitStore.deleteGoal(id)
    focusListKeys()
  }

  function handleEscape() {
    if (showHelp) { showHelp = false; focusListKeys(); return }
    if (confirmKind !== "") { confirmKind = ""; focusListKeys(); return }
    if (habitReasonPrompt) { habitReasonPrompt = false; focusListKeys(); return }
    if (stepIndex >= 0 && !habitEditorOpen && !goalEditorOpen && !wsSearchField.activeFocus) { stepIndex = -1; return }
    if (QuibbitStore.recordState !== "idle") { QuibbitStore.cancelRecording(); return }
    if (taskEditorOpen) { taskEditorOpen = false; focusListKeys(); return }
    if (habitEditorOpen) { habitEditorOpen = false; focusListKeys(); return }
    if (goalEditorOpen) { goalEditorOpen = false; focusListKeys(); return }
    if (QuibbitStore.notePageOpen) { QuibbitStore.notePageOpen = false; focusListKeys(); return }
    if (wsSearchField.activeFocus) {
      if (wsSearchField.text !== "") wsSearchField.text = ""
      focusListKeys()
      return
    }
    if (quickAddField.activeFocus) { quickAddField.text = ""; focusListKeys(); return }
    QuibbitStore.closeWorkspace()
  }

  onShownChanged: {
    if (!shown) return
    confirmKind = ""
    taskEditorOpen = false
    habitEditorOpen = false
    goalEditorOpen = false
    habitReasonPrompt = false
    showHelp = false
    stepIndex = -1
    QuibbitStore.notice = ""
    noteSearch = ""
    habitSearch = ""
    goalSearch = ""
    QuibbitStore.taskSearch = ""
    wsSearchField.text = ""
    noteIndex = 0
    taskIndex = 0
    habitIndex = 0
    goalIndex = 0
    if (QuibbitStore.notePageOpen) {
      loadNoteDraftFromId(QuibbitStore.notePageId)
    } else {
      Qt.callLater(function() { focusListKeys() })
    }
  }

  onContentRevealedChanged: {
    if (!contentRevealed) return
    if (QuibbitStore.notePageOpen) {
      if (QuibbitStore.notePageId === "") notePageTitleField.forceActiveFocus()
      else notePageBodyField.forceActiveFocus()
    } else {
      focusListKeys()
    }
  }

  Connections {
    target: QuibbitStore
    function onStoreRefreshed() { ws.clampAll() }
    function onReminderPreviewChanged() {
      var save = ws.pendingSave
      ws.pendingSave = null
      if (save) save()
    }
    function onMediaAdded(path, kind) {
      if (ws.shown && ws.taskEditorOpen && kind === "image" && path !== "")
        ws.tdImages = ws.tdImages.concat([path])
    }
    function onMediaInserted(markdown) {
      if (ws.shown && QuibbitStore.notePageOpen) ws.insertIntoNoteEditor(markdown)
    }
    function onClipboardTextReady(text) {
      if (ws.shown && QuibbitStore.notePageOpen) ws.insertIntoNoteEditor(text)
      else if (ws.shown && ws.taskEditorOpen && ws.pasteTarget) {
        ws.pasteTarget.remove(ws.pasteTarget.selectionStart, ws.pasteTarget.selectionEnd)
        ws.pasteTarget.insert(ws.pasteTarget.cursorPosition, String(text).replace(/\n+/g, " "))
      }
    }
    function onNotePageOpenChanged() {
      if (ws.shown && QuibbitStore.notePageOpen) ws.loadNoteDraftFromId(QuibbitStore.notePageId)
    }
  }

  Timer {
    id: focusSessionTimer
    interval: 1000
    repeat: true
    running: ws.activeFocusHabitId !== -1
    onTriggered: ws.activeFocusSeconds += 1
  }

  // ---- Scrim + Full-screen surface ----
  Rectangle {
    anchors.fill: parent
    color: ws.bg
  }

  Item {
    id: wsCatcher
    anchors.fill: parent
    anchors.margins: Style.space(18)
    focus: true

    Keys.priority: Keys.BeforeItem
    Keys.onPressed: function(event) {
      // Global workspace shortcuts work even in editors where safe
      if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_S && QuibbitStore.notePageOpen) {
        ws.saveNotePage(); event.accepted = true; return
      }
      if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_E && QuibbitStore.notePageOpen) {
        ws.toggleNotePreview(); event.accepted = true; return
      }
      if ((event.modifiers & Qt.ControlModifier) && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) {
        if (QuibbitStore.notePageOpen) { ws.saveNotePage(); event.accepted = true; return }
        if (ws.taskEditorOpen) { ws.saveTaskEditor(); event.accepted = true; return }
        if (ws.habitEditorOpen) { ws.saveHabitEditor(); event.accepted = true; return }
        if (ws.goalEditorOpen) { ws.saveGoalEditor(); event.accepted = true; return }
      }
      if (event.key === Qt.Key_F11) {
        QuibbitStore.closeWorkspace(); event.accepted = true; return
      }

      if (event.key === Qt.Key_Escape) { ws.handleEscape(); event.accepted = true; return }

      if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter) && ws.confirmKind === "") {
        if (ws.taskEditorOpen) { ws.saveTaskEditor(); event.accepted = true; return }
        if (ws.habitEditorOpen) { ws.saveHabitEditor(); event.accepted = true; return }
        if (ws.goalEditorOpen) { ws.saveGoalEditor(); event.accepted = true; return }
      }

      if (ws.anyInputFocused) return

      if (event.text === "?") { ws.showHelp = !ws.showHelp; event.accepted = true; return }
      if (ws.showHelp) { event.accepted = true; return }

      if (ws.confirmKind !== "") {
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.text === "y" || event.text === "Y") {
          ws.confirmDelete(); event.accepted = true
        }
        return
      }

      if (QuibbitStore.notePageOpen || ws.taskEditorOpen || ws.habitEditorOpen || ws.goalEditorOpen || ws.habitReasonPrompt) return

      // Tab switching: Ctrl+1..4 or 1..4 or Tab
      var ctrl = !!(event.modifiers & Qt.ControlModifier)
      if (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) {
        ws.cycleTab((event.modifiers & Qt.ShiftModifier) || event.key === Qt.Key_Backtab ? -1 : 1)
        event.accepted = true; return
      }
      if (event.key === Qt.Key_1 && (ctrl || QuibbitStore.workspaceTab !== "tasks")) { ws.switchTab("notes"); event.accepted = true; return }
      if (event.key === Qt.Key_2 && (ctrl || QuibbitStore.workspaceTab !== "tasks")) { ws.switchTab("tasks"); event.accepted = true; return }
      if (event.key === Qt.Key_3 && (ctrl || QuibbitStore.workspaceTab !== "tasks")) { ws.switchTab("habits"); event.accepted = true; return }
      if (event.key === Qt.Key_4 && (ctrl || QuibbitStore.workspaceTab !== "tasks")) { ws.switchTab("goals"); event.accepted = true; return }

      if (event.text === "/" || (ctrl && (event.key === Qt.Key_F))) {
        ws.focusSearchBox(); event.accepted = true; return
      }

      if (event.key === Qt.Key_Down || event.text === "j") { ws.moveSelection(1); event.accepted = true; return }
      if (event.key === Qt.Key_Up || event.text === "k") { ws.moveSelection(-1); event.accepted = true; return }

      if (event.text === "n" || (ctrl && event.key === Qt.Key_N)) {
        if (QuibbitStore.workspaceTab === "notes") ws.openNewNote()
        else if (QuibbitStore.workspaceTab === "tasks") ws.openTaskEditor(null)
        else if (QuibbitStore.workspaceTab === "habits") ws.openHabitEditor(null)
        else if (QuibbitStore.workspaceTab === "goals") ws.openGoalEditor(null)
        event.accepted = true; return
      }

      if (event.text === "t" && QuibbitStore.workspaceTab === "tasks") {
        Qt.callLater(function() { quickAddField.forceActiveFocus() })
        event.accepted = true; return
      }

      if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.text === "e" || (ctrl && event.key === Qt.Key_E)) {
        if (QuibbitStore.workspaceTab === "notes") ws.openSelectedNotePage()
        else if (QuibbitStore.workspaceTab === "tasks" && ws.currentTask) ws.openTaskEditor(ws.currentTask)
        else if (QuibbitStore.workspaceTab === "habits" && ws.currentHabit) ws.openHabitEditor(ws.currentHabit)
        else if (QuibbitStore.workspaceTab === "goals" && ws.currentGoal) ws.openGoalEditor(ws.currentGoal)
        event.accepted = true; return
      }

      if (event.key === Qt.Key_Space) {
        if (QuibbitStore.workspaceTab === "tasks" && ws.currentTask) QuibbitStore.toggleTask(ws.currentTask)
        else if (QuibbitStore.workspaceTab === "habits" || QuibbitStore.workspaceTab === "goals") ws.spaceOnSteps()
        event.accepted = true; return
      }

      if (event.key === Qt.Key_Delete || event.text === "d") {
        ws.requestDelete(); event.accepted = true; return
      }

      // Context-specific shortcuts
      if (QuibbitStore.workspaceTab === "notes") {
        if ((ctrl && event.key === Qt.Key_P) || event.text === "p") {
          if (ws.currentNote) QuibbitStore.togglePinNote(ws.currentNote.id)
          event.accepted = true; return
        }
        if (ctrl && event.key === Qt.Key_H) {
          QuibbitStore.showPrivateNotes = !QuibbitStore.showPrivateNotes
          event.accepted = true; return
        }
        if (ctrl && event.key === Qt.Key_Y && ws.currentNote) {
          Quickshell.execDetached(["wl-copy", String(ws.currentNote.content || "")])
          event.accepted = true; return
        }
      } else if (QuibbitStore.workspaceTab === "tasks") {
        if (event.key >= Qt.Key_1 && event.key <= Qt.Key_4 && ws.currentTask) {
          QuibbitStore.saveTask(ws.currentTask.id, { priority: event.key - Qt.Key_0 })
          event.accepted = true; return
        }
      } else if (QuibbitStore.workspaceTab === "habits" && ws.currentHabit) {
        if (event.key === Qt.Key_Left || event.key === Qt.Key_Right) {
          ws.moveStep(event.key === Qt.Key_Right ? 1 : -1); event.accepted = true; return
        }
        if (event.text === "r") {
          if (!ws.currentHabit.checkedToday && String(ws.currentHabit.blocker || "") !== "") {
            ws.activateHabit(ws.currentHabit); event.accepted = true; return
          }
          ws.habitReasonText = ""
          habitReasonField.text = ""
          ws.habitReasonPrompt = true
          Qt.callLater(function() { habitReasonField.forceActiveFocus() })
          event.accepted = true; return
        }
        if (event.text === "p") {
          if (ws.currentHabit.pausedToday) QuibbitStore.resumeHabit(ws.currentHabit.id)
          else QuibbitStore.pauseHabit(ws.currentHabit.id, "", "", "Paused from Omarchy")
          event.accepted = true; return
        }
        if (event.text === "f" && ws.currentHabit.habitType === "focus") {
          if (ws.activeFocusHabitId === Number(ws.currentHabit.id)) {
            QuibbitStore.logHabitFocus(ws.activeFocusHabitId, Number(ws.currentHabit.focusSecondsToday || 0) + ws.activeFocusSeconds)
            ws.activeFocusHabitId = -1; ws.activeFocusSeconds = 0
          } else {
            ws.activeFocusHabitId = Number(ws.currentHabit.id); ws.activeFocusSeconds = 0
          }
          event.accepted = true; return
        }
      } else if (QuibbitStore.workspaceTab === "goals" && ws.currentGoal) {
        if ((event.key === Qt.Key_Left || event.key === Qt.Key_Right) && ws.moveStep(event.key === Qt.Key_Right ? 1 : -1)) {
          event.accepted = true; return
        }
        if (event.key === Qt.Key_Right || event.text === "+" || event.text === "l") {
          QuibbitStore.setGoalProgress(ws.currentGoal.id, Math.min(1.0, Number(ws.currentGoal.progress || 0) + 0.05))
          event.accepted = true; return
        }
        if (event.key === Qt.Key_Left || event.text === "-" || event.text === "h") {
          QuibbitStore.setGoalProgress(ws.currentGoal.id, Math.max(0.0, Number(ws.currentGoal.progress || 0) - 0.05))
          event.accepted = true; return
        }
      }
    }

    // ---- Top Bar ----
    Item {
      id: topBar
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.top: parent.top
      height: Style.space(42)

      Row {
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        spacing: Style.space(8)

        Text {
          textFormat: Text.PlainText
          text: "QUIBBIT"
          color: ws.accent
          font.family: ws.fontFamily
          font.pixelSize: Style.font.heading
          font.bold: true
          anchors.verticalCenter: parent.verticalCenter
        }

        Repeater {
          model: [
            { key: "notes", label: "1 Notes", count: ws.filteredNotes.length },
            { key: "tasks", label: "2 Tasks", count: QuibbitStore.tasks.length },
            { key: "habits", label: "3 Habits", count: ws.filteredHabits.length },
            { key: "goals", label: "4 Goals", count: ws.filteredGoals.length }
          ]
          delegate: Button {
            required property var modelData
            text: modelData.label + " (" + modelData.count + ")"
            active: QuibbitStore.workspaceTab === modelData.key
            bordered: true
            foreground: ws.fg
            fontFamily: ws.fontFamily
            horizontalPadding: Style.spacing.md
            onClicked: ws.switchTab(modelData.key)
          }
        }
      }

      Row {
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        spacing: Style.space(8)

        Text {
          textFormat: Text.PlainText
          anchors.verticalCenter: parent.verticalCenter
          color: QuibbitStore.bridgeStatus.daemonRunning && QuibbitStore.bridgeStatus.lastSyncAt ? "#10b981" : ws.dim
          font.family: ws.fontFamily
          font.pixelSize: Style.font.caption
          text: {
            var st = QuibbitStore.bridgeStatus
            if (!st.daemonRunning) return "○ Sync service is off"
            if (st.lastSyncAt) {
              var mins = Math.max(0, Math.floor((Date.now() - Date.parse(st.lastSyncAt)) / 60000))
              var ago = mins < 1 ? "just now" : mins < 60 ? mins + " min ago" : mins < 1440 ? Math.floor(mins / 60) + " h ago" : Math.floor(mins / 1440) + " d ago"
              var far = (st.peers || []).some(function(p) { return p.name === st.lastPeerName && String(p.transport).indexOf("internet") === 0 })
              return (mins < 5 ? "● " : "○ ") + "Synced " + ago + (st.lastPeerName ? " · " + st.lastPeerName : "") + (far ? " · internet" : "")
            }
            var code = st.pairingCode ? "Phone pairing code: " + st.pairingCode : "Phone not paired"
            return st.firewallBlocksLan ? code + " · firewall blocks Wi-Fi" : code
          }
        }

        Button {
          text: "? Keys"
          active: ws.showHelp
          bordered: true
          foreground: ws.fg
          fontFamily: ws.fontFamily
          horizontalPadding: Style.spacing.sm
          onClicked: { ws.showHelp = !ws.showHelp; ws.focusListKeys() }
        }

        Button {
          text: strings.t("action.sync")
          bordered: true
          foreground: ws.fg
          fontFamily: ws.fontFamily
          horizontalPadding: Style.spacing.sm
          onClicked: QuibbitStore.syncNow()
        }

        PanelActionButton {
          iconText: "󰅖"
          foreground: ws.fg
          fontFamily: ws.fontFamily
          tooltipText: "Close (Esc)"
          onClicked: QuibbitStore.closeWorkspace()
        }
      }
    }

    // ---- Search + Confirm Strip (when in list mode) ----
    Column {
      id: subBar
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.top: topBar.bottom
      anchors.topMargin: Style.space(8)
      spacing: Style.space(6)
      visible: !QuibbitStore.notePageOpen && !ws.taskEditorOpen && !ws.habitEditorOpen && !ws.goalEditorOpen

      Row {
        width: parent.width
        spacing: Style.space(10)

        TextField {
          id: wsSearchField
          width: Math.max(200, parent.width - rightControls.width - parent.spacing)
          placeholderText: {
            if (QuibbitStore.workspaceTab === "notes") return strings.t("notes.search") + " (/)"
            if (QuibbitStore.workspaceTab === "tasks") return strings.t("tasks.search") + " (/)"
            if (QuibbitStore.workspaceTab === "habits") return strings.t("habits.search") + " (/)"
            return strings.t("goals.search") + " (/)"
          }
          foreground: ws.fg
          accent: ws.accent
          onTextChanged: {
            if (QuibbitStore.workspaceTab === "notes") { ws.noteSearch = text; ws.noteIndex = 0 }
            else if (QuibbitStore.workspaceTab === "tasks") { QuibbitStore.taskSearch = text; ws.taskIndex = 0; taskSearchTimer.restart() }
            else if (QuibbitStore.workspaceTab === "habits") { ws.habitSearch = text; ws.habitIndex = 0 }
            else if (QuibbitStore.workspaceTab === "goals") { ws.goalSearch = text; ws.goalIndex = 0 }
          }
          Keys.priority: Keys.BeforeItem
          Keys.onPressed: function(event) {
            // FIX: Down/Up directly navigates results & moves focus to list so Space/Enter works on row 2!
            if (event.key === Qt.Key_Down) {
              ws.moveSelection(1)
              ws.focusListKeys()
              event.accepted = true
            } else if (event.key === Qt.Key_Up) {
              ws.moveSelection(-1)
              ws.focusListKeys()
              event.accepted = true
            } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
              ws.focusListKeys()
              event.accepted = true
            } else if (event.key === Qt.Key_Escape) {
              if (wsSearchField.text !== "") wsSearchField.text = ""
              ws.focusListKeys()
              event.accepted = true
            }
          }
        }

        Row {
          id: rightControls
          spacing: Style.space(8)
          anchors.verticalCenter: parent.verticalCenter

          Button {
            visible: QuibbitStore.workspaceTab === "notes"
            text: QuibbitStore.showPrivateNotes ? "󰈈 Private" : "󰈉 Hidden"
            active: QuibbitStore.showPrivateNotes
            bordered: true
            foreground: ws.fg
            fontFamily: ws.fontFamily
            horizontalPadding: Style.spacing.sm
            onClicked: QuibbitStore.showPrivateNotes = !QuibbitStore.showPrivateNotes
          }

          Button {
            text: QuibbitStore.workspaceTab === "notes" ? "+ New Page (Ctrl+N)" : "+ New (n)"
            active: true
            bordered: true
            foreground: ws.fg
            fontFamily: ws.fontFamily
            horizontalPadding: Style.spacing.md
            onClicked: {
              if (QuibbitStore.workspaceTab === "notes") ws.openNewNote()
              else if (QuibbitStore.workspaceTab === "tasks") ws.openTaskEditor(null)
              else if (QuibbitStore.workspaceTab === "habits") ws.openHabitEditor(null)
              else if (QuibbitStore.workspaceTab === "goals") ws.openGoalEditor(null)
            }
          }
        }
      }

      // Delete confirmation bar
      BorderSurface {
        width: parent.width
        height: Style.space(38)
        visible: ws.confirmKind !== ""
        color: Qt.rgba(0.9, 0.25, 0.25, 0.14)
        borderSpec: Border.controlSpec("selected", ws.urgent, ws.urgent)
        radius: Style.cornerRadius

        Row {
          anchors.fill: parent
          anchors.leftMargin: Style.space(12)
          anchors.rightMargin: Style.space(12)
          spacing: Style.space(10)

          Text {
            textFormat: Text.PlainText
            text: strings.t("confirm.delete").arg(ws.confirmLabel)
            color: ws.fg
            font.family: ws.fontFamily
            font.pixelSize: Style.font.body
            anchors.verticalCenter: parent.verticalCenter
          }
          Button {
            text: "Delete (Enter)"
            active: true
            foreground: ws.urgent
            fontFamily: ws.fontFamily
            onClicked: ws.confirmDelete()
            anchors.verticalCenter: parent.verticalCenter
          }
          Button {
            text: "Cancel (Esc)"
            foreground: ws.fg
            fontFamily: ws.fontFamily
            onClicked: { ws.confirmKind = ""; ws.focusListKeys() }
            anchors.verticalCenter: parent.verticalCenter
          }
        }
      }
    }

    Timer {
      id: taskSearchTimer
      interval: 180
      repeat: false
      onTriggered: QuibbitStore.refreshTasks()
    }

    // ---- Main Content Area ----
    Item {
      id: bodyArea
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.top: subBar.visible ? subBar.bottom : topBar.bottom
      anchors.topMargin: Style.space(12)
      anchors.bottom: bottomHintBar.top
      anchors.bottomMargin: Style.space(10)

      // ================================================================
      // 1A. NOTES SPLIT-PANE (Screenshot 1 Design!)
      // ================================================================
      Row {
        anchors.fill: parent
        spacing: Style.space(16)
        visible: QuibbitStore.workspaceTab === "notes" && !QuibbitStore.notePageOpen

        // Left list pane
        Item {
          width: Math.max(260, parent.width * 0.34)
          height: parent.height

          Column {
            anchors.fill: parent
            spacing: Style.space(6)

            Row {
              width: parent.width
              spacing: Style.space(6)
              Repeater {
                model: ["", "General", "Work", "Personal", "Ideas"]
                delegate: Button {
                  required property string modelData
                  text: modelData === "" ? "All" : modelData
                  active: QuibbitStore.noteCategoryFilter === modelData
                  bordered: true
                  foreground: ws.fg
                  fontFamily: ws.fontFamily
                  fontSize: Style.font.caption
                  horizontalPadding: Style.spacing.sm
                  verticalPadding: Style.space(3)
                  onClicked: { QuibbitStore.noteCategoryFilter = modelData; ws.noteIndex = 0 }
                }
              }
            }

            ListView {
              id: notesListView
              width: parent.width
              height: Math.max(0, parent.height - Style.space(34))
              clip: true
              spacing: Style.space(4)
              model: ws.filteredNotes
              currentIndex: ws.noteIndex

              delegate: BorderSurface {
                id: noteCard
                required property var modelData
                required property int index
                width: notesListView.width
                height: noteCol.implicitHeight + Style.space(16)
                radius: Style.cornerRadius
                color: ws.noteIndex === index ? ws.selFill : "transparent"
                borderSpec: Border.controlSpec(ws.noteIndex === index ? "selected" : "normal", ws.fg, ws.accent)

                Rectangle {
                  visible: String(modelData.color || "") !== ""
                  anchors.left: parent.left
                  anchors.top: parent.top
                  anchors.bottom: parent.bottom
                  width: Style.space(3)
                  color: String(modelData.color || ws.accent)
                }

                Column {
                  id: noteCol
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.leftMargin: Style.space(12)
                  anchors.rightMargin: Style.space(10)
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: Style.space(3)

                  Row {
                    width: parent.width
                    spacing: Style.space(6)
                    Text {
                      textFormat: Text.PlainText
                      width: Math.max(0, parent.width - (modelData.isPinned ? Style.space(18) : 0) - (modelData.isPrivate ? Style.space(18) : 0))
                      text: QuibbitStore.noteTitle(modelData)
                      color: ws.noteIndex === index ? ws.accent : ws.fg
                      font.family: ws.fontFamily
                      font.pixelSize: Style.font.body
                      font.bold: true
                      elide: Text.ElideRight
                    }
                    Text {
                      visible: modelData.isPrivate === true
                      textFormat: Text.PlainText
                      text: "󰌾"
                      color: ws.dim
                      font.family: ws.fontFamily
                      font.pixelSize: Style.font.caption
                    }
                    Text {
                      visible: modelData.isPinned === true
                      textFormat: Text.PlainText
                      text: "󰐃"
                      color: ws.accent
                      font.family: ws.fontFamily
                      font.pixelSize: Style.font.caption
                    }
                  }

                  Text {
                    textFormat: Text.PlainText
                    width: parent.width
                    visible: QuibbitStore.notePreview(modelData) !== ""
                    text: QuibbitStore.notePreview(modelData)
                    color: ws.dim
                    font.family: ws.fontFamily
                    font.pixelSize: Style.font.caption
                    elide: Text.ElideRight
                  }

                  Text {
                    textFormat: Text.PlainText
                    width: parent.width
                    text: QuibbitStore.sourceTag("note", modelData)
                    color: ws.dim
                    font.family: ws.fontFamily
                    font.pixelSize: Style.font.caption
                  }
                }

                MouseArea {
                  anchors.fill: parent
                  hoverEnabled: true
                  onPositionChanged: function(mouse) { if (QuibbitStore.pointerMoved(this, mouse)) ws.noteIndex = index }
                  onClicked: { ws.noteIndex = index; ws.openSelectedNotePage() }
                }
              }
            }
          }
        }

        // Divider
        Rectangle {
          width: 1
          height: parent.height
          color: ws.dimmer
          opacity: 0.5
        }

        // Right preview pane
        Flickable {
          id: notePreviewFlick
          width: Math.max(300, parent.width - parent.width * 0.34 - Style.space(33))
          height: parent.height
          clip: true
          contentWidth: width
          contentHeight: notePreviewCol.implicitHeight + Style.space(20)

          Column {
            id: notePreviewCol
            width: notePreviewFlick.width - Style.space(12)
            spacing: Style.space(10)
            visible: ws.currentNote !== null

            Row {
              width: parent.width
              spacing: Style.space(8)
              Text {
                textFormat: Text.PlainText
                width: Math.max(0, parent.width - Style.space(150))
                text: ws.currentNote ? QuibbitStore.noteTitle(ws.currentNote) : ""
                color: ws.accent
                font.family: ws.fontFamily
                font.pixelSize: Style.font.heading * 1.25
                font.bold: true
                wrapMode: Text.WordWrap
              }
              Button {
                text: "Edit Page (e)"
                active: true
                bordered: true
                foreground: ws.fg
                fontFamily: ws.fontFamily
                onClicked: ws.openSelectedNotePage()
              }
            }

            Text {
              textFormat: Text.PlainText
              color: ws.dim
              font.family: ws.fontFamily
              font.pixelSize: Style.font.caption
              text: ws.currentNote
                ? (String(ws.currentNote.category || "General")
                   + (ws.currentNote.isPinned ? " · Pinned" : "")
                   + (ws.currentNote.isPrivate ? " · Private" : ""))
                : ""
            }

            PanelSeparator { foreground: ws.fg }

            NoteBlocks {
              width: parent.width
              note: ws.currentNote
              interactive: true
            }
          }
        }
      }

      // ================================================================
      // 1B. OMAWRITE-STYLE FULLSCREEN DISTRACTION-FREE NOTE PAGE
      // ================================================================
      Item {
        anchors.fill: parent
        visible: QuibbitStore.workspaceTab === "notes" && QuibbitStore.notePageOpen

        Column {
          width: Math.min(parent.width - Style.space(32), Style.space(900))
          height: parent.height
          anchors.horizontalCenter: parent.horizontalCenter
          spacing: Style.space(10)

          // Top page controls + NoteItem metadata
          Row {
            width: parent.width
            spacing: Style.space(8)

            Button {
              text: "󰅁 Notes (Esc)"
              bordered: true
              foreground: ws.fg
              fontFamily: ws.fontFamily
              onClicked: { QuibbitStore.notePageOpen = false; ws.focusListKeys() }
            }

            Button {
              text: "Cat: " + ws.noteDraftCategory
              bordered: true
              foreground: ws.fg
              fontFamily: ws.fontFamily
              onClicked: {
                var cats = QuibbitStore.noteCategories
                var i = cats.indexOf(ws.noteDraftCategory)
                ws.noteDraftCategory = cats[(i + 1) % cats.length]
              }
            }

            // 7 mobile _kNoteColors swatches
            Row {
              spacing: Style.space(4)
              anchors.verticalCenter: parent.verticalCenter
              Repeater {
                model: QuibbitStore.noteColors
                delegate: Rectangle {
                  required property var modelData
                  width: Style.space(18)
                  height: width
                  radius: width / 2
                  color: modelData.hex
                  border.width: ws.noteDraftColor === modelData.hex ? 2 : 0
                  border.color: ws.fg
                  MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: ws.noteDraftColor = (ws.noteDraftColor === modelData.hex ? "" : modelData.hex)
                  }
                }
              }
            }

            Button {
              text: ws.noteDraftPinned ? "󰐃 Pinned" : "Pin"
              active: ws.noteDraftPinned
              bordered: true
              foreground: ws.fg
              fontFamily: ws.fontFamily
              onClicked: ws.noteDraftPinned = !ws.noteDraftPinned
            }

            Button {
              text: ws.noteDraftPrivate ? "󰌾 Private" : "Public"
              active: ws.noteDraftPrivate
              bordered: true
              foreground: ws.fg
              fontFamily: ws.fontFamily
              onClicked: ws.noteDraftPrivate = !ws.noteDraftPrivate
            }

            Button {
              text: ws.notePagePreview ? "Editor (Ctrl+E)" : "Preview (Ctrl+E)"
              active: ws.notePagePreview
              bordered: true
              foreground: ws.fg
              fontFamily: ws.fontFamily
              onClicked: ws.toggleNotePreview()
            }

            Button {
              text: "Save (Ctrl+S)"
              active: true
              bordered: true
              foreground: ws.fg
              fontFamily: ws.fontFamily
              onClicked: ws.saveNotePage()
            }
          }

          TextField {
            id: notePageTitleField
            width: parent.width
            placeholderText: "Note title…"
            foreground: ws.fg
            accent: ws.accent
            font.pixelSize: Style.font.heading
            onTextChanged: ws.noteDraftTitle = text
            onAccepted: notePageBodyField.forceActiveFocus()
            Keys.priority: Keys.BeforeItem
            Keys.onPressed: function(event) {
              if (event.key === Qt.Key_Escape) { QuibbitStore.notePageOpen = false; ws.focusListKeys(); event.accepted = true }
              else if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_S) { ws.saveNotePage(); event.accepted = true }
              else if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_E) { ws.toggleNotePreview(); event.accepted = true }
            }
          }

          // Media & Voice strip (uses Style.duration for animation!)
          Row {
            width: parent.width
            spacing: Style.space(8)
            Button {
              text: "󰋩 Image (Ctrl+Shift+I)"
              bordered: true; foreground: ws.fg; fontFamily: ws.fontFamily; fontSize: Style.font.caption
              onClicked: QuibbitStore.pickMedia("image")
            }
            Button {
              text: "󰝚 Audio (Ctrl+Shift+A)"
              bordered: true; foreground: ws.fg; fontFamily: ws.fontFamily; fontSize: Style.font.caption
              onClicked: QuibbitStore.pickMedia("audio")
            }
            Button {
              visible: QuibbitStore.recordState === "idle"
              text: "󰍬 Record Voice (Ctrl+R)"
              bordered: true; foreground: ws.fg; fontFamily: ws.fontFamily; fontSize: Style.font.caption
              onClicked: QuibbitStore.startRecording()
            }
            Row {
              visible: QuibbitStore.recordState === "recording"
              spacing: Style.space(8)
              anchors.verticalCenter: parent.verticalCenter
              Rectangle {
                width: Style.space(8); height: width; radius: width / 2
                color: ws.urgent; anchors.verticalCenter: parent.verticalCenter
                SequentialAnimation on opacity {
                  running: QuibbitStore.recordState === "recording"
                  loops: Animation.Infinite
                  NumberAnimation { to: 0.2; duration: Style.duration(600) }
                  NumberAnimation { to: 1.0; duration: Style.duration(600) }
                }
              }
              Text {
                textFormat: Text.PlainText
                text: QuibbitStore.formatRecordTime(QuibbitStore.recordElapsed)
                color: ws.fg; font.family: ws.fontFamily; font.pixelSize: Style.font.caption
                anchors.verticalCenter: parent.verticalCenter
              }
              Button { text: "✓ Send"; active: true; foreground: ws.fg; fontFamily: ws.fontFamily; onClicked: QuibbitStore.sendRecording() }
              Button { text: "✕ Cancel"; foreground: ws.urgent; fontFamily: ws.fontFamily; onClicked: QuibbitStore.cancelRecording() }
            }
          }

          // Pictures in the draft, so a pasted image is visible while writing
          Row {
            id: draftImages
            readonly property var paths: QuibbitStore.bodyBlocks({ content: ws.noteDraftBody })
              .filter(function(b) { return b.kind === "image" }).map(function(b) { return b.path })
            visible: paths.length > 0 && !ws.notePagePreview
            spacing: Style.space(8)
            Repeater {
              model: draftImages.paths
              delegate: Image {
                required property string modelData
                width: Style.space(120); height: Style.space(80)
                source: "file://" + modelData
                sourceSize.width: 320
                fillMode: Image.PreserveAspectFit
                asynchronous: true
                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: QuibbitStore.openMediaPath(parent.modelData, false) }
              }
            }
          }

          // Writing canvas or Markdown preview
          ScrollView {
            width: parent.width
            height: Math.max(200, parent.height - Style.space(135) - (draftImages.visible ? Style.space(90) : 0))
            clip: true

            TextArea {
              id: notePageBodyField
              visible: !ws.notePagePreview
              width: parent.width
              wrapMode: TextArea.Wrap
              textFormat: TextEdit.PlainText
              placeholderText: "Start writing in Markdown… (- [ ] checklist, #tag, [[Note Link]], Ctrl+V paste image)"
              placeholderTextColor: ws.dim
              color: ws.fg
              font.family: ws.fontFamily
              font.pixelSize: Style.font.body * 1.08
              selectionColor: ws.selFill
              selectedTextColor: ws.fg
              background: BorderSurface {
                color: ws.cardFill
                borderSpec: Border.controlSpec(notePageBodyField.activeFocus ? "focus" : "normal", ws.fg, ws.accent)
                radius: Style.cornerRadius
              }
              onTextChanged: ws.noteDraftBody = text
              Keys.priority: Keys.BeforeItem
              Keys.onPressed: function(event) {
                if (event.key === Qt.Key_Escape) { QuibbitStore.notePageOpen = false; ws.focusListKeys(); event.accepted = true }
                else if ((event.modifiers & Qt.ControlModifier) && (event.key === Qt.Key_S || event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) {
                  ws.saveNotePage(); event.accepted = true
                } else if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_E) {
                  ws.toggleNotePreview(); event.accepted = true
                } else if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_V) {
                  if (event.modifiers & Qt.ShiftModifier) QuibbitStore.runClipboardText()
                  else QuibbitStore.handlePaste()
                  event.accepted = true
                } else if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_R) {
                  if (event.modifiers & Qt.ShiftModifier) QuibbitStore.cancelRecording()
                  else if (QuibbitStore.recordState === "recording") QuibbitStore.sendRecording()
                  else QuibbitStore.startRecording()
                  event.accepted = true
                } else if ((event.modifiers & Qt.ControlModifier) && (event.modifiers & Qt.ShiftModifier) && event.key === Qt.Key_I) {
                  QuibbitStore.pickMedia("image"); event.accepted = true
                } else if ((event.modifiers & Qt.ControlModifier) && (event.modifiers & Qt.ShiftModifier) && event.key === Qt.Key_A) {
                  QuibbitStore.pickMedia("audio"); event.accepted = true
                }
              }
            }

            NoteBlocks {
              visible: ws.notePagePreview
              width: parent.width
              note: ws.notePagePreview ? ({ content: ws.noteDraftBody }) : null
            }
          }
        }
      }

      // ================================================================
      // 2. TASKS TAB (Screenshot 2 + Full TaskItem Creator/Editor)
      // ================================================================
      Row {
        anchors.fill: parent
        spacing: Style.space(16)
        visible: QuibbitStore.workspaceTab === "tasks"

        Column {
          width: ws.taskEditorOpen ? parent.width * 0.52 : parent.width
          height: parent.height
          spacing: Style.space(8)

          Row {
            width: parent.width
            spacing: Style.space(6)
            Repeater {
              model: [
                { k: "all", l: "All" },
                { k: "today", l: "Today" },
                { k: "upcoming", l: "Upcoming" },
                { k: "overdue", l: "Overdue" },
                { k: "done", l: "Done" }
              ]
              delegate: Button {
                required property var modelData
                text: modelData.l
                active: QuibbitStore.taskFilter === modelData.k
                bordered: true
                foreground: ws.fg
                fontFamily: ws.fontFamily
                horizontalPadding: Style.spacing.sm
                onClicked: { QuibbitStore.taskFilter = modelData.k; ws.taskIndex = 0; QuibbitStore.refreshTasks() }
              }
            }
          }

          Row {
            width: parent.width
            spacing: Style.space(8)
            TextField {
              id: quickAddField
              width: Math.max(160, parent.width - Style.space(140) - parent.spacing)
              placeholderText: "Quick add (t): kal 6pm Ali ko call p1"
              foreground: ws.fg
              accent: ws.accent
              onAccepted: {
                if (text.trim() !== "") {
                  QuibbitStore.addTask({ title: text.trim(), priority: 4 })
                  text = ""
                }
              }
              Keys.priority: Keys.BeforeItem
              Keys.onPressed: function(event) {
                if (event.key === Qt.Key_Escape) { text = ""; ws.focusListKeys(); event.accepted = true }
              }
            }
            Button {
              text: "Full Task (n)"
              bordered: true
              foreground: ws.fg
              fontFamily: ws.fontFamily
              onClicked: ws.openTaskEditor(null)
            }
          }

          ListView {
            id: tasksListView
            width: parent.width
            height: Math.max(120, parent.height - Style.space(86))
            clip: true
            spacing: Style.space(4)
            model: QuibbitStore.tasks
            currentIndex: ws.taskIndex

            delegate: BorderSurface {
              required property var modelData
              required property int index
              readonly property bool done: modelData.completed === true || modelData.done === true
              width: tasksListView.width
              height: tRowCol.implicitHeight + Style.space(14)
              radius: Style.cornerRadius
              color: ws.taskIndex === index ? ws.selFill : "transparent"
              borderSpec: Border.controlSpec(ws.taskIndex === index ? "selected" : "normal", ws.fg, ws.accent)

              Row {
                id: tRowCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.leftMargin: Style.space(10)
                anchors.rightMargin: Style.space(10)
                anchors.verticalCenter: parent.verticalCenter
                spacing: Style.space(10)

                Text {
                  textFormat: Text.PlainText
                  text: done ? "✓" : "○"
                  color: done ? ws.dim : ws.accent
                  font.family: ws.fontFamily
                  font.pixelSize: Style.font.title
                  anchors.verticalCenter: parent.verticalCenter
                  MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: QuibbitStore.toggleTask(modelData)
                  }
                }

                Rectangle {
                  width: Style.space(8); height: width; radius: width / 2
                  color: QuibbitStore.priorityColor(modelData.priority, ws.dim, ws.urgent)
                  anchors.verticalCenter: parent.verticalCenter
                }

                Column {
                  width: Math.max(100, parent.width - Style.space(220) - (taskThumb.visible ? Style.space(46) : 0))
                  spacing: Style.space(2)
                  Text {
                    textFormat: Text.PlainText
                    width: parent.width
                    text: String(modelData.title || "")
                    color: done ? ws.dim : ws.fg
                    font.family: ws.fontFamily
                    font.pixelSize: Style.font.body
                    font.strikeout: done
                    elide: Text.ElideRight
                  }
                  Text {
                    textFormat: Text.PlainText
                    visible: text !== ""
                    color: ws.dim
                    font.family: ws.fontFamily
                    font.pixelSize: Style.font.caption
                    elide: Text.ElideRight
                    text: {
                      var parts = [QuibbitStore.sourceTag("task", modelData)]
                      var cats = QuibbitStore.asList(modelData.categories)
                      if (cats.length > 0) parts.push(cats.join(", "))
                      if (modelData.repeat) parts.push("↻ " + modelData.repeat)
                      if (modelData.linkedGoalTitle) parts.push("◎ " + modelData.linkedGoalTitle)
                      if (modelData.contactName) parts.push("☎ " + modelData.contactName + (modelData.contactVia ? " (" + modelData.contactVia + ")" : ""))
                      return parts.join(" · ")
                    }
                  }
                }

                Image {
                  id: taskThumb
                  visible: QuibbitStore.asList(modelData.imagePaths).length > 0
                  width: Style.space(36); height: Style.space(28)
                  source: visible ? "file://" + QuibbitStore.asList(modelData.imagePaths)[0] : ""
                  sourceSize.width: 96
                  fillMode: Image.PreserveAspectCrop
                  asynchronous: true
                  anchors.verticalCenter: parent.verticalCenter
                }

                Text {
                  textFormat: Text.PlainText
                  width: Style.space(140)
                  horizontalAlignment: Text.AlignRight
                  anchors.verticalCenter: parent.verticalCenter
                  text: QuibbitStore.dueLabel(modelData.reminderAt)
                  color: QuibbitStore.isOverdue(modelData.reminderAt) && !done ? ws.urgent : ws.dim
                  font.family: ws.fontFamily
                  font.pixelSize: Style.font.caption
                  elide: Text.ElideRight
                }
              }

              MouseArea {
                anchors.fill: parent
                z: -1
                hoverEnabled: true
                onPositionChanged: function(mouse) { if (QuibbitStore.pointerMoved(this, mouse)) ws.taskIndex = index }
                onClicked: { ws.taskIndex = index; ws.openTaskEditor(modelData) }
              }
            }
          }
        }

        // Full TaskItem Editor pane
        BorderSurface {
          visible: ws.taskEditorOpen
          width: parent.width * 0.46
          height: parent.height
          radius: Style.cornerRadius
          color: ws.cardFill
          borderSpec: Border.controlSpec("normal", ws.fg, ws.accent)

          Flickable {
            anchors.fill: parent
            anchors.margins: Style.space(14)
            clip: true
            contentWidth: width
            contentHeight: tFormCol.implicitHeight + Style.space(20)

            Column {
              id: tFormCol
              width: parent.width
              spacing: Style.space(8)

              Row {
                width: parent.width
                spacing: Style.space(8)
                Text {
                  textFormat: Text.PlainText
                  width: Math.max(0, parent.width - Style.space(180))
                  text: ws.editingTaskId === "" ? "NEW TASK" : "EDIT TASK"
                  color: ws.accent; font.family: ws.fontFamily; font.pixelSize: Style.font.heading; font.bold: true
                  anchors.verticalCenter: parent.verticalCenter
                }
                Button { text: "Save"; active: true; bordered: true; foreground: ws.fg; fontFamily: ws.fontFamily; onClicked: ws.saveTaskEditor() }
                Button { text: "Esc"; bordered: true; foreground: ws.fg; fontFamily: ws.fontFamily; onClicked: { ws.taskEditorOpen = false; ws.focusListKeys() } }
              }

              TextField { id: tdTitleField; Keys.priority: Keys.BeforeItem; Keys.onPressed: function(event) { ws.taskPasteKey(event, tdTitleField) }; width: parent.width; placeholderText: "Task title"; foreground: ws.fg; accent: ws.accent; onTextChanged: ws.tdTitle = text }
              TextField { id: tdDescField; Keys.priority: Keys.BeforeItem; Keys.onPressed: function(event) { ws.taskPasteKey(event, tdDescField) }; width: parent.width; placeholderText: "Description / notes"; foreground: ws.fg; accent: ws.accent; onTextChanged: ws.tdDesc = text }
              // Pictures (TaskItem.imagePaths)
              Flow {
                width: parent.width
                spacing: Style.space(8)
                Button {
                  text: QuibbitStore.mediaBusy ? "Adding…" : "󰋩 Add image (Ctrl+Shift+I) · or paste with Ctrl+V"
                  bordered: true; foreground: ws.fg; fontFamily: ws.fontFamily; fontSize: Style.font.caption
                  onClicked: QuibbitStore.pickMedia("image")
                }
                Repeater {
                  model: ws.tdImages
                  delegate: Column {
                    required property string modelData
                    required property int index
                    spacing: Style.space(2)
                    Image {
                      width: Style.space(120); height: Style.space(80)
                      source: "file://" + modelData
                      sourceSize.width: 320
                      fillMode: Image.PreserveAspectFit
                      asynchronous: true
                      MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: QuibbitStore.openMediaPath(modelData, false) }
                    }
                    Button {
                      text: "Remove"
                      bordered: true; foreground: ws.fg; fontFamily: ws.fontFamily; fontSize: Style.font.caption
                      onClicked: { var next = ws.tdImages.slice(); next.splice(index, 1); ws.tdImages = next }
                    }
                  }
                }
              }
              Text {
                textFormat: Text.PlainText
                visible: QuibbitStore.mediaError !== ""
                text: QuibbitStore.mediaError
                color: ws.urgent; font.family: ws.fontFamily; font.pixelSize: Style.font.caption
              }
              TextField { id: tdCatsField; Keys.priority: Keys.BeforeItem; Keys.onPressed: function(event) { ws.taskPasteKey(event, tdCatsField) }; width: parent.width; placeholderText: "Categories (comma-separated, e.g. Main tasks, Work)"; foreground: ws.fg; accent: ws.accent; onTextChanged: ws.tdCats = text }

              // Priority 1..4 (matching TaskItem)
              Row {
                spacing: Style.space(6)
                Repeater {
                  model: [
                    { p: 1, l: "P1 Urgent" },
                    { p: 2, l: "P2 High" },
                    { p: 3, l: "P3 Med" },
                    { p: 4, l: "P4 Normal" }
                  ]
                  delegate: Button {
                    required property var modelData
                    text: modelData.l
                    active: ws.tdPriority === modelData.p
                    bordered: true
                    foreground: QuibbitStore.priorityColor(modelData.p, ws.fg, ws.urgent)
                    fontFamily: ws.fontFamily
                    fontSize: Style.font.caption
                    onClicked: ws.tdPriority = modelData.p
                  }
                }
              }

              TextField { id: tdRemField; Keys.priority: Keys.BeforeItem; Keys.onPressed: function(event) { ws.taskPasteKey(event, tdRemField) }; width: parent.width; placeholderText: "Remind me: 6pm, tomorrow 9am, kal 6 baje, in 2h"; foreground: ws.fg; accent: ws.accent; onTextChanged: { ws.tdReminder = text; QuibbitStore.previewReminder(text) } }
              Row {
                spacing: Style.space(4)
                Repeater {
                  model: [
                    { label: "In 1 hour", value: "in 1h" },
                    { label: "6 PM", value: "6pm" },
                    { label: "Tomorrow 9 AM", value: "tomorrow 9am" },
                    { label: "Next week", value: "next week" },
                    { label: "No reminder", value: "" }
                  ]
                  delegate: Button {
                    required property var modelData
                    text: modelData.label
                    active: tdRemField.text === modelData.value
                    bordered: true
                    foreground: ws.fg
                    fontFamily: ws.fontFamily
                    fontSize: Style.font.caption
                    horizontalPadding: Style.spacing.xs
                    onClicked: tdRemField.text = modelData.value
                  }
                }
              }
              Text {
                textFormat: Text.PlainText
                visible: tdRemField.text.trim() !== ""
                color: QuibbitStore.reminderUsable(tdRemField.text) && !QuibbitStore.reminderPreview.past ? ws.dim : ws.urgent
                font.family: ws.fontFamily
                font.pixelSize: Style.font.caption
                text: ws.reminderHint(tdRemField.text)
              }

              // Repeat kind (TaskRepeat.kinds)
              Row {
                spacing: Style.space(4)
                Repeater {
                  model: QuibbitStore.repeatKinds
                  delegate: Button {
                    required property string modelData
                    text: modelData === "" ? "No repeat" : modelData
                    active: ws.tdRepeat === modelData
                    bordered: true
                    foreground: ws.fg
                    fontFamily: ws.fontFamily
                    fontSize: Style.font.caption
                    horizontalPadding: Style.spacing.xs
                    onClicked: ws.tdRepeat = modelData
                  }
                }
              }

              Row {
                visible: ws.tdRepeat !== ""
                width: parent.width
                spacing: Style.space(8)
                Button { text: "Every " + ws.tdRepeatInterval + " (-)"; bordered: true; foreground: ws.fg; fontFamily: ws.fontFamily; onClicked: ws.tdRepeatInterval = Math.max(1, ws.tdRepeatInterval - 1) }
                Button { text: "(+)"; bordered: true; foreground: ws.fg; fontFamily: ws.fontFamily; onClicked: ws.tdRepeatInterval = Math.min(365, ws.tdRepeatInterval + 1) }
                TextField { id: tdRepUntilField; Keys.priority: Keys.BeforeItem; Keys.onPressed: function(event) { ws.taskPasteKey(event, tdRepUntilField) }; width: Math.max(120, parent.width - Style.space(180)); placeholderText: "Until YYYY-MM-DD"; foreground: ws.fg; accent: ws.accent; onTextChanged: ws.tdRepeatUntil = text }
              }

              // Linked Goal selector
              Row {
                width: parent.width
                spacing: Style.space(6)
                Button {
                  text: {
                    if (!ws.tdGoalId) return "Goal: None (click to cycle)"
                    for (var i = 0; i < QuibbitStore.goals.length; i++) {
                      if (QuibbitStore.goals[i].id === ws.tdGoalId) return "Goal: " + QuibbitStore.goals[i].title
                    }
                    return "Goal: Linked"
                  }
                  bordered: true
                  foreground: ws.fg
                  fontFamily: ws.fontFamily
                  onClicked: {
                    var gs = QuibbitStore.goals
                    if (gs.length === 0) { ws.tdGoalId = ""; return }
                    if (ws.tdGoalId === "") { ws.tdGoalId = gs[0].id; return }
                    for (var i = 0; i < gs.length; i++) {
                      if (gs[i].id === ws.tdGoalId) {
                        ws.tdGoalId = (i + 1 < gs.length) ? gs[i + 1].id : ""
                        return
                      }
                    }
                    ws.tdGoalId = ""
                  }
                }
              }

              // Contact tagging (call / sms / whatsapp)
              Row {
                width: parent.width
                spacing: Style.space(6)
                TextField { id: tdCNameField; Keys.priority: Keys.BeforeItem; Keys.onPressed: function(event) { ws.taskPasteKey(event, tdCNameField) }; width: parent.width * 0.48; placeholderText: "Contact name"; foreground: ws.fg; accent: ws.accent; onTextChanged: ws.tdContactName = text }
                TextField { id: tdCPhoneField; Keys.priority: Keys.BeforeItem; Keys.onPressed: function(event) { ws.taskPasteKey(event, tdCPhoneField) }; width: parent.width * 0.48; placeholderText: "Phone"; foreground: ws.fg; accent: ws.accent; onTextChanged: ws.tdContactPhone = text }
              }
              Row {
                spacing: Style.space(6)
                Repeater {
                  model: [
                    { v: "", l: "Call" },
                    { v: "sms", l: "SMS" },
                    { v: "whatsapp", l: "WhatsApp" }
                  ]
                  delegate: Button {
                    required property var modelData
                    text: modelData.l
                    active: ws.tdContactVia === modelData.v
                    bordered: true
                    foreground: ws.fg
                    fontFamily: ws.fontFamily
                    fontSize: Style.font.caption
                    onClicked: ws.tdContactVia = modelData.v
                  }
                }
              }
            }
          }
        }
      }

      // ================================================================
      // 3. HABITS TAB (Screenshot 3 Heatmap + Last 7 Days + Full Editor)
      // ================================================================
      Row {
        anchors.fill: parent
        spacing: Style.space(18)
        visible: QuibbitStore.workspaceTab === "habits"

        // Left pane: Screenshot 3 GitHub-style Heatmap + LAST 7 DAYS
        BorderSurface {
          width: Math.max(320, parent.width * 0.44)
          height: parent.height
          radius: Style.cornerRadius
          color: ws.cardFill
          borderSpec: Border.controlSpec("normal", ws.fg, ws.accent)

          Column {
            anchors.fill: parent
            anchors.margins: Style.space(16)
            spacing: Style.space(12)

            Row {
              width: parent.width
              Text {
                textFormat: Text.PlainText
                width: parent.width * 0.6
                text: strings.t("habits.title")
                color: ws.fg; font.family: ws.fontFamily; font.pixelSize: Style.font.heading; font.bold: true
              }
              Text {
                textFormat: Text.PlainText
                width: parent.width * 0.4
                horizontalAlignment: Text.AlignRight
                color: ws.dim; font.family: ws.fontFamily; font.pixelSize: Style.font.caption
                text: "Total " + (QuibbitStore.heatmap.totalChecks || 0) + " checks"
              }
            }

            // 7 rows (Mon..Sun) x 13 weeks heatmap grid
            Row {
              anchors.horizontalCenter: parent.horizontalCenter
              spacing: Style.space(8)

              Column {
                spacing: Style.space(4)
                Repeater {
                  model: ["Mon", "", "Wed", "", "Fri", "", ""]
                  delegate: Text {
                    required property string modelData
                    height: Style.space(16)
                    verticalAlignment: Text.AlignVCenter
                    textFormat: Text.PlainText
                    text: modelData
                    color: ws.dim
                    font.family: ws.fontFamily
                    font.pixelSize: Style.font.caption * 0.85
                  }
                }
              }

              Grid {
                columns: 13
                rows: 7
                flow: Grid.TopToBottom
                columnSpacing: Style.space(4)
                rowSpacing: Style.space(4)

                Repeater {
                  model: QuibbitStore.heatmap.cells || []
                  delegate: Rectangle {
                    required property var modelData
                    width: Style.space(16)
                    height: Style.space(16)
                    radius: Style.space(3)
                    color: {
                      var lv = Number(modelData.level || 0)
                      if (lv === 0) return Qt.rgba(1, 1, 1, 0.06)
                      if (lv === 1) return Qt.rgba(ws.accent.r, ws.accent.g, ws.accent.b, 0.28)
                      if (lv === 2) return Qt.rgba(ws.accent.r, ws.accent.g, ws.accent.b, 0.50)
                      if (lv === 3) return Qt.rgba(ws.accent.r, ws.accent.g, ws.accent.b, 0.75)
                      return ws.accent
                    }
                    border.width: modelData.isToday ? 2 : 0
                    border.color: ws.fg
                  }
                }
              }
            }

            Row {
              width: parent.width
              spacing: Style.space(6)
              Text { textFormat: Text.PlainText; text: strings.t("habits.less"); color: ws.dim; font.family: ws.fontFamily; font.pixelSize: Style.font.caption }
              Repeater {
                model: [0.06, 0.28, 0.50, 0.75, 1.0]
                delegate: Rectangle {
                  required property real modelData
                  width: Style.space(12); height: width; radius: Style.space(2)
                  color: modelData < 0.1 ? Qt.rgba(1,1,1,0.06) : Qt.rgba(ws.accent.r, ws.accent.g, ws.accent.b, modelData)
                  anchors.verticalCenter: parent.verticalCenter
                }
              }
              Text { textFormat: Text.PlainText; text: strings.t("habits.more"); color: ws.dim; font.family: ws.fontFamily; font.pixelSize: Style.font.caption }
            }

            PanelSeparator { foreground: ws.fg }

            Text {
              textFormat: Text.PlainText
              text: strings.t("habits.last7")
              color: ws.dim
              font.family: ws.fontFamily
              font.pixelSize: Style.font.caption
              font.bold: true
            }

            Column {
              width: parent.width
              spacing: Style.space(4)
              Repeater {
                model: QuibbitStore.heatmap.last7Days || []
                delegate: BorderSurface {
                  required property var modelData
                  width: parent.width
                  height: Style.space(32)
                  radius: Style.cornerRadius
                  color: modelData.isToday ? ws.selFill : "transparent"
                  borderSpec: Border.controlSpec(modelData.isToday ? "selected" : "normal", ws.fg, ws.accent)

                  Row {
                    anchors.fill: parent
                    anchors.leftMargin: Style.space(10)
                    anchors.rightMargin: Style.space(10)
                    spacing: Style.space(8)

                    Text {
                      textFormat: Text.PlainText
                      anchors.verticalCenter: parent.verticalCenter
                      text: (modelData.count || 0) > 0 ? "●" : "○"
                      color: (modelData.count || 0) > 0 ? ws.accent : ws.dim
                      font.family: ws.fontFamily
                      font.pixelSize: Style.font.body
                    }
                    Text {
                      textFormat: Text.PlainText
                      anchors.verticalCenter: parent.verticalCenter
                      width: Math.max(80, parent.width - Style.space(180))
                      text: (modelData.isToday ? "> " : "") + String(modelData.label || "")
                      color: ws.fg
                      font.family: ws.fontFamily
                      font.pixelSize: Style.font.body
                    }
                    Text {
                      textFormat: Text.PlainText
                      anchors.verticalCenter: parent.verticalCenter
                      width: Style.space(140)
                      horizontalAlignment: Text.AlignRight
                      color: (modelData.count || 0) > 0 ? ws.fg : ws.dim
                      font.family: ws.fontFamily
                      font.pixelSize: Style.font.caption
                      text: (modelData.isToday ? "TODAY · " : "") + ((modelData.count || 0) > 0
                        ? (modelData.count + " done · " + modelData.points + " pts")
                        : strings.t("habits.noActivity"))
                    }
                  }
                }
              }
            }
          }
        }

        // Right pane: Today's Habits + Editor
        Item {
          width: Math.max(300, parent.width - Math.max(320, parent.width * 0.44) - Style.space(18))
          height: parent.height

          Column {
            anchors.fill: parent
            spacing: Style.space(8)
            visible: !ws.habitEditorOpen

            // Reason prompt inline
            Row {
              width: parent.width
              spacing: Style.space(8)
              visible: ws.habitReasonPrompt
              TextField {
                id: habitReasonField
                width: Math.max(160, parent.width - Style.space(160))
                placeholderText: "Completion reflection / reason…"
                foreground: ws.fg; accent: ws.accent
                Keys.priority: Keys.BeforeItem
                Keys.onPressed: function(event) {
                  if (event.key === Qt.Key_Escape) { ws.habitReasonPrompt = false; ws.focusListKeys(); event.accepted = true }
                  else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                    // Handled here so the same Enter does not also open the habit editor.
                    if (ws.currentHabit) QuibbitStore.checkHabit(ws.currentHabit.id, habitReasonField.text)
                    ws.habitReasonPrompt = false; ws.focusListKeys(); event.accepted = true
                  }
                }
              }
              Button {
                text: "Save"
                active: true; bordered: true; foreground: ws.fg; fontFamily: ws.fontFamily
                onClicked: {
                  if (ws.currentHabit) QuibbitStore.checkHabit(ws.currentHabit.id, habitReasonField.text)
                  ws.habitReasonPrompt = false
                  ws.focusListKeys()
                }
              }
            }

            ListView {
              id: habitsListView
              width: parent.width
              height: Math.max(150, parent.height - (ws.habitReasonPrompt ? Style.space(44) : 0))
              clip: true
              spacing: Style.space(6)
              model: ws.filteredHabits
              currentIndex: ws.habitIndex

              delegate: BorderSurface {
                id: habitCard
                required property var modelData
                required property int index
                width: habitsListView.width
                height: hCol.implicitHeight + Style.space(16)
                radius: Style.cornerRadius
                color: ws.habitIndex === index ? ws.selFill : ws.cardFill
                borderSpec: Border.controlSpec(ws.habitIndex === index ? "selected" : "normal", ws.fg, ws.accent)

                Column {
                  id: hCol
                  anchors.left: parent.left; anchors.right: parent.right
                  anchors.leftMargin: Style.space(12); anchors.rightMargin: Style.space(12)
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: Style.space(6)

                  Row {
                    width: parent.width
                    spacing: Style.space(10)

                    Text {
                      textFormat: Text.PlainText
                      text: modelData.checkedToday ? "✓" : (modelData.pausedToday ? "⏸" : "○")
                      color: modelData.checkedToday ? "#10b981" : ws.accent
                      font.family: ws.fontFamily; font.pixelSize: Style.font.title
                      MouseArea {
                        anchors.fill: parent; anchors.margins: -Style.space(8); cursorShape: Qt.PointingHandCursor
                        onClicked: { ws.habitIndex = habitCard.index; ws.activateHabit(habitCard.modelData) }
                      }
                    }

                    Column {
                      width: Math.max(120, parent.width - Style.space(190))
                      Text {
                        textFormat: Text.PlainText
                        width: parent.width
                        text: String(modelData.name || "")
                        color: ws.fg; font.family: ws.fontFamily; font.pixelSize: Style.font.body; font.bold: true
                        elide: Text.ElideRight
                      }
                      Text {
                        textFormat: Text.PlainText
                        color: ws.dim; font.family: ws.fontFamily; font.pixelSize: Style.font.caption
                        text: QuibbitStore.sourceTag("habit", modelData)
                          + " · " + (modelData.frequencyType || "daily")
                          + " · " + (modelData.score || 1) + " pts"
                          + (modelData.habitType === "focus" ? (" · Focus " + (modelData.focusTargetMinutes || 30) + "m") : "")
                          + (modelData.pausedToday ? " · PAUSED" : "")
                          + ((modelData.stepsNeeded || 0) > 0 ? (" · " + modelData.stepsDone + "/" + modelData.stepsNeeded + " steps") : "")
                      }
                    }

                    Text {
                      textFormat: Text.PlainText
                      width: Style.space(70)
                      horizontalAlignment: Text.AlignRight
                      text: "🔥 " + (modelData.streak || 0)
                      color: (modelData.streak || 0) > 0 ? "#f59e0b" : ws.dim
                      font.family: ws.fontFamily; font.pixelSize: Style.font.body
                    }

                    Button {
                      visible: modelData.habitType === "focus"
                      text: ws.activeFocusHabitId === Number(modelData.id)
                        ? ("Stop " + QuibbitStore.formatRecordTime(ws.activeFocusSeconds))
                        : "Focus (f)"
                      active: ws.activeFocusHabitId === Number(modelData.id)
                      bordered: true; foreground: ws.fg; fontFamily: ws.fontFamily; fontSize: Style.font.caption
                      onClicked: {
                        if (ws.activeFocusHabitId === Number(modelData.id)) {
                          QuibbitStore.logHabitFocus(ws.activeFocusHabitId, Number(modelData.focusSecondsToday || 0) + ws.activeFocusSeconds)
                          ws.activeFocusHabitId = -1; ws.activeFocusSeconds = 0
                        } else {
                          ws.activeFocusHabitId = Number(modelData.id); ws.activeFocusSeconds = 0
                        }
                      }
                    }
                  }

                  // Sub-tasks, or the tasks linked to this habit
                  StepChips {
                    width: parent.width
                    steps: QuibbitStore.stepsOf("habit", habitCard.modelData)
                    cursor: ws.habitIndex === habitCard.index ? ws.stepIndex : -1
                    onPicked: function(i) { ws.habitIndex = habitCard.index; QuibbitStore.toggleStep(steps[i]) }
                  }
                }

                MouseArea {
                  anchors.fill: parent
                  z: -1
                  hoverEnabled: true
                  onPositionChanged: function(mouse) { if (QuibbitStore.pointerMoved(this, mouse)) ws.habitIndex = index }
                  onClicked: { ws.habitIndex = index; ws.openHabitEditor(modelData) }
                }
              }
            }
          }

          // Full HabitDefinition Editor
          BorderSurface {
            visible: ws.habitEditorOpen
            anchors.fill: parent
            radius: Style.cornerRadius
            color: ws.cardFill
            borderSpec: Border.controlSpec("normal", ws.fg, ws.accent)

            Flickable {
              anchors.fill: parent
              anchors.margins: Style.space(16)
              clip: true
              contentWidth: width
              contentHeight: hFormCol.implicitHeight + Style.space(20)

              Column {
                id: hFormCol
                width: parent.width
                spacing: Style.space(10)

                Row {
                  width: parent.width
                  spacing: Style.space(8)
                  Text {
                    textFormat: Text.PlainText
                    width: Math.max(0, parent.width - Style.space(180))
                    text: ws.editingHabitId === "" ? "NEW HABIT" : "EDIT HABIT"
                    color: ws.accent; font.family: ws.fontFamily; font.pixelSize: Style.font.heading; font.bold: true
                  }
                  Button { text: "Save"; active: true; bordered: true; foreground: ws.fg; fontFamily: ws.fontFamily; onClicked: ws.saveHabitEditor() }
                  Button { text: "Esc"; bordered: true; foreground: ws.fg; fontFamily: ws.fontFamily; onClicked: { ws.habitEditorOpen = false; ws.focusListKeys() } }
                }

                TextField { id: hdNameField; width: parent.width; placeholderText: "Habit name"; foreground: ws.fg; accent: ws.accent }

                Row {
                  spacing: Style.space(8)
                  Text { textFormat: Text.PlainText; text: "Score: " + ws.hdScore; color: ws.fg; font.family: ws.fontFamily; anchors.verticalCenter: parent.verticalCenter }
                  Button { text: "-"; bordered: true; foreground: ws.fg; fontFamily: ws.fontFamily; onClicked: ws.hdScore = Math.max(1, ws.hdScore - 1) }
                  Button { text: "+"; bordered: true; foreground: ws.fg; fontFamily: ws.fontFamily; onClicked: ws.hdScore = Math.min(20, ws.hdScore + 1) }
                }

                // Frequency
                Row {
                  spacing: Style.space(6)
                  Repeater {
                    model: ["daily", "weekly", "monthly", "quarterly", "yearly"]
                    delegate: Button {
                      required property string modelData
                      text: modelData
                      active: ws.hdFreq === modelData
                      bordered: true; foreground: ws.fg; fontFamily: ws.fontFamily; fontSize: Style.font.caption
                      onClicked: ws.hdFreq = modelData
                    }
                  }
                }

                // Allowed weekdays (1=Mon..7=Sun)
                Row {
                  spacing: Style.space(4)
                  visible: ws.hdFreq === "daily"
                  Repeater {
                    model: [
                      { d: 1, l: "Mon" }, { d: 2, l: "Tue" }, { d: 3, l: "Wed" },
                      { d: 4, l: "Thu" }, { d: 5, l: "Fri" }, { d: 6, l: "Sat" }, { d: 7, l: "Sun" }
                    ]
                    delegate: Button {
                      required property var modelData
                      text: modelData.l
                      active: ws.hdWeekdays.indexOf(modelData.d) !== -1
                      bordered: true; foreground: ws.fg; fontFamily: ws.fontFamily; fontSize: Style.font.caption
                      onClicked: {
                        var arr = ws.hdWeekdays.slice()
                        var idx = arr.indexOf(modelData.d)
                        if (idx === -1) arr.push(modelData.d)
                        else if (arr.length > 1) arr.splice(idx, 1)
                        arr.sort()
                        ws.hdWeekdays = arr
                      }
                    }
                  }
                }

                TextField { id: hdMonthField; width: parent.width; placeholderText: "Allowed month days (optional, e.g. 1,15,30)"; foreground: ws.fg; accent: ws.accent }
                TextField { id: hdRemField; width: parent.width; placeholderText: "Daily reminder time (optional): 7am, 6:30pm"; foreground: ws.fg; accent: ws.accent; onTextChanged: QuibbitStore.previewReminder(text) }
                Row {
                  spacing: Style.space(4)
                  Repeater {
                    model: [
                      { label: "7 AM", value: "7am" },
                      { label: "1 PM", value: "1pm" },
                      { label: "6 PM", value: "6pm" },
                      { label: "9 PM", value: "9pm" },
                      { label: "No reminder", value: "" }
                    ]
                    delegate: Button {
                      required property var modelData
                      text: modelData.label
                      active: hdRemField.text === modelData.value
                      bordered: true
                      foreground: ws.fg
                      fontFamily: ws.fontFamily
                      fontSize: Style.font.caption
                      horizontalPadding: Style.spacing.xs
                      onClicked: hdRemField.text = modelData.value
                    }
                  }
                }
                Text {
                  textFormat: Text.PlainText
                  visible: hdRemField.text.trim() !== ""
                  color: QuibbitStore.reminderUsable(hdRemField.text) && !QuibbitStore.reminderPreview.past ? ws.dim : ws.urgent
                  font.family: ws.fontFamily
                  font.pixelSize: Style.font.caption
                  text: ws.reminderHint(hdRemField.text)
                }

                // Standard vs Focus
                Row {
                  spacing: Style.space(8)
                  Button { text: "Standard"; active: ws.hdType === "standard"; bordered: true; foreground: ws.fg; fontFamily: ws.fontFamily; onClicked: ws.hdType = "standard" }
                  Button { text: "Focus Timer"; active: ws.hdType === "focus"; bordered: true; foreground: ws.fg; fontFamily: ws.fontFamily; onClicked: ws.hdType = "focus" }
                  Button { visible: ws.hdType === "focus"; text: ws.hdFocusMin + " min (-5)"; bordered: true; foreground: ws.fg; fontFamily: ws.fontFamily; onClicked: ws.hdFocusMin = Math.max(5, ws.hdFocusMin - 5) }
                  Button { visible: ws.hdType === "focus"; text: "+5"; bordered: true; foreground: ws.fg; fontFamily: ws.fontFamily; onClicked: ws.hdFocusMin = Math.min(240, ws.hdFocusMin + 5) }
                }

                TextField { id: hdSubsField; width: parent.width; placeholderText: "Sub-tasks, time adds a reminder: Fajr 5:30am, Dhuhr 1pm"; foreground: ws.fg; accent: ws.accent }
                Text { textFormat: Text.PlainText; visible: QuibbitStore.openTasks.length > 0; text: "Linked tasks (finish them to complete this habit):"; color: ws.dim; font.family: ws.fontFamily; font.pixelSize: Style.font.caption }
                Flow {
                  width: parent.width
                  spacing: Style.space(6)
                  Repeater {
                    model: {
      var seen = {}
      var list = QuibbitStore.openTasks.map(function(t) { seen[t.id] = true; return t })
      if (ws.editingHabitId !== "" && ws.currentHabit && String(ws.currentHabit.id) === ws.editingHabitId)
        QuibbitStore.asList(ws.currentHabit.linkedTasksToday).forEach(function(t) { if (!seen[t.id]) list.push(t) })
      return list
    }
                    delegate: Button {
                      required property var modelData
                      readonly property bool linked: ws.hdLinkedTasks.indexOf(modelData.id) !== -1
                      text: (linked ? "✓ " : "+ ") + modelData.title
                      active: linked
                      bordered: true; foreground: ws.fg; fontFamily: ws.fontFamily; fontSize: Style.font.caption
                      onClicked: {
                        var next = ws.hdLinkedTasks.slice()
                        var at = next.indexOf(modelData.id)
                        if (at === -1) next.push(modelData.id)
                        else next.splice(at, 1)
                        ws.hdLinkedTasks = next
                      }
                    }
                  }
                }
              }
            }
          }
        }
      }

      // ================================================================
      // 4. GOALS TAB (Full GoalItem Model & Editor)
      // ================================================================
      Row {
        anchors.fill: parent
        spacing: Style.space(16)
        visible: QuibbitStore.workspaceTab === "goals"

        Column {
          width: ws.goalEditorOpen ? parent.width * 0.52 : parent.width
          height: parent.height
          spacing: Style.space(8)

          Row {
            spacing: Style.space(6)
            Repeater {
              model: ["all", "active", "completed", "overdue"]
              delegate: Button {
                required property string modelData
                text: modelData.charAt(0).toUpperCase() + modelData.slice(1)
                active: QuibbitStore.goalFilter === modelData
                bordered: true; foreground: ws.fg; fontFamily: ws.fontFamily
                onClicked: { QuibbitStore.goalFilter = modelData; ws.goalIndex = 0; QuibbitStore.refreshGoals() }
              }
            }
          }

          ListView {
            id: goalsListView
            width: parent.width
            height: Math.max(140, parent.height - Style.space(42))
            clip: true
            spacing: Style.space(8)
            model: ws.filteredGoals
            currentIndex: ws.goalIndex

            delegate: BorderSurface {
              id: goalCard
              required property var modelData
              required property int index
              readonly property real prog: Number(modelData.effectiveProgress !== undefined ? modelData.effectiveProgress : (modelData.progress || 0))
              width: goalsListView.width
              height: gCol.implicitHeight + Style.space(18)
              radius: Style.cornerRadius
              color: ws.goalIndex === index ? ws.selFill : ws.cardFill
              borderSpec: Border.controlSpec(ws.goalIndex === index ? "selected" : "normal", ws.fg, ws.accent)

              Rectangle {
                visible: String(modelData.color || "") !== ""
                anchors.left: parent.left; anchors.top: parent.top; anchors.bottom: parent.bottom
                width: Style.space(4)
                color: String(modelData.color || ws.accent)
              }

              Column {
                id: gCol
                anchors.left: parent.left; anchors.right: parent.right
                anchors.leftMargin: Style.space(14); anchors.rightMargin: Style.space(14)
                anchors.verticalCenter: parent.verticalCenter
                spacing: Style.space(6)

                Row {
                  width: parent.width
                  Text {
                    textFormat: Text.PlainText
                    width: parent.width * 0.72
                    text: String(modelData.title || "")
                    color: ws.fg; font.family: ws.fontFamily; font.pixelSize: Style.font.body; font.bold: true
                    elide: Text.ElideRight
                  }
                  Text {
                    textFormat: Text.PlainText
                    width: parent.width * 0.28
                    horizontalAlignment: Text.AlignRight
                    text: Math.round(prog * 100) + "% · " + String(modelData.effectiveStatus || modelData.status || "active")
                    color: (modelData.effectiveStatus === "overdue") ? ws.urgent : ws.accent
                    font.family: ws.fontFamily; font.pixelSize: Style.font.caption
                  }
                }

                // Progress bar
                Rectangle {
                  width: parent.width
                  height: Style.space(6)
                  radius: height / 2
                  color: Qt.rgba(1, 1, 1, 0.1)
                  Rectangle {
                    width: parent.width * Math.max(0, Math.min(1, prog))
                    height: parent.height
                    radius: height / 2
                    color: String(modelData.color || "") !== "" ? String(modelData.color) : ws.accent
                  }
                }

                Text {
                  textFormat: Text.PlainText
                  color: ws.dim; font.family: ws.fontFamily; font.pixelSize: Style.font.caption
                  text: QuibbitStore.sourceTag("goal", modelData) + " · " + String(modelData.category || "Personal")
                    + " · Due " + String(modelData.deadline || "").slice(0, 10)
                    + ((modelData.linkedNoteIds && modelData.linkedNoteIds.length) ? (" · " + modelData.linkedNoteIds.length + " notes") : "")
                    + ((modelData.linkedTaskCount || 0) > 0 ? (" · " + modelData.linkedTaskDoneCount + "/" + modelData.linkedTaskCount + " tasks") : " · no tasks linked (e to add)")
                }

                StepChips {
                  width: parent.width
                  steps: QuibbitStore.stepsOf("goal", goalCard.modelData)
                  cursor: ws.goalIndex === goalCard.index ? ws.stepIndex : -1
                  onPicked: function(i) { ws.goalIndex = goalCard.index; QuibbitStore.toggleStep(steps[i]) }
                }
              }

              MouseArea {
                anchors.fill: parent; z: -1; hoverEnabled: true
                onPositionChanged: function(mouse) { if (QuibbitStore.pointerMoved(this, mouse)) ws.goalIndex = index }
                onClicked: { ws.goalIndex = index; ws.openGoalEditor(modelData) }
              }
            }
          }
        }

        // Full GoalItem Editor
        BorderSurface {
          visible: ws.goalEditorOpen
          width: parent.width * 0.46
          height: parent.height
          radius: Style.cornerRadius
          color: ws.cardFill
          borderSpec: Border.controlSpec("normal", ws.fg, ws.accent)

          Flickable {
            anchors.fill: parent
            anchors.margins: Style.space(16)
            clip: true
            contentWidth: width
            contentHeight: gFormCol.implicitHeight + Style.space(20)

            Column {
              id: gFormCol
              width: parent.width
              spacing: Style.space(10)

              Row {
                width: parent.width
                spacing: Style.space(8)
                Text {
                  textFormat: Text.PlainText
                  width: Math.max(0, parent.width - Style.space(180))
                  text: ws.editingGoalId === "" ? "NEW GOAL" : "EDIT GOAL"
                  color: ws.accent; font.family: ws.fontFamily; font.pixelSize: Style.font.heading; font.bold: true
                }
                Button { text: "Save"; active: true; bordered: true; foreground: ws.fg; fontFamily: ws.fontFamily; onClicked: ws.saveGoalEditor() }
                Button { text: "Esc"; bordered: true; foreground: ws.fg; fontFamily: ws.fontFamily; onClicked: { ws.goalEditorOpen = false; ws.focusListKeys() } }
              }

              TextField { id: gdTitleField; width: parent.width; placeholderText: "Goal title"; foreground: ws.fg; accent: ws.accent }
              TextField { id: gdDescField; width: parent.width; placeholderText: "Description"; foreground: ws.fg; accent: ws.accent }
              TextField { id: gdDeadField; width: parent.width; placeholderText: "Deadline: next week, friday, 2026-12-31"; foreground: ws.fg; accent: ws.accent; onTextChanged: QuibbitStore.previewReminder(text) }
              Text {
                textFormat: Text.PlainText
                visible: gdDeadField.text.trim() !== ""
                color: QuibbitStore.reminderUsable(gdDeadField.text) ? ws.dim : ws.urgent
                font.family: ws.fontFamily
                font.pixelSize: Style.font.caption
                text: ws.reminderHint(gdDeadField.text).replace("Reminds you: ", "Due: ").replace("This time has passed: ", "Date has passed: ")
              }

              // Tasks that move this goal (TaskItem.linkedGoalId)
              Text {
                textFormat: Text.PlainText
                text: ws.gdHasTasks
                  ? "Tasks · " + ws.gdTasks.filter(function(t) { return t.completed }).length + "/" + (ws.gdTasks.length + ws.gdNewTasks.length) + " done (progress follows them)"
                  : "Tasks · add some and progress updates by itself"
                color: ws.fg; font.family: ws.fontFamily; font.pixelSize: Style.font.body
              }
              Repeater {
                model: ws.gdTasks
                delegate: Row {
                  required property var modelData
                  required property int index
                  spacing: Style.space(6)
                  Button {
                    text: (modelData.completed ? "✓ " : "○ ") + modelData.title
                    active: modelData.completed
                    bordered: true; foreground: ws.fg; fontFamily: ws.fontFamily; fontSize: Style.font.caption
                    onClicked: {
                      QuibbitStore.toggleTask(modelData)
                      var next = ws.gdTasks.slice()
                      next[index] = { id: modelData.id, title: modelData.title, completed: !modelData.completed }
                      ws.gdTasks = next
                    }
                  }
                  Button {
                    text: "Unlink"
                    foreground: ws.dim; fontFamily: ws.fontFamily; fontSize: Style.font.caption
                    onClicked: { var next = ws.gdTasks.slice(); next.splice(index, 1); ws.gdTasks = next }
                  }
                }
              }
              Repeater {
                model: ws.gdNewTasks
                delegate: Row {
                  required property string modelData
                  required property int index
                  spacing: Style.space(6)
                  Button { text: "○ " + modelData + " (new)"; bordered: true; foreground: ws.fg; fontFamily: ws.fontFamily; fontSize: Style.font.caption }
                  Button {
                    text: "Remove"
                    foreground: ws.dim; fontFamily: ws.fontFamily; fontSize: Style.font.caption
                    onClicked: { var next = ws.gdNewTasks.slice(); next.splice(index, 1); ws.gdNewTasks = next }
                  }
                }
              }
              TextField {
                id: gdNewTaskField
                width: parent.width
                placeholderText: "+ New task for this goal, press Enter"
                foreground: ws.fg; accent: ws.accent
                Keys.priority: Keys.BeforeItem
                Keys.onPressed: function(event) {
                  if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter) && !(event.modifiers & Qt.ControlModifier))
                    event.accepted = ws.addGoalTaskDraft()
                }
              }
              TextField {
                id: gdTaskFilter
                width: parent.width
                visible: QuibbitStore.openTasks.length > 0
                placeholderText: "Link an existing task: type to search, then click it"
                foreground: ws.fg; accent: ws.accent
                Keys.priority: Keys.BeforeItem
                Keys.onPressed: function(event) {
                  if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter) && !(event.modifiers & Qt.ControlModifier)
                      && text.trim() !== "" && ws.gdCandidates.length > 0) {
                    var t = ws.gdCandidates[0]
                    ws.gdTasks = ws.gdTasks.concat([{ id: t.id, title: t.title, completed: false }])
                    text = ""
                    event.accepted = true
                  }
                }
              }
              Flow {
                width: parent.width
                spacing: Style.space(6)
                Repeater {
                  model: ws.gdCandidates
                  delegate: Button {
                    required property var modelData
                    text: "+ " + modelData.title + (modelData.linkedGoalTitle ? " (in " + modelData.linkedGoalTitle + ")" : "")
                    bordered: true; foreground: ws.fg; fontFamily: ws.fontFamily; fontSize: Style.font.caption
                    onClicked: ws.gdTasks = ws.gdTasks.concat([{ id: modelData.id, title: modelData.title, completed: false }])
                  }
                }
              }

              Row {
                visible: !ws.gdHasTasks
                spacing: Style.space(8)
                Text { textFormat: Text.PlainText; text: "Progress: " + Math.round(ws.gdProgress * 100) + "%"; color: ws.fg; font.family: ws.fontFamily; anchors.verticalCenter: parent.verticalCenter }
                Button { text: "-10%"; bordered: true; foreground: ws.fg; fontFamily: ws.fontFamily; onClicked: ws.gdProgress = Math.max(0, ws.gdProgress - 0.1) }
                Button { text: "+10%"; bordered: true; foreground: ws.fg; fontFamily: ws.fontFamily; onClicked: ws.gdProgress = Math.min(1, ws.gdProgress + 0.1) }
              }

              // Categories (_kGoalCategories)
              Flow {
                width: parent.width
                spacing: Style.space(6)
                Repeater {
                  model: QuibbitStore.goalCategories
                  delegate: Button {
                    required property string modelData
                    text: modelData
                    active: ws.gdCategory === modelData
                    bordered: true; foreground: ws.fg; fontFamily: ws.fontFamily; fontSize: Style.font.caption
                    onClicked: ws.gdCategory = modelData
                  }
                }
              }

              // Color swatches
              Row {
                spacing: Style.space(6)
                Repeater {
                  model: QuibbitStore.noteColors
                  delegate: Rectangle {
                    required property var modelData
                    width: Style.space(20); height: width; radius: width / 2
                    color: modelData.hex
                    border.width: ws.gdColor === modelData.hex ? 2 : 0
                    border.color: ws.fg
                    MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: ws.gdColor = modelData.hex }
                  }
                }
              }

              // Linked Notes toggle list
              Text { textFormat: Text.PlainText; text: "Linked Notes:"; color: ws.dim; font.family: ws.fontFamily; font.pixelSize: Style.font.caption }
              Flow {
                width: parent.width
                spacing: Style.space(6)
                Repeater {
                  model: QuibbitStore.notes
                  delegate: Button {
                    required property var modelData
                    readonly property bool linked: ws.gdLinkedNotes.indexOf(modelData.id) !== -1
                    text: (linked ? "✓ " : "+ ") + QuibbitStore.noteTitle(modelData)
                    active: linked
                    bordered: true; foreground: ws.fg; fontFamily: ws.fontFamily; fontSize: Style.font.caption
                    onClicked: {
                      var arr = ws.gdLinkedNotes.slice()
                      var idx = arr.indexOf(modelData.id)
                      if (idx === -1) arr.push(modelData.id)
                      else arr.splice(idx, 1)
                      ws.gdLinkedNotes = arr
                    }
                  }
                }
              }
            }
          }
        }
      }
    }

    // ---- Bottom Shortcut Hint Bar (Screenshot 1 inspired) ----
    Item {
      id: bottomHintBar
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.bottom: parent.bottom
      height: Style.space(34)

      Rectangle {
        anchors.fill: parent
        color: Qt.rgba(0, 0, 0, 0.25)
        radius: Style.cornerRadius
      }

      Text {
        textFormat: Text.PlainText
        anchors.left: parent.left
        anchors.leftMargin: Style.space(10)
        anchors.verticalCenter: parent.verticalCenter
        color: ws.dim
        font.family: ws.fontFamily
        font.pixelSize: Style.font.caption
        text: {
          if (QuibbitStore.workspaceTab === "notes") {
            return QuibbitStore.notePageOpen
              ? "Ctrl+S save · Ctrl+E preview · Ctrl+V paste image · Ctrl+R voice · Ctrl+Shift+I image · Esc back"
              : "Enter open page · Ctrl+N new page · Ctrl+P pin · Ctrl+H private · Ctrl+Y copy · d del · / search · ? all keys"
          }
          if (QuibbitStore.workspaceTab === "tasks") {
            return "Space toggle · Enter/e edit · t quick add · n new task · 1-4 priority · d del · / search · ? all keys"
          }
          if (QuibbitStore.workspaceTab === "habits") {
            return "Space tick · ←/→ sub-task · r note · f focus · p pause · n new · e edit · d delete · ? all keys"
          }
          return "Space tick task · ←/→ choose task (or progress) · n new · e edit · d delete · ? all keys"
        }
      }

      Text {
        textFormat: Text.PlainText
        anchors.right: parent.right
        anchors.rightMargin: Style.space(10)
        anchors.verticalCenter: parent.verticalCenter
        color: ws.dim
        font.family: ws.fontFamily
        font.pixelSize: Style.font.caption
        text: "F11 / Esc close"
      }
    }

    // All shortcuts ("?")
    Rectangle {
      visible: ws.showHelp
      anchors.centerIn: parent
      width: Math.min(parent.width - Style.space(60), Style.space(900))
      height: helpCol.implicitHeight + Style.space(40)
      radius: Style.cornerRadius
      color: ws.bg
      border.width: 2
      border.color: ws.accent
      z: 20
      MouseArea { anchors.fill: parent }
      Column {
        id: helpCol
        anchors.top: parent.top; anchors.left: parent.left; anchors.right: parent.right
        anchors.margins: Style.space(20)
        spacing: Style.space(14)
        Text { textFormat: Text.PlainText; text: "Keyboard shortcuts · Esc or ? to close"; color: ws.fg; font.family: ws.fontFamily; font.pixelSize: Style.font.heading; font.bold: true }
        ShortcutSheet { width: parent.width; fg: ws.fg; accent: ws.accent; dim: ws.dim; fontFamily: ws.fontFamily }
      }
    }

    // Messages and errors, where the eye is
    Rectangle {
      id: toast
      readonly property bool isError: QuibbitStore.actionError !== ""
      visible: isError || QuibbitStore.notice !== ""
      anchors.horizontalCenter: parent.horizontalCenter
      anchors.bottom: bottomHintBar.top
      anchors.bottomMargin: Style.space(10)
      width: Math.min(parent.width, toastText.implicitWidth + Style.space(32))
      height: toastText.implicitHeight + Style.space(18)
      radius: Style.cornerRadius
      color: ws.bg
      border.width: 2
      border.color: isError ? ws.urgent : ws.accent
      z: 10
      Text {
        id: toastText
        textFormat: Text.PlainText
        anchors.centerIn: parent
        width: Math.min(implicitWidth, toast.parent.width - Style.space(32))
        wrapMode: Text.WordWrap
        color: toast.isError ? ws.urgent : ws.fg
        font.family: ws.fontFamily
        font.pixelSize: Style.font.body
        text: toast.isError ? QuibbitStore.actionError : QuibbitStore.notice
      }
      MouseArea { anchors.fill: parent; onClicked: { QuibbitStore.notice = ""; QuibbitStore.actionError = "" } }
    }
  }
}
