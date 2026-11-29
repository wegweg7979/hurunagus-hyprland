import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// The full-screen fleet board -- every box's health, deployment state and
// network at a glance, in the same retro console idiom as the weather board.
//
// Summoned as a standalone panel plugin, so `omarchy-shell shell toggle
// huru.fleet` (or the keybinding in bindings.lua) maps it over the focused
// monitor. Esc (or the header's ESC mark) dismisses it.
//
// One unprivileged probe feeds everything: ~/.hermes/scripts/fleet-probe.py
// ssh-probes every host the morning digest knows about (the local box read
// directly) and prints a single JSON snapshot. Colours come from the active
// theme only, so the board re-tints with the rest of the shell.
Item {
  id: root

  property var shell: null
  property var manifest: null
  property bool opened: false

  // ---- theme ink + the retro type helpers shared by every panel below.
  readonly property color ink: Commons.Color.foreground
  readonly property color dimInk: Qt.darker(root.ink, 1.45)
  readonly property color faintInk: Qt.darker(root.ink, 1.75)
  readonly property color accentInk: Commons.Color.accent
  readonly property color warnInk: Commons.Color.urgent
  readonly property color surface: Qt.darker(Commons.Color.background, 1.12)

  // The user's own HuruPixel face draws the HURU-FLEET wordmark. Checked
  // rather than assumed: without it the wordmark falls back to the shell font
  // instead of whatever Qt picks.
  readonly property string pixelFamily: {
    var families = Qt.fontFamilies()
    for (var i = 0; i < families.length; i++)
      if (String(families[i]).toLowerCase() === "hurupixel") return "HuruPixel"
    return Style.font.family
  }

  // Band proportions of the fluid area. The tables get whatever is left.
  readonly property real heroWeight: 0.42
  readonly property real pressureWeight: 0.23

  property int refreshMinutes: 2

  // ---- live clock so the header and "probed" stamp stay honest while open.
  property double nowMs: Date.now()
  Timer {
    interval: 1000
    running: root.opened
    repeat: true
    onTriggered: root.nowMs = Date.now()
  }

  // ---- data ------------------------------------------------------------------
  property var snapshot: null
  property string loadError: ""

  readonly property var boxes: root.snapshot && Array.isArray(root.snapshot.boxes) ? root.snapshot.boxes : []
  // Two aliases can point at one box; the probe flags the extra one.
  readonly property var fleet: {
    var out = []
    for (var i = 0; i < root.boxes.length; i++)
      if (!root.boxes[i].duplicate_of) out.push(root.boxes[i])
    return out
  }
  readonly property bool hasData: root.fleet.length > 0
  readonly property int boxCount: root.fleet.length
  readonly property int upCount: {
    var n = 0
    for (var i = 0; i < root.fleet.length; i++) if (root.fleet[i].reachable) n++
    return n
  }
  readonly property int stagedCount: {
    var n = 0
    for (var i = 0; i < root.fleet.length; i++) {
      var st = (root.fleet[i].ostree || {}).staged
      if (root.fleet[i].reachable && st && st.version) n++
    }
    return n
  }

  // ---- functions the shell calls ---------------------------------------------
  function open(payloadJson) {
    opened = true
    root.loadError = ""
    root.refresh()
  }

  function close() {
    opened = false
  }

  function dismiss() {
    if (shell && typeof shell.hide === "function")
      shell.hide((manifest && manifest.id) || "huru.fleet")
    else close()
  }

  // ---- fetch -----------------------------------------------------------------
  function refresh() {
    if (probeProc.running) return
    probeProc.command = ["python3", Quickshell.env("HOME") + "/.hermes/scripts/fleet-probe.py"]
    probeProc.running = true
  }

  Process {
    id: probeProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var raw = String(text || "").trim()
        if (!raw) { root.loadError = "NO RESPONSE FROM FLEET PROBE"; return }
        try {
          root.snapshot = JSON.parse(raw)
          root.loadError = ""
        } catch (e) {
          root.loadError = "UNREADABLE FLEET SNAPSHOT"
        }
      }
    }
    stderr: StdioCollector {
      waitForEnd: true
      onStreamFinished: if (root.snapshot === null && root.loadError === "") root.loadError = "FLEET PROBE FAILED"
    }
  }

  // Refresh while open; the board is a snapshot, so a slow cadence is enough.
  Timer {
    interval: Math.max(1, root.refreshMinutes) * 60 * 1000
    running: root.opened
    repeat: true
    onTriggered: root.refresh()
  }

  // The flavour line crossfades on Omarchy's own pattern: fade out, swap the
  // string, fade back in.
  Timer {
    interval: 4200
    running: root.opened
    repeat: true
    onTriggered: phraseSwap.restart()
  }

  SequentialAnimation {
    id: phraseSwap
    PropertyAnimation {
      target: phraseLabel
      property: "opacity"
      to: 0.0
      duration: 150
      easing.type: Easing.OutCubic
    }
    ScriptAction {
      script: root.phraseIndex = (root.phraseIndex + 1) % root.phrases.length
    }
    PropertyAnimation {
      target: phraseLabel
      property: "opacity"
      to: 1.0
      duration: 200
      easing.type: Easing.OutCubic
    }
  }

  // ---- parsing helpers -------------------------------------------------------
  function numOf(v) {
    if (v === undefined || v === null || v === "") return null
    var n = Number(v)
    return isFinite(n) ? n : null
  }

  function numOr(v, fallback) {
    var n = root.numOf(v)
    return n === null ? fallback : n
  }

  function upper(s) { return String(s || "").toUpperCase() }

  // "10 hours, 48 minutes" -> "10h 48m"
  function shortUptime(t) {
    var s = String(t || "")
    s = s.replace(/(\d+)\s+days?/i, "$1d")
         .replace(/(\d+)\s+hours?/i, "$1h")
         .replace(/(\d+)\s+minutes?/i, "$1m")
         .replace(/(\d+)\s+seconds?/i, "$1s")
         .replace(/\s*,\s*/g, " ")
    return s.trim()
  }

  function load1(b) {
    var s = String((b && b.load) || "").split(/\s+/)
    return root.numOf(s[0])
  }

  // Load per core: 1.0 means the box is fully busy, so a 20-core and a 4-core
  // box compare fairly in the same bar.
  function loadFraction(b) {
    var l = root.load1(b)
    var n = root.numOr(b && b.nproc, 1)
    if (l === null || !n) return 0
    return Math.max(0, Math.min(1, l / n))
  }

  function memInfo(b) {
    var p = String((b && b.mem) || "").split("/")
    var used = root.numOf(p[0])
    var total = root.numOf(p[1])
    return {
      used: used,
      total: total,
      pct: (used !== null && total) ? Math.round(used / total * 100) : null
    }
  }

  function gbText(mb) {
    return (mb === null || mb === undefined) ? "" : String(Math.round(mb / 1024 * 10) / 10)
  }

  function varInfo(b) {
    var parts = String((b && b.var) || "").split(/\s+/)
    var gb = String(parts[0] || "").split("/")
    return {
      used: gb[0] || "",
      total: gb[1] || "",
      pct: root.numOr(String(parts[1] || "").replace("%", ""), 0)
    }
  }

  // "latest.20261127-bc6b474" -> "20261127-bc6b474"
  function imgTag(v) {
    var s = String(v || "")
    return s.indexOf("latest.") === 0 ? s.slice(7) : s
  }

  function digestShort(v) {
    var s = String(v || "")
    if (s.indexOf("sha256:") === 0) return s.slice(7, 19)
    return s.slice(0, 12)
  }

  function statusOf(b) {
    if (!b || !b.reachable) return "off"
    var s = (b.ostree || {}).staged
    return (s && s.version) ? "warn" : "ok"
  }

  function statusColor(s) {
    return s === "off" ? root.faintInk : (s === "warn" ? root.warnInk : root.accentInk)
  }

  function shortErr(b) {
    var e = String((b && b.error) || "unreachable").replace(/\n/g, " ")
    return e.slice(0, 44)
  }

  // CpU temperature colour, cold-to-warm across the fleet's own span: theme
  // accent at the cold end, theme urgent at the warm end.
  readonly property var tempRange: {
    var lo = null
    var hi = null
    for (var i = 0; i < root.fleet.length; i++) {
      var v = root.numOf(root.fleet[i].temp_c)
      if (v === null) continue
      lo = lo === null ? v : Math.min(lo, v)
      hi = hi === null ? v : Math.max(hi, v)
    }
    return { lo: lo, hi: hi }
  }

  function tempColor(v) {
    var lo = root.tempRange.lo
    var hi = root.tempRange.hi
    var x = root.numOf(v)
    if (x === null || lo === null || hi === null || hi - lo < 0.5) return root.ink
    var k = Math.max(0, Math.min(1, (x - lo) / (hi - lo)))
    var c = root.accentInk
    var w = root.warnInk
    return Qt.rgba(c.r + (w.r - c.r) * k, c.g + (w.g - c.g) * k, c.b + (w.b - c.b) * k, 1)
  }

  // ---- header text -----------------------------------------------------------
  function dateText() {
    var d = new Date(root.nowMs)
    var loc = Qt.locale(Commons.I18n.formatLocale)
    return String(loc.standaloneDayName(d.getDay(), Locale.ShortFormat)).toUpperCase()
      + " " + d.getDate() + " "
      + String(loc.standaloneMonthName(d.getMonth(), Locale.ShortFormat)).toUpperCase()
  }

  function clockText() { return Qt.formatTime(new Date(root.nowMs), "HH:mm:ss") }

  readonly property string summaryLine: {
    if (!root.hasData) return "ACQUIRING"
    var parts = [root.upCount + "/" + root.boxCount + " UP"]
    if (root.stagedCount > 0) parts.push(root.stagedCount + " STAGED")
    var gt = root.snapshot && root.snapshot.generated ? String(root.snapshot.generated) : ""
    if (gt) parts.push("PROBED " + Qt.formatTime(new Date(gt), "HH:mm"))
    return parts.join(" \u00b7 ")
  }

  // ---- flavour line ----------------------------------------------------------
  // Omarchy's shell panels idle on a rotating bit of flavour text ("Herding
  // headsets", "Boxing bytes"). Same trick, same cadence: pure dressing, zero
  // function, crossfaded so it reads as a tagline rather than data.
  property int phraseIndex: 0
  readonly property var phrases: [
    "Polling the fleet",
    "Walking the machines",
    "Counting boxes",
    "Chasing MACs",
    "Reading uptimes",
    "Poking sshd",
    "Hearing the fans",
    "Sipping telemetry",
    "Stacking packets",
    "Rustling kernels",
    "Tallying reboots",
    "Herding boxes"
  ]
  readonly property string phraseText: String(root.phrases[root.phraseIndex % root.phrases.length]).toUpperCase()

  // ---- tables ----------------------------------------------------------------
  readonly property var pressureHeading: [
    { w: 0.15, text: "BOX" },
    { w: 0.26, text: "LOAD / CORE" },
    { w: 0.06, text: "", align: "right" },
    { w: 0.26, text: "MEMORY" },
    { w: 0.07, text: "", align: "right" },
    { w: 0.08, text: "TEMP", align: "right" },
    { w: 0.12, text: "SWAP", align: "right" }
  ]

  function pressureRow(b) {
    var nameCell = { w: 0.15, text: root.upper(b.name), bold: true,
                     color: b.reachable ? root.ink : root.faintInk }
    if (!b.reachable) {
      return [
        nameCell,
        { w: 0.26, bar: { start: 0, end: 0, color: root.faintInk, trough: true } },
        { w: 0.06, text: "", align: "right" },
        { w: 0.26, bar: { start: 0, end: 0, color: root.faintInk, trough: true } },
        { w: 0.07, text: "", align: "right" },
        { w: 0.08, text: "off", align: "right", color: root.faintInk },
        { w: 0.12, text: "", align: "right" }
      ]
    }
    var m = root.memInfo(b)
    var l = root.load1(b)
    return [
      nameCell,
      { w: 0.26, bar: { start: 0, end: root.loadFraction(b), color: root.statusColor(root.statusOf(b)), trough: true } },
      { w: 0.06, text: l === null ? "" : l.toFixed(2), align: "right", color: root.dimInk },
      { w: 0.26, bar: { start: 0, end: m.pct === null ? 0 : m.pct / 100, color: root.accentInk, trough: true } },
      { w: 0.07, text: m.pct === null ? "" : (m.pct + "%"), align: "right", color: root.dimInk },
      { w: 0.08, text: b.temp_c === null || b.temp_c === undefined ? "" : (Math.round(b.temp_c) + "\u00b0"),
        align: "right", bold: true, color: root.tempColor(b.temp_c) },
      { w: 0.12, text: String(b.swap || ""), align: "right", color: root.faintInk }
    ]
  }

  readonly property var pressureTable: {
    var out = []
    for (var i = 0; i < root.fleet.length; i++) out.push(root.pressureRow(root.fleet[i]))
    return out
  }

  readonly property string pressureSummary: {
    if (!root.hasData) return ""
    var totLoad = 0
    var n = 0
    for (var i = 0; i < root.fleet.length; i++) {
      var l = root.load1(root.fleet[i])
      if (l !== null && root.fleet[i].reachable) { totLoad += l; n++ }
    }
    var parts = []
    if (n > 0) parts.push("MEAN LOAD " + (Math.round(totLoad / n * 100) / 100))
    if (root.tempRange.hi !== null) parts.push("TEMP " + Math.round(root.tempRange.lo) + "\u00b0\u2026" + Math.round(root.tempRange.hi) + "\u00b0")
    return parts.join("   ")
  }

  readonly property var deployHeading: [
    { w: 0.16, text: "BOX" },
    { w: 0.22, text: "KERNEL" },
    { w: 0.20, text: "BOOTED" },
    { w: 0.12, text: "DIGEST" },
    { w: 0.18, text: "STAGED" },
    { w: 0.12, text: "ROLLBACK" }
  ]

  function deployRow(b) {
    var nameCell = { w: 0.16, text: root.upper(b.name), bold: true,
                     color: b.reachable ? root.ink : root.faintInk }
    if (!b.reachable) {
      return [nameCell, { w: 0.22, text: "offline", color: root.faintInk },
              { w: 0.20, text: "" }, { w: 0.12, text: "" },
              { w: 0.18, text: "" }, { w: 0.12, text: "" }]
    }
    var o = b.ostree || {}
    var bo = o.booted || {}
    var st = o.staged || {}
    var rb = o.rollback || {}
    return [
      nameCell,
      { w: 0.22, text: String(b.kernel || ""), color: root.dimInk },
      { w: 0.20, text: root.imgTag(bo.version), color: root.ink },
      { w: 0.12, text: root.digestShort(bo.digest), color: root.faintInk },
      { w: 0.18, text: st.version ? (root.imgTag(st.version) + " \u25b2") : "\u2014",
        color: st.version ? root.warnInk : root.faintInk, bold: !!st.version },
      { w: 0.12, text: rb.version ? root.imgTag(rb.version) : "\u2014", color: root.faintInk }
    ]
  }

  readonly property var deployTable: {
    var out = []
    for (var i = 0; i < root.fleet.length; i++) out.push(root.deployRow(root.fleet[i]))
    return out
  }

  readonly property var netHeading: [
    { w: 0.18, text: "BOX" },
    { w: 0.22, text: "ADDRESS" },
    { w: 0.16, text: "IFACE" },
    { w: 0.24, text: "WI-FI" },
    { w: 0.14, text: "SIGNAL" },
    { w: 0.06, text: "", align: "right" }
  ]

  function netRow(b) {
    var nameCell = { w: 0.18, text: root.upper(b.name), bold: true,
                     color: b.reachable ? root.ink : root.faintInk }
    if (!b.reachable) {
      return [nameCell, { w: 0.22, text: "\u2014", color: root.faintInk },
              { w: 0.16, text: "" }, { w: 0.24, text: "" },
              { w: 0.14, bar: { start: 0, end: 0, color: root.faintInk, trough: true } },
              { w: 0.06, text: "" }]
    }
    var w = b.wifi || null
    var sig = (w && w.signal !== null && w.signal !== undefined) ? w.signal : null
    var wired = String(b.iface || "").charAt(0) !== "w"
    var wifiText = (w && w.ssid) ? String(w.ssid) : (wired ? "wired" : "\u2014")
    return [
      nameCell,
      { w: 0.22, text: String(b.ip || "").replace(/\/\d+$/, ""), color: root.dimInk },
      { w: 0.16, text: String(b.iface || ""), color: root.faintInk },
      { w: 0.24, text: wifiText, color: root.dimInk },
      { w: 0.14, bar: sig === null ? { start: 0, end: 0, color: root.faintInk, trough: true }
                                   : { start: 0, end: sig / 100, color: root.accentInk, trough: true } },
      { w: 0.06, text: sig === null ? "" : (sig + "%"), align: "right", color: root.faintInk }
    ]
  }

  readonly property var netTable: {
    var out = []
    for (var i = 0; i < root.fleet.length; i++) out.push(root.netRow(root.fleet[i]))
    return out
  }

  // Cumulative left offsets for a row's cells, from their width fractions.
  function columnOffsets(cells) {
    var out = []
    var acc = 0
    for (var i = 0; i < cells.length; i++) {
      out.push(acc)
      acc += Number(cells[i].w || 0)
    }
    return out
  }

  // ==========================================================================
  // The surface
  // ==========================================================================
  OverlayWindow {
    id: overlay
    shown: root.opened
    WlrLayershell.namespace: "huru-fleet-board"

    Rectangle {
      anchors.fill: parent
      color: root.surface
    }

    Item {
      id: keyCatcher
      anchors.fill: parent
      focus: true
      Keys.onEscapePressed: root.dismiss()

      Item {
        id: board
        anchors.fill: parent
        anchors.margins: Style.space(11)

        // The console frame.
        Rectangle {
          anchors.fill: parent
          color: "transparent"
          border.width: 1
          border.color: Qt.rgba(root.ink.r, root.ink.g, root.ink.b, 0.28)
          radius: 0
        }

        Column {
          id: boardColumn
          anchors.fill: parent
          anchors.margins: Style.space(11)
          spacing: Style.space(9)

          readonly property real fluid: Math.max(0, height - headerRow.height - ribbon.height - Style.space(9) * 4)

          // ---- header strip
          Item {
            id: headerRow
            width: parent.width
            height: Style.space(26)

            Row {
              anchors.left: parent.left
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(9)

              Text {
                textFormat: Text.PlainText
                anchors.verticalCenter: parent.verticalCenter
                text: "\u258C"
                color: root.accentInk
                font.family: Style.font.family
                font.pixelSize: Style.font.heading
              }
              // The wordmark, set in the user's own HuruPixel face -- the em
              // dash included. Size snapped to a multiple of 8: the face's
              // stems are eighths of an em, so 24px draws crisp 3px stems.
              Text {
                id: wordmark
                textFormat: Text.PlainText
                anchors.verticalCenter: parent.verticalCenter
                text: "HURU\u2014FLEET"
                color: root.ink
                font.family: root.pixelFamily
                font.pixelSize: wordmark.glyphSize
                font.letterSpacing: Math.round(wordmark.glyphSize * 0.16)

                readonly property int glyphSize: Math.max(8, Math.round(Style.font.heading / 8) * 8)
              }
              Text {
                textFormat: Text.PlainText
                anchors.verticalCenter: parent.verticalCenter
                text: "\u2502"
                color: Qt.rgba(root.ink.r, root.ink.g, root.ink.b, 0.3)
                font.family: Style.font.family
                font.pixelSize: Style.font.heading
              }
              Text {
                textFormat: Text.PlainText
                anchors.verticalCenter: parent.verticalCenter
                text: root.summaryLine
                color: root.stagedCount > 0 ? root.warnInk : root.ink
                font.family: Style.font.family
                font.pixelSize: Style.font.subtitle
                font.bold: true
                font.letterSpacing: 2
              }
            }

            // The flavour line, centred in the masthead.
            Text {
              id: phraseLabel
              textFormat: Text.PlainText
              anchors.horizontalCenter: parent.horizontalCenter
              anchors.verticalCenter: parent.verticalCenter
              text: root.phraseText
              color: root.faintInk
              font.family: Style.font.family
              font.pixelSize: Style.font.caption
              font.letterSpacing: 3
              opacity: 1.0
            }

            Row {
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(12)

              Text {
                textFormat: Text.PlainText
                anchors.verticalCenter: parent.verticalCenter
                text: root.dateText()
                color: root.dimInk
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
                font.letterSpacing: 2
              }
              Text {
                textFormat: Text.PlainText
                anchors.verticalCenter: parent.verticalCenter
                text: root.clockText()
                color: root.ink
                font.family: Style.font.family
                font.pixelSize: Style.font.body
                font.bold: true
                font.letterSpacing: 1
              }
              Text {
                textFormat: Text.PlainText
                anchors.verticalCenter: parent.verticalCenter
                text: "ESC"
                color: root.faintInk
                font.family: Style.font.family
                font.pixelSize: Style.font.caption
                font.letterSpacing: 1

                TapHandler { onTapped: root.dismiss() }
                HoverHandler { cursorShape: Qt.PointingHandCursor }
              }
            }
          }

          // ---- accent ribbon
          Rectangle {
            id: ribbon
            width: parent.width
            height: Math.max(1, Style.space(2))
            gradient: Gradient {
              orientation: Gradient.Horizontal
              GradientStop { position: 0.0; color: root.accentInk }
              GradientStop { position: 0.5; color: Qt.rgba(root.accentInk.r, root.accentInk.g, root.accentInk.b, 0.3) }
              GradientStop { position: 1.0; color: Qt.rgba(root.accentInk.r, root.accentInk.g, root.accentInk.b, 0.0) }
            }
          }

          // ---- band 1: one card per box
          Item {
            id: heroBand
            width: parent.width
            height: Math.round(boardColumn.fluid * root.heroWeight)

            Row {
              anchors.fill: parent
              spacing: Style.space(9)

              Repeater {
                model: root.fleet

                BoxCard {
                  required property var modelData
                  box: modelData
                  height: heroBand.height
                  width: (heroBand.width - Style.space(9) * Math.max(0, root.fleet.length - 1)) / Math.max(1, root.fleet.length)
                }
              }
            }
          }

          // ---- band 2: pressure by box
          Item {
            id: pressureBand
            width: parent.width
            height: Math.round(boardColumn.fluid * root.pressureWeight)

            PanelFrame {
              anchors.fill: parent
              title: "PRESSURE"
              summary: root.pressureSummary

              Column {
                id: pressureColumn
                anchors.fill: parent
                anchors.margins: Style.space(10)
                anchors.topMargin: Style.space(26)
                spacing: 0

                readonly property real rowHeight: height / Math.max(1, root.fleet.length + 1)

                TableRow {
                  width: parent.width
                  height: pressureColumn.rowHeight
                  cells: root.pressureHeading
                  heading: true
                }

                Repeater {
                  model: root.pressureTable

                  TableRow {
                    required property var modelData
                    width: parent.width
                    height: pressureColumn.rowHeight
                    cells: modelData
                  }
                }
              }
            }
          }

          // ---- band 3: the tables
          Item {
            id: tablesBand
            width: parent.width
            height: Math.max(0, boardColumn.fluid - heroBand.height - pressureBand.height)

            Row {
              anchors.fill: parent
              spacing: Style.space(9)

              PanelFrame {
                id: deployPanel
                width: Math.round((tablesBand.width - Style.space(9)) * 0.55)
                height: tablesBand.height
                title: "IMAGE \u2014 DEPLOYMENTS"

                Column {
                  id: deployColumn
                  anchors.fill: parent
                  anchors.margins: Style.space(10)
                  anchors.topMargin: Style.space(26)
                  spacing: 0

                  readonly property real rowHeight: height / Math.max(1, root.fleet.length + 1)

                  TableRow {
                    width: parent.width
                    height: deployColumn.rowHeight
                    cells: root.deployHeading
                    heading: true
                  }

                  Repeater {
                    model: root.deployTable

                    TableRow {
                      required property var modelData
                      width: parent.width
                      height: deployColumn.rowHeight
                      cells: modelData
                    }
                  }
                }
              }

              PanelFrame {
                id: netPanel
                width: tablesBand.width - deployPanel.width - Style.space(9)
                height: tablesBand.height
                title: "NETWORK"

                Column {
                  id: netColumn
                  anchors.fill: parent
                  anchors.margins: Style.space(10)
                  anchors.topMargin: Style.space(26)
                  spacing: 0

                  readonly property real rowHeight: height / Math.max(1, root.fleet.length + 1)

                  TableRow {
                    width: parent.width
                    height: netColumn.rowHeight
                    cells: root.netHeading
                    heading: true
                  }

                  Repeater {
                    model: root.netTable

                    TableRow {
                      required property var modelData
                      width: parent.width
                      height: netColumn.rowHeight
                      cells: modelData
                    }
                  }
                }
              }
            }
          }
        }
      }
    }

    // ---- nothing to show yet
    Text {
      textFormat: Text.PlainText
      visible: !root.hasData
      anchors.centerIn: parent
      text: root.loadError !== "" ? root.loadError : "ACQUIRING FLEET\u2026"
      color: root.dimInk
      font.family: Style.font.family
      font.pixelSize: Style.font.subtitle
      font.letterSpacing: 3
    }
  }

  // ==========================================================================
  // Retro console pieces. Theme colours only, so a theme switch re-tints the
  // whole board.

  // A hairline-framed panel with a letter-spaced title and an optional
  // right-aligned summary on the same line.
  component PanelFrame: Rectangle {
    id: frame
    property string title: ""
    property string summary: ""

    // A card whose content is a touch too tall for its band must clip at the
    // frame, never spill over the panel below it.
    clip: true
    color: "transparent"
    border.width: 1
    border.color: Qt.rgba(root.ink.r, root.ink.g, root.ink.b, 0.22)
    radius: 0

    Text {
      textFormat: Text.PlainText
      anchors.left: parent.left
      anchors.top: parent.top
      anchors.margins: Style.space(9)
      text: frame.title
      color: root.dimInk
      font.family: Style.font.family
      font.pixelSize: Style.font.caption
      font.bold: true
      font.letterSpacing: 3
    }

    Text {
      textFormat: Text.PlainText
      visible: frame.summary !== ""
      anchors.right: parent.right
      anchors.top: parent.top
      anchors.margins: Style.space(9)
      text: frame.summary
      color: root.faintInk
      font.family: Style.font.family
      font.pixelSize: Style.font.caption
      font.letterSpacing: 1
    }
  }

  // One box, as a card. Big temperature, uptime, load, swap, memory and /var
  // gauges, network, and the image it is booted into.
  component BoxCard: PanelFrame {
    id: card
    property var box: null

    readonly property var b: card.box || ({})

    title: root.upper(card.b.name || "?")
    summary: card.b.role ? root.upper(card.b.role) : (card.b.reachable ? "" : "ASLEEP?")

    Column {
      id: cardColumn
      anchors.fill: parent
      anchors.margins: Style.space(10)
      anchors.topMargin: Style.space(26)
      spacing: Style.space(5)

      // status dot + big temperature (or an OFFLINE mark)
      Row {
        width: parent.width
        spacing: Style.space(10)

        Rectangle {
          anchors.verticalCenter: parent.verticalCenter
          width: Style.space(9)
          height: width
          radius: width / 2
          color: root.statusColor(root.statusOf(card.b))
        }

        Item {
          visible: card.b.reachable
          width: bigTemp.width + Style.space(4) + bigUnit.width
          height: bigTemp.implicitHeight

          Text {
            id: bigTemp
            textFormat: Text.PlainText
            anchors.left: parent.left
            anchors.top: parent.top
            text: card.b.temp_c === null || card.b.temp_c === undefined ? "\u2014" : String(Math.round(card.b.temp_c))
            color: root.tempColor(card.b.temp_c)
            font.family: Style.font.family
            font.pixelSize: Math.round(Style.font.displayLarge * 1.3)
            font.bold: true
          }
          Text {
            id: bigUnit
            textFormat: Text.PlainText
            anchors.left: bigTemp.right
            anchors.leftMargin: Style.space(3)
            anchors.top: parent.top
            anchors.topMargin: Style.space(8)
            text: "\u00b0C"
            color: root.tempColor(card.b.temp_c)
            font.family: Style.font.family
            font.pixelSize: Style.font.heading
            font.bold: true
          }
        }

        Text {
          textFormat: Text.PlainText
          visible: !card.b.reachable
          anchors.verticalCenter: parent.verticalCenter
          text: "OFFLINE"
          color: root.faintInk
          font.family: Style.font.family
          font.pixelSize: Style.font.subtitle
          font.bold: true
          font.letterSpacing: 3
        }
      }

      // the reached-box body
      Column {
        width: parent.width
        spacing: Style.space(4)
        visible: card.b.reachable

        Text {
          textFormat: Text.PlainText
          width: parent.width
          text: "UP " + root.shortUptime(card.b.uptime)
          color: root.accentInk
          font.family: Style.font.family
          font.pixelSize: Style.font.body
          font.letterSpacing: 3
          elide: Text.ElideRight
        }

        Rectangle {
          width: parent.width
          height: Math.max(1, Style.spacing.hairline)
          color: root.ink
          opacity: 0.18
        }

        Column {
          width: parent.width
          spacing: Style.space(3)

          StatPair {
            width: parent.width
            items: [
              { label: "LOAD", value: card.b.load ? String(card.b.load).split(/\s+/)[0] : "" },
              { label: "SWAP", value: String(card.b.swap || "") }
            ]
          }
          StatPair {
            width: parent.width
            items: [
              { label: "MEM", value: root.gbText(root.memInfo(card.b).used) + "/" + root.gbText(root.memInfo(card.b).total) + " GB" },
              { label: "NPROC", value: String(card.b.nproc || "") }
            ]
          }
        }

        TickScale {
          width: parent.width
          label: "MEM"
          value: root.numOr(root.memInfo(card.b).pct, 0)
          maxValue: 100
          stops: [50, 80, 90]
          tailLabel: root.numOr(root.memInfo(card.b).pct, 0) + "%"
        }

        TickScale {
          width: parent.width
          label: "/VAR"
          value: root.varInfo(card.b).pct
          maxValue: 100
          stops: [50, 80, 90]
          tailLabel: root.varInfo(card.b).used + "/" + root.varInfo(card.b).total
        }
      }

      // offline explanation
      Text {
        textFormat: Text.PlainText
        visible: !card.b.reachable
        width: parent.width
        text: root.shortErr(card.b)
        color: root.faintInk
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
        elide: Text.ElideRight
      }

      // network line (reached boxes)
      Text {
        textFormat: Text.PlainText
        visible: card.b.reachable
        width: parent.width
        text: String(card.b.ip || "").replace(/\/\d+$/, "")
          + (card.b.iface ? "  " + card.b.iface : "")
          + (card.b.wifi && card.b.wifi.ssid ? "  " + card.b.wifi.ssid + " " + card.b.wifi.signal + "%" : "")
        color: root.faintInk
        font.family: Style.font.family
        font.pixelSize: Style.font.caption
        elide: Text.ElideRight
      }

      // the image it is booted into
      Text {
        textFormat: Text.PlainText
        visible: card.b.reachable
        width: parent.width
        text: root.imgTag((card.b.ostree || {}).booted ? (card.b.ostree.booted || {}).version : "")
          + "  @" + root.digestShort((card.b.ostree || {}).booted ? (card.b.ostree.booted || {}).digest : "")
        color: root.accentInk
        font.family: Style.font.family
        font.pixelSize: Style.font.bodySmall
        elide: Text.ElideRight
      }

      // staged badge (rollback lives in the deployments table below)
      Text {
        textFormat: Text.PlainText
        visible: card.b.reachable && (card.b.ostree || {}).staged && (card.b.ostree.staged || {}).version
        width: parent.width
        text: "\u25b2 STAGED " + root.imgTag(((card.b.ostree || {}).staged || {}).version) + " \u2014 REBOOT"
        color: root.warnInk
        font.family: Style.font.family
        font.pixelSize: Style.font.bodySmall
        font.bold: true
        elide: Text.ElideRight
      }
    }
  }

  // Two read-outs side by side, each half the row.
  component StatPair: Row {
    id: pair
    property var items: []

    width: parent.width
    spacing: Style.space(6)

    Repeater {
      model: pair.items

      StatLine {
        required property var modelData
        width: (pair.width - pair.spacing) / 2
        label: modelData.label
        value: modelData.value
      }
    }
  }

  // LABEL .............................. VALUE
  component StatLine: Item {
    id: line
    property string label: ""
    property string value: ""

    width: parent.width
    height: Math.max(labelText.implicitHeight, valueText.implicitHeight) + Style.space(2)

    Text {
      id: labelText
      textFormat: Text.PlainText
      anchors.left: parent.left
      anchors.verticalCenter: parent.verticalCenter
      text: line.label
      color: root.faintInk
      font.family: Style.font.family
      font.pixelSize: Style.font.caption
      font.letterSpacing: 2
    }

    Text {
      id: valueText
      textFormat: Text.PlainText
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      text: line.value
      color: root.ink
      font.family: Style.font.family
      font.pixelSize: Style.font.body
      font.bold: true
    }
  }

  // A 0..maxValue scale with tick stops and a marker at `value`.
  component TickScale: Item {
    id: gauge
    property string label: ""
    property real value: 0
    property real maxValue: 100
    property var stops: []
    property string tailLabel: ""

    width: parent.width
    height: Math.max(labelText.implicitHeight, tailText.implicitHeight, track.height) + Style.space(2)

    Text {
      id: labelText
      textFormat: Text.PlainText
      anchors.left: parent.left
      anchors.verticalCenter: parent.verticalCenter
      text: gauge.label
      color: root.faintInk
      font.family: Style.font.family
      font.pixelSize: Style.font.caption
      font.letterSpacing: 2
    }

    Text {
      id: tailText
      textFormat: Text.PlainText
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      text: gauge.tailLabel
      color: root.faintInk
      font.family: Style.font.family
      font.pixelSize: Style.font.caption
    }

    Rectangle {
      id: track
      anchors.left: labelText.right
      anchors.leftMargin: Style.space(8)
      anchors.right: tailText.left
      anchors.rightMargin: Style.space(8)
      anchors.verticalCenter: parent.verticalCenter
      height: Math.max(1, Style.spacing.hairline)
      color: root.ink
      opacity: 0.3
    }

    Repeater {
      model: gauge.stops

      Rectangle {
        required property var modelData
        anchors.verticalCenter: track.verticalCenter
        x: track.x + track.width * (modelData / Math.max(0.001, gauge.maxValue)) - width / 2
        width: Math.max(1, Style.spacing.hairline)
        height: Style.space(6)
        color: root.ink
        opacity: 0.45
      }
    }

    Rectangle {
      anchors.verticalCenter: track.verticalCenter
      x: track.x + track.width * Math.max(0, Math.min(1, gauge.value / Math.max(0.001, gauge.maxValue))) - width / 2
      width: Style.space(4)
      height: Style.space(10)
      color: gauge.value >= 90 ? root.warnInk : root.accentInk
    }
  }

  // One table line: text cells, or a range/probability bar cell. Column
  // geometry comes from each cell's own width fraction.
  component TableRow: Item {
    id: row
    property var cells: []
    property bool heading: false
    property real cellGap: Style.space(5)

    width: parent.width
    height: Style.space(16)

    readonly property var offsets: root.columnOffsets(row.cells)

    Rectangle {
      visible: row.heading
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.bottom: parent.bottom
      height: Math.max(1, Style.spacing.hairline)
      color: root.ink
      opacity: 0.22
    }

    Repeater {
      model: row.cells

      Item {
        id: cellItem
        required property var modelData
        required property int index

        readonly property var cell: modelData

        x: Math.round(row.offsets[index] * row.width)
        width: Math.round((cell.w === undefined ? 0 : cell.w) * row.width)
        height: row.height

        Text {
          visible: cellItem.cell.bar === undefined
          textFormat: Text.PlainText
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.rightMargin: row.cellGap
          anchors.verticalCenter: parent.verticalCenter
          text: cellItem.cell.text === undefined ? "" : String(cellItem.cell.text)
          elide: Text.ElideRight
          horizontalAlignment: cellItem.cell.align === "right" ? Text.AlignRight : Text.AlignLeft
          color: cellItem.cell.color !== undefined
            ? cellItem.cell.color
            : (row.heading ? root.faintInk : root.ink)
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
          font.bold: cellItem.cell.bold === true || row.heading
          font.letterSpacing: row.heading ? 2 : 0
        }

        Rectangle {
          id: cellBar
          visible: cellItem.cell.bar !== undefined
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.rightMargin: row.cellGap
          anchors.verticalCenter: parent.verticalCenter
          height: Math.max(2, Math.round(row.height * 0.44))
          color: "transparent"
          border.width: cellItem.cell.bar !== undefined && cellItem.cell.bar.trough ? 1 : 0
          border.color: Qt.rgba(root.ink.r, root.ink.g, root.ink.b, 0.18)
          radius: 0

          Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            x: 1 + (cellItem.cell.bar === undefined ? 0 : cellItem.cell.bar.start) * Math.max(0, cellBar.width - 2)
            width: Math.max(2, ((cellItem.cell.bar === undefined ? 0 : cellItem.cell.bar.end) - (cellItem.cell.bar === undefined ? 0 : cellItem.cell.bar.start)) * Math.max(0, cellBar.width - 2))
            height: Math.max(2, cellBar.height - 2)
            radius: 0
            color: cellItem.cell.bar === undefined ? root.ink : cellItem.cell.bar.color
            opacity: 0.92
          }
        }
      }
    }
  }
}
