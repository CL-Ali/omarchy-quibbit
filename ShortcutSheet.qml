import QtQuick
import qs.Commons

// Every Quibbit shortcut, shown with "?" in the bar popup and the full screen app.
Flow {
  id: sheet
  property color fg: "white"
  property color accent: "white"
  property color dim: "gray"
  property string fontFamily: Style.font.family
  property bool compact: false   // bar popup: only what works there
  spacing: Style.space(18)

  readonly property var everywhere: ({ title: "Open from anywhere", keys: [
    ["Super+Alt+Q", "Top bar popup"], ["Super+Alt+N", "New note"], ["Super+Alt+T", "Tasks"],
    ["Super+Alt+H", "Habits"], ["Super+Alt+O", "Goals"]] })
  readonly property var popup: ({ title: "In this popup", keys: [
    ["1 – 5, ← →", "Switch tab"], ["↑ ↓ or j k", "Move"], ["Space", "Tick"], ["Enter", "Open"],
    ["/", "Search"], ["t", "New task"], ["n", "New note"], ["f", "Full screen"],
    ["d then y", "Delete"], ["Esc", "Back / close"]] })
  readonly property var general: ({ title: "Full screen", keys: [
    ["1 – 4, Tab", "Switch tab (Ctrl+1–4 on Tasks)"], ["↑ ↓ or j k", "Move"], ["n", "New"],
    ["Enter or e", "Open / edit"], ["/", "Search"], ["d then y", "Delete"],
    ["Esc", "Back / close"], ["F11", "Close"]] })
  readonly property var editors: ({ title: "While editing", keys: [
    ["Enter", "Save"], ["Ctrl+Enter", "Save from any field"], ["Esc", "Cancel"], ["Ctrl+V", "Paste image"],
    ["Ctrl+Shift+I", "Add image"]] })
  readonly property var tasks: ({ title: "Tasks", keys: [
    ["Space", "Done / not done"], ["t", "Quick add"], ["1 – 4", "Priority"]] })
  readonly property var habits: ({ title: "Habits and goals", keys: [
    ["Space", "Tick (sub-tasks first)"], ["← →", "Choose sub-task / progress"], ["r", "Tick with a note"],
    ["f", "Focus timer"], ["p", "Pause / resume"]] })
  readonly property var notes: ({ title: "Notes", keys: [
    ["Ctrl+S", "Save"], ["Ctrl+E", "Preview / editor"], ["p", "Pin"], ["Ctrl+H", "Show hidden"], ["Ctrl+Y", "Copy"],
    ["Ctrl+R", "Record voice"], ["Ctrl+Shift+A", "Add audio"]] })

  Repeater {
    model: sheet.compact ? [sheet.popup, sheet.everywhere]
      : [sheet.everywhere, sheet.general, sheet.editors, sheet.tasks, sheet.habits, sheet.notes]
    delegate: Column {
      id: group
      required property var modelData
      width: sheet.compact ? sheet.width : Math.floor((sheet.width - sheet.spacing * 2) / 3)
      spacing: Style.space(5)
      Text {
        textFormat: Text.PlainText
        text: group.modelData.title
        color: sheet.accent; font.family: sheet.fontFamily; font.pixelSize: Style.font.body; font.bold: true
      }
      Repeater {
        model: group.modelData.keys
        delegate: Row {
          required property var modelData
          spacing: Style.space(8)
          Text {
            textFormat: Text.PlainText
            width: Style.space(104)
            text: parent.modelData[0]
            color: sheet.fg; font.family: sheet.fontFamily; font.pixelSize: Style.font.caption; font.bold: true
          }
          Text {
            textFormat: Text.PlainText
            width: group.width - Style.space(112)
            text: parent.modelData[1]
            wrapMode: Text.WordWrap
            color: sheet.dim; font.family: sheet.fontFamily; font.pixelSize: Style.font.caption
          }
        }
      }
    }
  }
}
