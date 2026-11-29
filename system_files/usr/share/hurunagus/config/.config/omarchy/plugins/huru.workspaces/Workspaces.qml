import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import qs.Commons
import qs.Ui

// Workspaces, stripped: five plain numbers per monitor, and nothing else.
//
// Omarchy 4.5 gives every monitor its own workspaces by partitioning Hyprland's
// global number space into a block per monitor -- the first monitor owns 1-10,
// the next 11-20, and so on (default/hypr/monitor-workspaces.lua). The stock
// widget draws all of that block plus the layout glyph in place of the active
// number; the pre-4.5 clone this replaces drew 1-5 plus every open workspace of
// BOTH monitors, with the layout, the focused window's state, the open windows
// and the minimized ones after the numbers.
//
// This one keeps the per-monitor arithmetic and drops the rest: slots 1-5 of
// this bar's own monitor, as digits, dimmed while empty. Nothing is drawn for
// the rest of the block, so the row never changes length as workspaces come and
// go -- the churn is the thing that reads worst.
BarWidget {
  id: root
  moduleName: "omarchy.workspaces"

  // Hyprland's block width for one monitor, from
  // default/hypr/monitor-workspaces.lua (SLOTS = 10). It must stay in step with
  // that file: it is only the arithmetic that turns a slot into a workspace id.
  readonly property int slots: 10

  // How many slots of the block this bar lists. The rest still exists and
  // Super + 6..0 still reach it -- it is simply never drawn. Capping that for
  // real is a change to the Lua's SLOTS and the 1..10 binding loop, i.e. an
  // image change, not a widget one.
  readonly property int shownSlots: 5

  readonly property var monitor: {
    var window = root.QsWindow.window
    var screen = window ? window.screen : null
    return screen ? Hyprland.monitorFor(screen) : Hyprland.focusedMonitor
  }
  readonly property string monitorName: root.monitor ? root.monitor.name : ""

  // Connector -> block, from the file Hyprland keeps them in. Reading the file
  // rather than asking for the focused monitor is what makes this bar list its
  // OWN monitor's numbers whichever monitor has focus.
  property var blocks: ({})

  function readBlocks(text) {
    var next = {}
    var lines = String(text || "").split("\n")
    for (var i = 0; i < lines.length; i++) {
      var fields = lines[i].split("\t")
      if (fields.length >= 3 && fields[1] !== "") next[fields[1]] = parseInt(fields[0], 10)
    }
    root.blocks = next
  }

  FileView {
    path: (Quickshell.env("XDG_STATE_HOME") || Quickshell.env("HOME") + "/.local/state") + "/omarchy/monitor-workspaces"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: root.readBlocks(text())
    onLoadFailed: root.readBlocks("")
  }

  function blockOf(id) {
    return Math.floor((id - 1) / root.slots)
  }

  function slotOf(id) {
    return (id - 1) % root.slots + 1
  }

  function activeWorkspaceId() {
    return root.monitor && root.monitor.activeWorkspace ? root.monitor.activeWorkspace.id : -1
  }

  // Until Hyprland has written the file, the workspace a monitor shows is in its
  // own block.
  readonly property int block: {
    var block = root.blocks[root.monitorName]
    if (block !== undefined) return block
    var active = root.activeWorkspaceId()
    return active > 0 ? root.blockOf(active) : 0
  }

  function workspaceById(id) {
    var values = Hyprland.workspaces.values
    for (var i = 0; i < values.length; i++) {
      if (values[i].id === id) return values[i]
    }

    return null
  }

  // The five slots of this monitor's block, always all five: empty ones are what
  // makes the row a stable set of numbers to aim at.
  function workspaceIds() {
    var base = root.block * root.slots
    var ids = []
    for (var slot = 1; slot <= root.shownSlots; slot++) ids.push(base + slot)
    return ids
  }

  function dispatch(expression) {
    if (root.bar) root.bar.run("hyprctl dispatch " + Util.shellQuote(expression))
  }

  // Go through Omarchy's own slot helper so the workspace is looked up in this
  // monitor's block and focus moves to this monitor first: a bare workspace
  // number means a different workspace on each screen.
  function focusSlot(slot) {
    if (root.monitorName !== "") {
      root.dispatch("o.workspaces.focus(" + slot + ", \"" + root.monitorName + "\")")
    } else {
      root.dispatch("hl.dsp.focus({ workspace = \"" + (root.block * root.slots + slot) + "\" })")
    }
  }

  // A wheel notch moves one number along, holding at either end rather than
  // wrapping, and a touchpad adds up its smaller deltas until they make a notch.
  property real wheelAccumulator: 0

  function scrollWorkspaces(delta) {
    var wheel = Util.wheelSteps(root.wheelAccumulator, delta)
    root.wheelAccumulator = wheel.remainder
    if (wheel.steps === 0) return

    var index = root.slotOf(root.activeWorkspaceId()) - 1
    if (index < 0 || index >= root.shownSlots) return
    var target = Util.clamp(index - wheel.steps, 0, root.shownSlots - 1)
    if (target !== index) root.focusSlot(target + 1)
  }

  // The layout commands broadcast `refresh` to omarchy.workspaces on every
  // change. Nothing here caches a layout, but the target has to exist: an
  // unhandled one leaves those commands printing "Target not found" and exiting
  // non-zero.
  ShellIpc {
    target: "omarchy.workspaces"

    function refresh(): void { }
  }

  readonly property real trailingGap: root.vertical ? 0 : Style.spaceReal(1.5)

  implicitWidth: row.implicitWidth + trailingGap
  implicitHeight: row.implicitHeight

  GridLayout {
    id: row
    anchors.fill: parent
    anchors.rightMargin: root.trailingGap
    columns: root.vertical ? 1 : root.shownSlots
    columnSpacing: root.vertical ? 0 : Style.space(1)
    rowSpacing: root.vertical ? Style.space(2) : 0

    Repeater {
      model: root.workspaceIds()

      WidgetButton {
        required property int modelData
        required property int index

        readonly property var workspace: root.workspaceById(modelData)
        readonly property bool occupied: workspace !== null && workspace.toplevels.values.length > 0
        readonly property bool shown: root.monitor !== null && root.monitor.activeWorkspace !== null && root.monitor.activeWorkspace.id === modelData
        readonly property int slot: root.slotOf(modelData)

        bar: root.bar
        // The digit is the whole indicator: no layout glyph takes its place, so
        // the number you read is always where Super + that number goes. The
        // active one is told apart by the bar's own active colour.
        text: String(slot)
        opacity: occupied || shown ? 1 : 0.5
        horizontalMargin: 6
        verticalPadding: 6
        fixedWidth: root.vertical ? root.barSize : Style.space(20)
        fixedHeight: root.barSize
        onPressed: function() { root.focusSlot(slot) }
        onWheelMoved: function(delta) { root.scrollWorkspaces(delta) }
      }
    }
  }
}
