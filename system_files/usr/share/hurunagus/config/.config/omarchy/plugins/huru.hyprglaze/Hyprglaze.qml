import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import qs.Ui
import qs.Commons

// Shader wallpaper (hyprglaze) on the Omarchy bar.
//
// A Panel, like the first-party audio and monitor widgets: the bar renders the
// glyph, and the same item owns the popup with the switches, the shader picker,
// the theme picker and the speed slider.
//
// Everything goes through `omarchy-hyprglaze`, exactly the command a user has in
// a terminal, so the panel is a view over it rather than a second implementation:
//
//   omarchy-hyprglaze status --json      state, and the JSON parsed here
//   omarchy-hyprglaze toggle [monitor]   per-monitor (and master) on/off
//   omarchy-hyprglaze set effect <name>  hot-reloaded, no restart
//   omarchy-hyprglaze set shader <path>  (or effect:<name>, or default)
//   omarchy-hyprglaze set theme <name>
//   omarchy-hyprglaze set music on|off   the current effect's section
//   omarchy-hyprglaze set speed <v|default>
//
// hyprglaze hot-reloads its config file, so a change lands on every monitor's
// instance without restarting anything.
Panel {
  id: root

  moduleName: "huru.hyprglaze"
  ipcTarget: "huru.hyprglaze"

  readonly property string cmd: "omarchy-hyprglaze"
  readonly property string daemon: "hyprglaze"

  // ---------------------------------------------------------------- state
  //
  // The shape of `status --json` (see system_files/usr/bin/omarchy-hyprglaze):
  //   { installed, layer, monitors: [name],
  //     instances: [{monitor, unit, active, state, sub}],
  //     effect, theme, shader, speed, speed_spec: {min,max,default,step,unit?},
  //     shader_speed, shader_speed_spec, effective_speed, effective_speed_spec,
  //     effective_speed_target,
  //     section, music, music_supported, music_sections: [section] }

  property var status: ({})
  property bool statusLoaded: false
  property var themes: []
  property var shaderOptions: []
  property string pendingEffect: ""
  property string pendingTheme: ""
  property string pendingSpeed: ""
  property string pendingShader: ""
  property bool actionRunning: false
  property string actionError: ""
  property var queuedArgs: null
  property var pendingSpeedWanted: null

  // Tri-state: unknown until the first status lands, then the daemon's answer.
  readonly property bool installed: status.installed === true
  readonly property bool anyRunning: (status.instances || []).some(function(i) { return i.active === true })
  readonly property bool anyFailed: (status.instances || []).some(function(i) { return i.state === "failed" })
  readonly property bool layerUp: status.layer === true
  readonly property string effect: pendingEffect !== "" ? pendingEffect : (status.effect ? String(status.effect) : "")
  readonly property string theme: pendingTheme !== "" ? pendingTheme : (status.theme ? String(status.theme) : "")
  readonly property string shader: pendingShader !== "" ? pendingShader : (status.shader ? String(status.shader) : "")
  readonly property bool shaderOverride: shader !== ""
  // What is actually rendering: the custom fragment's stem when an override is
  // active, otherwise the built-in effect's name.
  readonly property string shownName: shaderOverride ? shader.split("/").pop().replace(/\.frag$/i, "") : effect
  // What the one unified picker shows: a custom file's path, or effect:<name>.
  readonly property string pickerValue: shaderOverride ? shader : (effect !== "" ? "effect:" + effect : "")
  readonly property bool musicOn: status.music !== false
  readonly property bool musicSupported: status.music_supported === true
  // Effective speed: while a custom `shader` override is set, the fragment
  // is paced by the TOP-LEVEL `speed` (shader clock, 0-8, default 1);
  // otherwise the effect's [section] speed. `status --json` reports both
  // namespaces (speed/shader_speed) plus the effective pair; prefer the
  // effective fields, fall back to the section fields for older scripts.
  readonly property var speedSpec: (status.effective_speed_spec !== undefined && status.effective_speed_spec !== null)
    ? status.effective_speed_spec
    : (status.speed_spec || null)
  readonly property bool speedSupported: speedSpec !== null
  // The value the daemon last reported (null = its own default), and what the
  // slider shows while a drag is still uncommitted.
  readonly property real settledSpeed: (status.effective_speed !== null && status.effective_speed !== undefined)
    ? Number(status.effective_speed)
    : ((status.speed !== null && status.speed !== undefined)
      ? Number(status.speed) : (speedSpec ? Number(speedSpec["default"]) : 1.0))
  readonly property real speed: pendingSpeed !== "" ? Number(pendingSpeed) : settledSpeed
  readonly property var monitorRows: buildMonitorRows()

  readonly property string fontFam: bar && bar.fontFamily ? bar.fontFamily : Style.font.family
  readonly property bool vertical: bar ? bar.vertical === true : false
  readonly property bool showLabel: setting("showLabel", false) === true

  function buildMonitorRows() {
    var rows = []
    var list = status.monitors || []
    var insts = status.instances || []
    for (var i = 0; i < list.length; i++) {
      var on = false
      var state = ""
      for (var j = 0; j < insts.length; j++) {
        if (insts[j].monitor === list[i]) {
          if (insts[j].active === true) on = true
          if (insts[j].state) state = String(insts[j].state)
        }
      }
      rows.push({ monitor: String(list[i]), active: on, state: state })
    }
    // An instance whose monitor the compositor no longer reports (a screen that
    // is off) still needs a row, or it could never be switched off from here.
    for (var k = 0; k < insts.length; k++) {
      var known = false
      for (var m = 0; m < rows.length; m++) if (rows[m].monitor === insts[k].monitor) known = true
      if (!known) rows.push({ monitor: String(insts[k].monitor), active: insts[k].active === true, state: insts[k].state ? String(insts[k].state) : "" })
    }
    return rows
  }

  function refresh() {
    if (!statusProc.running) statusProc.running = true
  }

  // Lists are cheap to re-read and the shader set changes whenever a fragment
  // is dropped into ~/.local/share/hyprglaze/shaders, so reload them on every
  // open (and once at completion) instead of latching the first answer.
  function loadLists() {
    if (!themesProc.running) themesProc.running = true
    if (!shaderProc.running) shaderProc.running = true
  }

  function clearPendings() {
    pendingEffect = ""
    pendingTheme = ""
    pendingShader = ""
    pendingSpeed = ""
    pendingSpeedWanted = null
    speedDebounce.stop()
    pendingExpire.stop()
  }

  function onActionFailed(exitCode) {
    // A newer intent is already queued behind this failure: it supersedes
    // this action, so don't wipe its pendings or flash an error for the
    // action the user no longer cares about.
    if (queuedArgs !== null) return
    clearPendings()
    var msg = String(actionErr.text || "").trim()
    actionError = msg !== "" ? msg.split("\n").pop() : "hyprglaze action failed (exit " + exitCode + ")"
    refresh()
  }

  // Actions are serialised (the script reads and writes one config file): a
  // click that lands while one is running is queued, keeping only the latest
  // intent, and run as soon as the current one exits.
  function run(args) {
    if (actionProc.running) {
      queuedArgs = args
      return
    }
    startAction(args)
  }

  function startAction(args) {
    actionError = ""
    actionProc.command = [root.cmd].concat(args)
    actionProc.running = true
    actionRunning = true
    pendingExpire.restart()
  }

  function masterToggle() {
    if (anyRunning || layerUp) run(["off"])
    else run(["on"])
  }

  function toggleMonitor(name) {
    run(["toggle", name])
  }

  function setEffect(name) {
    if (name === "" || name === root.effect) return
    pendingEffect = name
    run(["set", "effect", name])
  }

  function setTheme(name) {
    if (name === "" || name === root.theme) return
    pendingTheme = name
    run(["set", "theme", name])
  }

  // The slider moves continuously: update the readout at once, but commit the
  // latest value only after the drag settles (debounce) or on release, so one
  // drag is one config write instead of one per tick.
  function setSpeed(v) {
    var lo = speedSpec ? Number(speedSpec.min) : 0
    var hi = speedSpec ? Number(speedSpec.max) : 8
    var s = Math.max(lo, Math.min(hi, Number(v)))
    pendingSpeed = String(s)
    pendingSpeedWanted = s
    speedDebounce.restart()
    pendingExpire.restart()
  }

  function commitSpeed() {
    if (pendingSpeedWanted === null) return
    var v = pendingSpeedWanted
    pendingSpeedWanted = null
    speedDebounce.stop()
    if (v === root.settledSpeed) return
    run(["set", "speed", String(v)])
  }

  function setShader(v) {
    if (v === "" || v === root.pickerValue) return
    if (v.startsWith("effect:")) {
      var name = v.slice(7)
      pendingEffect = name
      pendingShader = ""
      run(["set", "effect", name])
    } else {
      pendingShader = v
      run(["set", "shader", v])
    }
  }

  function setMusic(on) {
    run(["set", "music", on ? "on" : "off"])
  }

  function setMusicEverywhere() {
    run(["set", "music", musicOn ? "off" : "on", "--all"])
  }

  function speedText() {
    var unit = speedSpec && speedSpec.unit ? " " + speedSpec.unit : ""
    var step = speedSpec && speedSpec.step ? Number(speedSpec.step) : 0.25
    return "speed " + (step >= 1 ? root.speed.toFixed(0) : root.speed.toFixed(2)) + unit
  }

  function statusLine() {
    if (!statusLoaded) return "checking"
    if (!installed) return "not installed"
    if (anyFailed && !anyRunning && !layerUp) return "failed"
    if (!anyRunning && !layerUp) return "off"
    var n = 0
    var rows = monitorRows
    for (var i = 0; i < rows.length; i++) if (rows[i].active) n++
    return (n > 0 ? n + (n === 1 ? " monitor" : " monitors") : "starting") + (shownName !== "" ? " · " + shownName : "")
  }

  function buttonText() {
    var glyph = "\uf1fc" // nf-fa-paint_brush
    if (!installed) return glyph
    if (!anyRunning && !layerUp) return glyph
    return showLabel && !vertical && shownName !== "" ? glyph + "  " + shownName : glyph
  }

  // -------------------------------------------------------------- processes

  Process {
    id: statusProc
    command: [root.cmd, "status", "--json"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var parsed = null
        try {
          parsed = JSON.parse(String(text || "{}"))
        } catch (e) {
          return
        }
        if (parsed && typeof parsed === "object") {
          root.status = parsed
          root.statusLoaded = true
          // The daemon's own answer wins once an action has settled.
          if (root.pendingEffect !== "" && String(parsed.effect || "") === root.pendingEffect) root.pendingEffect = ""
          if (root.pendingSpeed !== "" && String(parsed.speed ?? null) === String(root.pendingSpeed)) root.pendingSpeed = ""
          if (root.pendingTheme !== "" && String(parsed.theme || "") === root.pendingTheme) root.pendingTheme = ""
          if (root.pendingShader !== "" && String(parsed.shader || "") === root.pendingShader) root.pendingShader = ""
        }
      }
    }
  }

  Process {
    id: themesProc
    command: [root.daemon, "--list-themes"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var next = []
        var lines = String(text || "").split("\n")
        for (var i = 0; i < lines.length; i++) {
          var name = lines[i].trim()
          if (name !== "") next.push({ value: name, label: name })
        }
        root.themes = next
      }
    }
  }

  Process {
    id: shaderProc
    command: [root.cmd, "shaders", "--json"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var parsed = null
        try {
          parsed = JSON.parse(String(text || "[]"))
        } catch (e) {
          return // keep the previous list rather than clearing the picker
        }
        if (Array.isArray(parsed)) root.shaderOptions = parsed
      }
    }
  }

  Process {
    id: actionProc
    stdout: StdioCollector { waitForEnd: true }
    stderr: StdioCollector {
      id: actionErr
      waitForEnd: true
    }
    onExited: function(exitCode) {
      if (exitCode !== 0) root.onActionFailed(exitCode)
    }
    onRunningChanged: {
      if (running) return
      root.actionRunning = false
      if (root.queuedArgs !== null) {
        var args = root.queuedArgs
        root.queuedArgs = null
        root.startAction(args)
        return
      }
      root.refresh()
    }
  }

  // Slider debounce: one config write per settled drag.
  Timer {
    id: speedDebounce
    interval: 200
    repeat: false
    onTriggered: root.commitSpeed()
  }

  // No pending may outlive an action that silently died: after this the UI
  // falls back to whatever the daemon actually reports.
  Timer {
    id: pendingExpire
    interval: 8000
    repeat: false
    onTriggered: {
      root.clearPendings()
      root.refresh()
    }
  }

  // While the popup is closed a slow poll keeps the glyph honest; while it is
  // open, a fast one so the switches track the real state.
  Timer {
    interval: root.opened ? 4000 : 20000
    // Keep polling until the first status has landed at all: if that first
    // poll came back empty (session not ready yet), `installed` is false and
    // gating on it alone would hide the widget and never retry.
    running: root.installed || !root.statusLoaded
    repeat: true
    onTriggered: root.refresh()
  }

  Component.onCompleted: {
    refresh()
    loadLists()
  }

  onOpenedChanged: {
    if (!opened) return
    refresh()
    loadLists()
  }

  // ------------------------------------------------------------- bar button

  visible: installed
  implicitWidth: installed ? button.implicitWidth : 0
  implicitHeight: installed ? button.implicitHeight : 0

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.buttonText()
    slotSize: root.showLabel && !root.vertical ? Style.bar.iconSlot * 2 : Style.bar.iconSlot
    tooltipText: "Shader wallpaper: " + root.statusLine()
    onPressed: function(b) {
      if (b === Qt.RightButton) root.masterToggle() // the fastest way to switch it
      else root.toggle()
    }
    onWheelMoved: function(delta) {
      if (root.shaderOptions.length < 2) return
      var names = []
      for (var i = 0; i < root.shaderOptions.length; i++) names.push(root.shaderOptions[i].value)
      var at = names.indexOf(root.pickerValue)
      if (at < 0) at = 0
      var step = delta > 0 ? 1 : -1
      root.setShader(names[(at + step + names.length) % names.length])
    }
  }

  // ------------------------------------------------------------------ popup

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: panel.loadedContent
    contentWidth: panel.fittedContentWidth(Style.space(380))
    contentHeight: panel.fittedContentHeight(panel.loadedContentHeight, Style.space(560))

    content: PanelKeyCatcher {
      id: keyCatcher
      implicitHeight: column.implicitHeight
      anchors.fill: parent
      onCloseRequested: root.close()

      ScrollView {
        id: scrollArea
        anchors.fill: parent
        clip: true
        ScrollBar.horizontal.policy: ScrollBar.AlwaysOff

        // `parent.width` here is the flickable's *content* width, which collapses
        // to the column's own implicit width. availableWidth is the viewport.
        Column {
          id: column
          width: scrollArea.availableWidth
          spacing: Style.space(14)

          // ---------- Hero: glyph, state, master switch ----------
          Item {
            width: parent.width
            implicitHeight: Math.max(heroGlyph.implicitHeight, heroLabels.implicitHeight)

            Text {
              id: heroGlyph
              textFormat: Text.PlainText
              text: "\uf1fc"
              color: root.anyRunning || root.layerUp ? root.bar.foreground : Qt.darker(root.bar.foreground, 1.5)
              font.family: root.fontFam
              font.pixelSize: Style.font.display
              anchors.left: parent.left
              anchors.verticalCenter: parent.verticalCenter
            }

            ToggleSwitch {
              id: masterSwitch
              checked: root.anyRunning || root.layerUp
              busy: root.actionRunning
              foreground: root.bar.foreground
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              onToggled: root.masterToggle()

              PanelToolTip {
                visible: masterSwitch.containsMouse
                text: root.anyRunning || root.layerUp ? "Turn the wallpaper off" : "Turn the wallpaper on"
                fontFamily: root.fontFam
              }
            }

            Column {
              id: heroLabels
              anchors.left: heroGlyph.right
              anchors.leftMargin: Style.space(14)
              anchors.right: parent.right
              anchors.rightMargin: masterSwitch.width + Style.space(12)
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(2)

              Text {
                textFormat: Text.PlainText
                text: "Shader wallpaper"
                color: root.bar.foreground
                font.family: root.fontFam
                font.pixelSize: Style.font.title
                font.bold: true
                elide: Text.ElideRight
                width: parent.width
              }

              Text {
                textFormat: Text.PlainText
                text: root.statusLine().toUpperCase()
                color: root.anyFailed && !root.anyRunning ? Qt.darker("#e06c75", 1) : Qt.darker(root.bar.foreground, 1.4)
                font.family: root.fontFam
                font.pixelSize: Style.font.caption
                font.bold: true
                font.letterSpacing: 1.2
                elide: Text.ElideRight
                width: parent.width
              }
            }
          }

          // An action that exited non-zero says so here, instead of leaving the
          // controls optimistically showing a state that never landed.
          Text {
            width: parent.width
            visible: root.actionError !== ""
            textFormat: Text.PlainText
            text: root.actionError
            color: "#e06c75"
            font.family: root.fontFam
            font.pixelSize: Style.font.caption
            wrapMode: Text.WordWrap
          }

          // ---------- Monitors (only when there are any) ----------
          Column {
            width: parent.width
            spacing: Style.space(14)
            visible: root.monitorRows.length > 0

            PanelSeparator { foreground: root.bar.foreground }

            PanelSectionHeader {
              text: "MONITORS"
              foreground: root.bar.foreground
              fontFamily: root.fontFam
            }

            Repeater {
              model: root.monitorRows

              // An Item, not a Row: a trailing switch needs to be anchored to the
              // right edge, which QML forbids inside a Row.
              Item {
                width: column.width
                implicitHeight: Math.max(rowLabel.implicitHeight, rowSwitch.implicitHeight)
                property var row: modelData

                Text {
                  id: rowLabel
                  textFormat: Text.PlainText
                  text: row.monitor + (row.state === "failed" ? "  (failed)" : "")
                  color: root.bar.foreground
                  font.family: root.fontFam
                  font.pixelSize: Style.font.body
                  anchors.left: parent.left
                  anchors.verticalCenter: parent.verticalCenter
                }

                ToggleSwitch {
                  id: rowSwitch
                  checked: row.active
                  busy: root.actionRunning
                  foreground: root.bar.foreground
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  onToggled: root.toggleMonitor(row.monitor)
                }
              }
            }
          }

          PanelSeparator { foreground: root.bar.foreground }

          // ---------- Shader: ONE picker for fragments and built-in effects ----------
          PanelSectionHeader {
            text: "SHADER"
            foreground: root.bar.foreground
            fontFamily: root.fontFam
          }

          SearchableDropdown {
            width: parent.width
            label: "Shader"
            fontFamily: root.fontFam
            foreground: root.bar.foreground
            background: root.bar.background
            placeholderText: "Search shaders (" + root.shaderOptions.length + ")..."
            options: root.shaderOptions
            value: root.pickerValue
            onChanged: function(v) { root.setShader(v) }
          }

          // ---------- Theme ----------
          PanelSectionHeader {
            text: "THEME"
            foreground: root.bar.foreground
            fontFamily: root.fontFam
          }

          SearchableDropdown {
            width: parent.width
            label: "Theme"
            fontFamily: root.fontFam
            foreground: root.bar.foreground
            background: root.bar.background
            placeholderText: "Search " + root.themes.length + " Gogh schemes..."
            options: root.themes
            value: root.theme
            onChanged: function(v) { root.setTheme(v) }
          }

          // ---------- Speed ----------
          PanelSectionHeader {
            text: "SPEED"
            foreground: root.bar.foreground
            fontFamily: root.fontFam
          }

          Item {
            width: column.width
            visible: root.speedSupported
            implicitHeight: Math.max(speedSlider.implicitHeight, speedText.implicitHeight)
            PanelSlider {
              id: speedSlider
              bar: root.bar
              anchors.fill: parent
              anchors.leftMargin: Style.space(6)
              anchors.rightMargin: Style.space(84)
              minimum: root.speedSupported ? Number(root.speedSpec.min) : 0
              maximum: root.speedSupported ? Number(root.speedSpec.max) : 8
              step: root.speedSupported && root.speedSpec.step ? Number(root.speedSpec.step) : 0.25
              tickCount: 0
              value: root.speed
              onMoved: function(v) { root.setSpeed(v) }
              onReleased: function(v) { root.setSpeed(v); root.commitSpeed() }
            }
            Text {
              id: speedText
              font.family: root.fontFam
              color: root.bar.foreground
              text: root.speedText()
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
            }
          }

          Text {
            width: parent.width
            visible: !root.speedSupported
            textFormat: Text.PlainText
            text: "This effect has no speed setting."
            color: Qt.darker(root.bar.foreground, 1.4)
            font.family: root.fontFam
            font.pixelSize: Style.font.caption
            wrapMode: Text.WordWrap
          }

          PanelSeparator { foreground: root.bar.foreground }

          // ---------- Audio ----------
          PanelSectionHeader {
            text: "AUDIO"
            foreground: root.bar.foreground
            fontFamily: root.fontFam
          }

          Item {
            width: column.width
            implicitHeight: Math.max(musicLabel.implicitHeight, musicSwitch.implicitHeight)

            Text {
              id: musicLabel
              textFormat: Text.PlainText
              text: "Music reactivity"
              color: root.musicSupported ? root.bar.foreground : Qt.darker(root.bar.foreground, 1.5)
              font.family: root.fontFam
              font.pixelSize: Style.font.body
              anchors.left: parent.left
              anchors.verticalCenter: parent.verticalCenter
            }

            ToggleSwitch {
              id: musicSwitch
              checked: root.musicOn
              enabled: root.musicSupported
              opacity: root.musicSupported ? 1 : 0.4
              busy: root.actionRunning
              foreground: root.bar.foreground
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              onToggled: root.setMusic(!root.musicOn)

              PanelToolTip {
                visible: musicSwitch.containsMouse
                text: root.musicSupported
                  ? "Reads the output monitor's audio; off skips capture entirely"
                  : "This effect doesn't read audio"
                fontFamily: root.fontFam
              }
            }
          }

          Text {
            width: parent.width
            visible: !root.musicSupported
            textFormat: Text.PlainText
            text: "This effect doesn't read audio."
            color: Qt.darker(root.bar.foreground, 1.4)
            font.family: root.fontFam
            font.pixelSize: Style.font.caption
            wrapMode: Text.WordWrap
          }

          Item {
            width: column.width
            implicitHeight: Math.max(applyHint.implicitHeight, applyAll.implicitHeight)
            visible: root.effect !== ""

            Text {
              id: applyHint
              textFormat: Text.PlainText
              text: root.musicOn ? "Turn it off for every audio effect too" : "Turn it back on for every audio effect"
              color: Qt.darker(root.bar.foreground, 1.4)
              font.family: root.fontFam
              font.pixelSize: Style.font.caption
              wrapMode: Text.WordWrap
              anchors.left: parent.left
              anchors.right: applyAll.left
              anchors.rightMargin: Style.space(12)
              anchors.verticalCenter: parent.verticalCenter
            }

            PanelActionButton {
              id: applyAll
              iconText: "\uf021" // nf-fa-refresh, "apply"
              tooltipText: "Write every section that honours music"
              foreground: root.bar.foreground
              fontFamily: root.fontFam
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              onClicked: root.setMusicEverywhere()
            }
          }

          // ---------- Footer: gestures hint + where the settings live ----------
          PanelSeparator { foreground: root.bar.foreground }

          Text {
            width: parent.width
            textFormat: Text.PlainText
            text: "Right-click the glyph to toggle · scroll to cycle shaders"
            color: Qt.darker(root.bar.foreground, 1.5)
            font.family: root.fontFam
            font.pixelSize: Style.font.caption
            wrapMode: Text.WordWrap
          }

          Text {
            textFormat: Text.PlainText
            text: root.status.path ? String(root.status.path).replace(/^.*\/\.config/, "~/.config") : ""
            color: Qt.darker(root.bar.foreground, 1.6)
            font.family: root.fontFam
            font.pixelSize: Style.font.caption
            elide: Text.ElideMiddle
            width: parent.width
          }
        }
      }
    }
  }
}
