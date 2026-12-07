pragma ComponentBehavior: Bound
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import QtQuick
import qs.Commons
import "HintModel.js" as HintModel

// Keyboard-driven pointer overlay.
//
// Hint flow: first letter picks a row, second a column. The chosen cell
// then splits into a keyboard-shaped block of single-letter subcells and a
// third letter resolves the exact point, moves the pointer, and clicks.
// Arrow keys move a highlight instead; Enter drills in and clicks.
//
// Settings live in ~/.config/omarchy/mouseless.json and every one of them
// can be changed from the settings card (`?`).
Item {
  id: root

  property var shell: null
  property var manifest: null

  property bool opened: false
  // The one screen the overlay opens on: the screen under the pointer when it
  // opens there, otherwise Hyprland's focused monitor. Every other screen's
  // panel stays hidden and inert, so one label can only match one target.
  property var activeScreen: null
  property string mode: "hint"
  property bool settingsOpen: false
  // Scroll mode lives in a Hyprland submap: the overlay closes (an exclusive
  // keyboard layer also captures every pointer event on Hyprland, so nothing
  // could scroll underneath it) and the submap's binds drive wlrctl. This flag
  // mirrors Hyprland's submap event and only shows the hint pill.
  property bool scrollMode: false
  readonly property string submapName: "mouseless-scroll"

  // ---- persisted settings (see HintModel.defaultSettings) ----
  property var settings: HintModel.defaultSettings()
  readonly property int cell: settings.cell
  readonly property string labelSet: settings.labels
  readonly property bool finePass: settings.finePass
  readonly property int fineRows: settings.fineRows
  readonly property bool thirdLevel: settings.thirdLevel
  readonly property real dim: settings.dim
  readonly property bool statusBar: settings.statusBar
  readonly property bool startAtPointer: settings.startAtPointer
  readonly property string rowChars: HintModel.LABEL_SETS[labelSet].rows
  readonly property string colChars: HintModel.LABEL_SETS[labelSet].cols
  readonly property int minCell: 24
  readonly property int maxCell: 200
  property string settingsPath: Quickshell.env("HOME") + "/.config/omarchy/mouseless.json"

  // Keys typed so far, and the resolved target (global px) once complete.
  property string typed: ""
  property var target: null
  readonly property string coarseTyped: typed.slice(0, 2)
  readonly property bool coarseDone: typed.length >= 2
  // Third level (4x3 inside a fine subcell) is showing when this is true.
  readonly property bool fineDone: thirdLevel && finePass && typed.length >= 3
  // Action chosen with the final key: "left", "right", "middle", "double",
  // or "none" (move only).
  property string button: "left"
  readonly property int scrollStep: 15

  // Arrow-key highlight: a coarse cell, and a subcell once drilled in.
  property int cursorCol: 0
  property int cursorRow: 0
  property int fineCursor: -1
  property int ultraCursor: -1

  property string fontFamily: Style.font.menuFamily
  property color labelBackground: Color.menu.background
  property color labelText: Color.menu.text
  property color labelBorder: Color.menu.border
  property color matchText: Color.menu.selectedText
  property color scrim: Qt.rgba(Color.menu.scrim.r, Color.menu.scrim.g, Color.menu.scrim.b, root.dim)
  property color rowTint: Qt.rgba(matchText.r, matchText.g, matchText.b, 0.10)

  // ---- settings persistence ----
  FileView {
    id: settingsFile
    path: root.settingsPath
    watchChanges: true
    atomicWrites: true
    printErrors: false
    onLoaded: root.applySettings(text())
    onLoadFailed: root.settings = HintModel.defaultSettings()
  }

  // The config file is the only input the plugin reads from disk. Anything
  // oversized or malformed collapses to the defaults.
  readonly property int maxSettingsBytes: 65536

  function applySettings(raw) {
    var obj = null
    if (typeof raw !== "string" || raw.length > root.maxSettingsBytes) {
      console.warn("mouseless: config too large, using defaults")
    } else {
      try { obj = JSON.parse(raw) } catch (e) { console.warn("mouseless: bad config, using defaults:", e) }
    }
    root.settings = HintModel.sanitizeSettings(obj)
    root.resetSelection()
  }

  function updateSetting(key, value) {
    var next = {}
    for (var k in root.settings) next[k] = root.settings[k]
    next[key] = value
    root.settings = HintModel.sanitizeSettings(next)
    settingsFile.setText(JSON.stringify(root.settings, null, 2) + "\n")
    root.resetSelection()
  }

  function resetSettings() {
    root.settings = HintModel.defaultSettings()
    settingsFile.setText(JSON.stringify(root.settings, null, 2) + "\n")
    root.resetSelection()
  }

  function resetSelection() {
    root.typed = ""
    root.target = null
    root.fineCursor = -1
    root.ultraCursor = -1
  }

  // ---- open / close ----
  function open(payloadJson) {
    var payload = {}
    try { payload = JSON.parse(payloadJson || "{}") || {} } catch (e) {}
    if (payload.mode) root.mode = String(payload.mode)
    root.resetSelection()
    root.settingsOpen = false
    root.activeScreen = root.focusedScreen()
    root.opened = true
    if (root.startAtPointer) cursorProc.running = true
    else root.centreCursor()
  }

  function close() {
    root.opened = false
  }

  function dismiss() {
    root.opened = false
    if (root.shell && typeof root.shell.hide === "function")
      root.shell.hide((root.manifest && root.manifest.id) || "wkuehler.mouseless")
  }

  function toggle() {
    if (root.opened) root.dismiss()
    else root.open("{}")
  }

  // ---- arrow highlight ----
  // Every child process below runs a fixed executable by absolute path with
  // constant or integer-only arguments, is the only instance of its kind at
  // a time, and is killed by a watchdog if it outlives its deadline.
  readonly property string hyprctlBin: "/usr/bin/hyprctl"
  readonly property string wlrctlBin: "/usr/bin/wlrctl"
  readonly property string shBin: "/usr/bin/sh"
  readonly property int childDeadlineMs: 5000

  Process {
    id: cursorProc
    command: [root.hyprctlBin, "cursorpos"]
    onStarted: cursorWatchdog.restart()
    // Only the first line is read, and only its first 64 bytes are parsed.
    stdout: SplitParser {
      onRead: function(line) {
        if (!cursorProc.running) return
        var m = /^\s*(-?\d{1,6}),\s*(-?\d{1,6})/.exec(String(line).slice(0, 64))
        if (m) root.placeCursor(parseInt(m[1], 10), parseInt(m[2], 10))
        else root.centreCursor()
        cursorProc.running = false
      }
    }
    onExited: cursorWatchdog.stop()
  }
  Timer { id: cursorWatchdog; interval: root.childDeadlineMs; onTriggered: { cursorProc.running = false; root.centreCursor() } }

  function placeCursor(x, y) {
    var sc = HintModel.screenAt(Quickshell.screens, x, y)
    if (!sc) { root.centreCursor(); return }
    root.activeScreen = sc
    var g = HintModel.layout(sc.width, sc.height, root.cell, root.rowChars, root.colChars)
    root.cursorCol = Math.floor((x - sc.x) / g.cellW)
    root.cursorRow = Math.floor((y - sc.y) / g.cellH)
  }

  // Hyprland's focused monitor as a Quickshell screen, with the first screen
  // as the fallback before the IPC has answered.
  function focusedScreen() {
    var fm = Hyprland.focusedMonitor
    var screens = Quickshell.screens
    if (fm) {
      for (var i = 0; i < screens.length; i++)
        if (screens[i].name === fm.name) return screens[i]
    }
    return screens.length > 0 ? screens[0] : null
  }

  function centreCursor() {
    var sc = root.activeScreen || root.focusedScreen()
    if (!sc) return
    var g = HintModel.layout(sc.width, sc.height, root.cell, root.rowChars, root.colChars)
    root.cursorCol = Math.floor(g.cols / 2)
    root.cursorRow = Math.floor(g.rows / 2)
  }

  function fineCentre(fine) {
    return fine.cols * Math.floor(fine.rows / 2) + Math.floor(fine.cols / 2)
  }

  function moveCursor(dx, dy, grid, fine) {
    if (root.fineDone) {
      if (root.ultraCursor < 0) root.ultraCursor = 6   // "d"
      var uc = Math.max(0, Math.min(3, root.ultraCursor % 4 + dx))
      var ur = Math.max(0, Math.min(2, Math.floor(root.ultraCursor / 4) + dy))
      root.ultraCursor = ur * 4 + uc
    } else if (root.coarseDone) {
      if (root.fineCursor < 0) root.fineCursor = root.fineCentre(fine)
      var fc = Math.max(0, Math.min(fine.cols - 1, root.fineCursor % fine.cols + dx))
      var fr = Math.max(0, Math.min(fine.rows - 1, Math.floor(root.fineCursor / fine.cols) + dy))
      root.fineCursor = fr * fine.cols + fc
    } else {
      root.typed = ""
      root.cursorCol = Math.max(0, Math.min(grid.cols - 1, root.cursorCol + dx))
      root.cursorRow = Math.max(0, Math.min(grid.rows - 1, root.cursorRow + dy))
    }
  }

  // ---- click ----
  // Letter for a key event, tolerant of Shift (uppercase text) and Ctrl
  // (control characters in event.text). A non-Latin layout (Russian) still
  // presses the physical key under a Latin hint, so the text is mapped back
  // to that key's Latin position.
  function keyChar(event) {
    if (event.key >= Qt.Key_A && event.key <= Qt.Key_Z)
      return String.fromCharCode(event.key).toLowerCase()
    var text = event.text || ""
    return text.length === 1 ? HintModel.latinKey(text.toLowerCase()) : ""
  }

  function buttonFor(event) {
    if (event.modifiers & Qt.AltModifier) return "double"
    if (event.modifiers & Qt.ControlModifier) return "middle"
    if (event.modifiers & Qt.ShiftModifier) return "right"
    return "left"
  }

  function clickCommand(button) {
    var w = root.wlrctlBin
    if (button === "double") return w + " pointer click left && " + w + " pointer click left"
    if (button === "right" || button === "middle") return w + " pointer click " + button
    if (button === "left") return w + " pointer click left"
    return "true"   // "none": move only
  }

  // Warp with the Hyprland dispatcher, then nudge one pixel out and back
  // through the virtual pointer: the warp alone does not update pointer
  // focus, so scroll events would otherwise go nowhere.
  function moveCommand(x, y) {
    x = Math.round(Number(x)); y = Math.round(Number(y))
    if (!isFinite(x) || !isFinite(y)) return "false"
    return root.hyprctlBin + " dispatch 'hl.dsp.cursor.move({x=" + x + ",y=" + y + "})' >/dev/null"
      + " && " + root.wlrctlBin + " pointer move 1 0 && " + root.wlrctlBin + " pointer move -1 0"
  }

  // Move the pointer, drop the overlay, then click once the compositor has
  // unmapped the layer surface so the click reaches the window underneath.
  function act(x, y, button) {
    if (clickProc.running || clickTimer.running) return   // one action at a time
    root.target = { x: x, y: y, button: button }
    clickTimer.button = button
    clickTimer.x = x
    clickTimer.y = y
    root.dismiss()
    clickTimer.restart()
  }

  Timer {
    id: clickTimer
    property string button: "left"
    property int x: 0
    property int y: 0
    interval: 60
    onTriggered: {
      clickProc.command = [root.shBin, "-c", root.moveCommand(x, y) + " && " + root.clickCommand(button)]
      clickProc.running = true
    }
  }

  Process {
    id: clickProc
    onStarted: clickWatchdog.restart()
    onExited: function(code) { clickWatchdog.stop(); if (code !== 0) console.warn("mouseless click exited", code) }
  }
  Timer { id: clickWatchdog; interval: root.childDeadlineMs; onTriggered: clickProc.running = false }

  // Panel-local centre of whatever is currently selected: the highlighted
  // coarse cell, the fine subcell, or the third-level cell.
  function currentPoint(panel) {
    var g = panel.grid, f = panel.fine, u = panel.ultra
    var cellIdx, cx, cy, w, h
    if (root.coarseDone) {
      var row = root.rowChars.indexOf(root.typed.charAt(0)), col = root.colChars.indexOf(root.typed.charAt(1))
      if (row < 0 || col < 0 || row >= g.rows || col >= g.cols) return null
      cx = col * g.cellW; cy = row * g.cellH; w = g.cellW; h = g.cellH
      var fi = root.typed.length >= 3 ? f.keys.indexOf(root.typed.charAt(2)) : root.fineCursor
      if (root.finePass && fi >= 0) {
        cx += (fi % f.cols) * f.subW; cy += Math.floor(fi / f.cols) * f.subH; w = f.subW; h = f.subH
        var ui = root.typed.length >= 4 ? HintModel.ULTRA_KEYS.indexOf(root.typed.charAt(3)) : (root.fineDone ? root.ultraCursor : -1)
        if (ui >= 0) { cx += (ui % 4) * u.w; cy += Math.floor(ui / 4) * u.h; w = u.w; h = u.h }
      }
    } else {
      cx = root.cursorCol * g.cellW; cy = root.cursorRow * g.cellH; w = g.cellW; h = g.cellH
    }
    return { x: Math.round(cx + w / 2), y: Math.round(cy + h / 2) }
  }

  // Lua that defines the scroll submap once per Hyprland Lua state. It runs
  // on every entry so the submap comes back after a Hyprland config reload.
  function submapLua() {
    var st = root.scrollStep
    var wlrctl = root.wlrctlBin
    var binds = [
      ["Up", wlrctl + " pointer scroll -" + st + " 0"], ["Down", wlrctl + " pointer scroll " + st + " 0"],
      ["Left", wlrctl + " pointer scroll 0 -" + st], ["Right", wlrctl + " pointer scroll 0 " + st],
      ["k", wlrctl + " pointer scroll -" + st + " 0"], ["j", wlrctl + " pointer scroll " + st + " 0"],
      ["h", wlrctl + " pointer scroll 0 -" + st], ["l", wlrctl + " pointer scroll 0 " + st],
      ["SHIFT + Up", wlrctl + " pointer scroll -" + st * 4 + " 0"], ["SHIFT + Down", wlrctl + " pointer scroll " + st * 4 + " 0"],
      ["SHIFT + Left", wlrctl + " pointer scroll 0 -" + st * 4], ["SHIFT + Right", wlrctl + " pointer scroll 0 " + st * 4],
      ["SHIFT + k", wlrctl + " pointer scroll -" + st * 4 + " 0"], ["SHIFT + j", wlrctl + " pointer scroll " + st * 4 + " 0"],
      ["Prior", wlrctl + " pointer scroll -" + st * 20 + " 0"], ["Next", wlrctl + " pointer scroll " + st * 20 + " 0"],
      ["Return", wlrctl + " pointer click left"], ["SHIFT + Return", wlrctl + " pointer click right"],
      ["CTRL + Return", wlrctl + " pointer click middle"]
    ]
    // Guarded by a Lua global so repeated entries do not stack duplicate
    // binds. A Hyprland config reload clears both the global and the binds.
    var lua = 'if _G.mouseless_scroll_defined then return end\n'
      + '_G.mouseless_scroll_defined = true\n'
      + 'hl.define_submap("' + root.submapName + '", function()\n'
    for (var i = 0; i < binds.length; i++)
      lua += '  hl.bind("' + binds[i][0] + '", hl.dsp.exec_cmd("' + binds[i][1] + '"), { repeating = true })\n'
    lua += '  hl.bind("Escape", hl.dsp.submap("reset"))\n'
    lua += '  hl.bind("space", hl.dsp.submap("reset"))\n'
    lua += '  hl.bind("Tab", hl.dsp.submap("reset"))\n'
    lua += 'end)'
    return lua
  }

  function enterScrollMode(panel) {
    var p = root.currentPoint(panel)
    if (!p) return
    if (scrollProc.running) return
    // The Lua travels as a positional argument, never interpolated into the
    // shell string.
    scrollProc.command = [root.shBin, "-c",
      root.moveCommand(panel.screen.x + p.x, panel.screen.y + p.y)
      + " && " + root.hyprctlBin + " eval \"$1\" >/dev/null"
      + " && " + root.hyprctlBin + " dispatch 'hl.dsp.submap(\"" + root.submapName + "\")' >/dev/null",
      "mouseless", root.submapLua()]
    scrollProc.running = true
    root.dismiss()
  }

  Process {
    id: scrollProc
    onStarted: scrollWatchdog.restart()
    onExited: function(code) { scrollWatchdog.stop(); if (code !== 0) console.warn("mouseless scroll mode exited", code) }
  }
  Timer { id: scrollWatchdog; interval: root.childDeadlineMs; onTriggered: scrollProc.running = false }

  Component.onDestruction: {
    cursorProc.running = false
    clickProc.running = false
    scrollProc.running = false
    cursorWatchdog.stop(); clickWatchdog.stop(); scrollWatchdog.stop(); clickTimer.stop()
  }

  // Mirror Hyprland's submap so the pill shows exactly while scrolling.
  Connections {
    target: Hyprland
    function onRawEvent(event) {
      if (!event || String(event.name) !== "submap") return
      root.scrollMode = String(event.data || "") === root.submapName
    }
  }

  // ---- keys ----
  // Settings card: one key per setting. Returns true when handled.
  function handleSettingsKey(event) {
    var text = event.text || ""
    if (event.key === Qt.Key_Escape || text === "?") { root.settingsOpen = false; return true }
    if (text === "+" || text === "=") { root.updateSetting("cell", root.cell + 8); return true }
    if (text === "-" || text === "_") { root.updateSetting("cell", root.cell - 8); return true }
    switch (text) {
      case "1": root.updateSetting("labels", root.labelSet === "alphabet" ? "homerow" : "alphabet"); return true
      case "2": root.updateSetting("finePass", !root.finePass); return true
      case "3": root.updateSetting("fineRows", root.fineRows === 3 ? 2 : 3); return true
      case "4": root.updateSetting("dim", HintModel.cycle(HintModel.DIM_STEPS, root.dim)); return true
      case "5": root.updateSetting("statusBar", !root.statusBar); return true
      case "6": root.updateSetting("startAtPointer", !root.startAtPointer); return true
      case "7": root.updateSetting("thirdLevel", !root.thirdLevel); return true
      case "0": root.resetSettings(); return true
    }
    return true   // swallow everything else while the card is open
  }

  // One handler for every screen's window; only the focused one fires.
  // `grid` and `fine` describe the focused screen's layout.
  function handleKey(event, panel) {
    var grid = panel.grid, fine = panel.fine
    if (root.settingsOpen) return root.handleSettingsKey(event)
    var text = event.text || ""
    if (event.key === Qt.Key_Escape) { root.dismiss(); return true }
    if (text === "?") { root.settingsOpen = true; return true }
    if (event.key === Qt.Key_Tab) { root.enterScrollMode(panel); return true }
    if (event.key === Qt.Key_Space) {
      // Move the pointer to the current selection and close without clicking.
      var p = root.currentPoint(panel)
      if (p) root.act(panel.screen.x + p.x, panel.screen.y + p.y, "none")
      return true
    }
    if (event.key === Qt.Key_Backspace) {
      root.typed = root.typed.slice(0, -1)
      root.target = null
      root.fineCursor = -1
      root.ultraCursor = -1
      return true
    }
    if (text === "+" || text === "=") { root.updateSetting("cell", root.cell + 8); return true }
    if (text === "-" || text === "_") { root.updateSetting("cell", root.cell - 8); return true }
    if (root.target) return true
    if (event.key === Qt.Key_Left)  { root.moveCursor(-1, 0, grid, fine); return true }
    if (event.key === Qt.Key_Right) { root.moveCursor(1, 0, grid, fine); return true }
    if (event.key === Qt.Key_Up)    { root.moveCursor(0, -1, grid, fine); return true }
    if (event.key === Qt.Key_Down)  { root.moveCursor(0, 1, grid, fine); return true }
    if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
      root.button = root.buttonFor(event)
      if (root.fineDone) {
        // "\n" means the centre of the fine subcell, i.e. no third-level refinement.
        root.typed += root.ultraCursor < 0 ? "\n" : HintModel.ULTRA_KEYS.charAt(root.ultraCursor)
      } else if (!root.coarseDone) {
        // Drill into the highlighted cell; the fine highlight starts centred.
        root.typed = HintModel.label(root.cursorRow * grid.cols + root.cursorCol, grid.cols, root.rowChars, root.colChars)
        root.fineCursor = root.fineCentre(fine)
      } else {
        if (root.fineCursor < 0) root.fineCursor = root.fineCentre(fine)
        root.typed += fine.keys.charAt(root.fineCursor)
      }
      return true
    }
    var ch = root.keyChar(event)
    if (!ch) return false
    root.button = root.buttonFor(event)
    if (root.fineDone) {
      if (HintModel.ULTRA_KEYS.indexOf(ch) < 0) return false
    } else if (root.coarseDone) {
      if (fine.keys.indexOf(ch) < 0) return false
    } else if (root.typed.length === 0) {
      if (root.rowChars.indexOf(ch) < 0) return false
    } else if (root.colChars.indexOf(ch) < 0) {
      return false
    }
    root.typed += ch
    return true
  }

  // Scroll-mode pill: shown while the Hyprland submap is active. It takes
  // no keyboard focus, so pointer events keep flowing to the app.
  Variants {
    model: Quickshell.screens

    PanelWindow {
      property var modelData
      screen: modelData
      visible: root.scrollMode
      anchors { bottom: true }
      margins { bottom: Style.spacing.lg }
      implicitWidth: pill.implicitWidth + Style.spacing.xl * 2
      implicitHeight: pill.implicitHeight + Style.spacing.md * 2
      color: "transparent"
      WlrLayershell.namespace: "omarchy-mouseless-scroll"
      WlrLayershell.layer: WlrLayer.Overlay
      WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
      exclusionMode: ExclusionMode.Ignore
      mask: Region {}

      Rectangle {
        anchors.fill: parent
        radius: Style.cornerRadius
        color: root.labelBackground
        border.width: 2
        border.color: root.matchText
        Text {
          id: pill
          anchors.centerIn: parent
          font.family: root.fontFamily
              textFormat: Text.PlainText
          font.pixelSize: Style.font.body
          color: root.labelText
          text: "Scroll: arrows or hjkl, Shift = faster, PgUp/PgDn = page   Enter = click (Shift right, Ctrl middle)   Esc/Space/Tab = done"
        }
      }
    }
  }

  Variants {
    model: Quickshell.screens

    PanelWindow {
      id: panel
      property var modelData
      screen: modelData
      // Only one panel is live at a time. Hidden panels still evaluate their
      // bindings, so `panelActive` also gates matching below: otherwise the
      // same label would fire a click on every monitor.
      readonly property bool panelActive: root.activeScreen !== null && panel.screen.name === root.activeScreen.name
      visible: root.opened && panel.panelActive
      anchors { top: true; bottom: true; left: true; right: true }
      color: "transparent"
      WlrLayershell.namespace: "omarchy-mouseless"
      WlrLayershell.layer: WlrLayer.Overlay
      WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
      exclusionMode: ExclusionMode.Ignore

      readonly property var grid: HintModel.layout(panel.width, panel.height, root.cell, root.rowChars, root.colChars)
      readonly property var fine: HintModel.fineLayout(panel.grid.cellW, panel.grid.cellH, root.fineRows)
      readonly property int labelPx: Math.max(9, Math.min(Style.font.display, Math.round(Math.min(panel.grid.cellW, panel.grid.cellH) * 0.42)))
      readonly property var ultra: HintModel.ultraLayout(panel.fine.subW, panel.fine.subH)
      readonly property int finePx: Math.max(8, Math.floor(Math.min(panel.fine.subW, panel.fine.subH) * 0.75))

      Rectangle {
        anchors.fill: parent
        color: root.scrim
      }

      Item {
        id: keys
        anchors.fill: parent
        focus: true
        Keys.onPressed: function(event) {
          if (root.handleKey(event, panel)) event.accepted = true
        }
        Connections {
          target: root
          function onOpenedChanged() { if (root.opened) Qt.callLater(function() { keys.forceActiveFocus() }) }
        }
      }

      Repeater {
        model: panel.grid.count

        delegate: Item {
          id: cellItem
          required property int index
          readonly property int col: index % panel.grid.cols
          readonly property int row: Math.floor(index / panel.grid.cols)
          readonly property string label: HintModel.label(index, panel.grid.cols, root.rowChars, root.colChars)
          readonly property bool candidate: panel.panelActive && (root.typed === "" || label.indexOf(root.coarseTyped) === 0)
          readonly property bool rowPicked: root.typed.length === 1 && candidate
          readonly property bool matched: panel.panelActive && root.coarseDone && label === root.coarseTyped
          readonly property string thirdKey: matched && root.typed.length >= 3 ? root.typed.charAt(2) : ""
          readonly property int fineIndex: thirdKey ? panel.fine.keys.indexOf(thirdKey) : -1
          readonly property string fourthKey: matched && root.typed.length >= 4 ? root.typed.charAt(3) : ""
          readonly property bool highlighted: !root.coarseDone && row === root.cursorRow && col === root.cursorCol

          x: col * panel.grid.cellW
          y: row * panel.grid.cellH
          width: panel.grid.cellW
          height: panel.grid.cellH
          visible: candidate

          // Fine pass off: the second letter clicks the cell centre.
          onMatchedChanged: {
            if (matched && !root.finePass)
              root.act(panel.screen.x + Math.round(x + width / 2), panel.screen.y + Math.round(y + height / 2), root.button)
          }

          onThirdKeyChanged: {
            if (!thirdKey) return
            // Do not read fineIndex here: its binding may not have
            // re-evaluated yet when this handler runs.
            if (root.thirdLevel) return   // wait for the fourth key
            var o = cellItem.subOrigin(thirdKey)
            if (!o) return
            root.act(panel.screen.x + Math.round(o.x + panel.fine.subW / 2), panel.screen.y + Math.round(o.y + panel.fine.subH / 2), root.button)
          }

          onFourthKeyChanged: {
            if (!fourthKey) return
            var o = cellItem.subOrigin(thirdKey)
            if (!o) return
            var px, py
            if (fourthKey === "\n") {
              px = o.x + panel.fine.subW / 2
              py = o.y + panel.fine.subH / 2
            } else {
              var idx = HintModel.ULTRA_KEYS.indexOf(fourthKey)
              if (idx < 0) return
              px = o.x + (idx % 4) * panel.ultra.w + panel.ultra.w / 2
              py = o.y + Math.floor(idx / 4) * panel.ultra.h + panel.ultra.h / 2
            }
            root.act(panel.screen.x + Math.round(px), panel.screen.y + Math.round(py), root.button)
          }

          // Top-left corner (in panel px) of the fine subcell for a fine key.
          function subOrigin(key) {
            var idx = panel.fine.keys.indexOf(key)
            if (idx < 0) return null
            return { x: cellItem.x + (idx % panel.fine.cols) * panel.fine.subW,
                     y: cellItem.y + Math.floor(idx / panel.fine.cols) * panel.fine.subH }
          }

          Rectangle {
            anchors.fill: parent
            visible: !cellItem.matched
            color: cellItem.highlighted || cellItem.rowPicked ? root.rowTint : "transparent"
            border.width: cellItem.highlighted ? 2 : 1
            border.color: cellItem.highlighted ? root.matchText : Qt.rgba(root.labelBorder.r, root.labelBorder.g, root.labelBorder.b, 0.18)
          }

          // Coarse label, hidden once this cell splits into subcells.
          Rectangle {
            visible: !cellItem.matched
            anchors.centerIn: parent
            width: labelText.implicitWidth + Math.round(panel.labelPx * 0.5)
            height: labelText.implicitHeight + Math.round(panel.labelPx * 0.2)
            radius: Style.cornerRadius
            color: root.labelBackground
            border.width: 1
            border.color: cellItem.highlighted ? root.matchText : root.labelBorder

            Text {
              id: labelText
              anchors.centerIn: parent
              font.family: root.fontFamily
              textFormat: Text.PlainText
              font.pixelSize: panel.labelPx
              font.bold: true
              color: root.labelText
              text: cellItem.label
            }
          }

          // Fine pass: keyboard-shaped single-letter subcells drawn at real
          // size inside the cell, see-through so the target stays visible.
          Repeater {
            model: cellItem.matched && root.finePass ? panel.fine.count : 0

            delegate: Item {
              id: sub
              required property int index
              readonly property bool picked: cellItem.fineIndex === index
              readonly property bool cursor: cellItem.fineIndex < 0 && root.fineCursor === index
              x: (index % panel.fine.cols) * panel.fine.subW
              y: Math.floor(index / panel.fine.cols) * panel.fine.subH
              width: panel.fine.subW
              height: panel.fine.subH
              visible: cellItem.fineIndex < 0 || sub.picked
              z: 2

              Rectangle {
                anchors.fill: parent
                color: sub.picked ? Qt.rgba(root.matchText.r, root.matchText.g, root.matchText.b, root.thirdLevel ? 0.12 : 0.35)
                     : (sub.cursor ? Qt.rgba(root.matchText.r, root.matchText.g, root.matchText.b, 0.18) : "transparent")
                border.width: sub.cursor ? 2 : 1
                border.color: root.matchText
              }

              Text {
                visible: !(sub.picked && root.thirdLevel)
                anchors.centerIn: parent
                font.family: root.fontFamily
              textFormat: Text.PlainText
                font.pixelSize: panel.finePx
                font.bold: true
                color: root.matchText
                style: Text.Outline
                styleColor: root.labelBackground
                text: HintModel.fineLabel(sub.index, panel.fine)
              }

              // Third level: unlabeled 4x3 keyed qwer/asdf/zxcv. Lines are
              // skipped when the cells would be too small to read as a grid.
              Repeater {
                model: sub.picked && root.thirdLevel && !cellItem.fourthKey && panel.ultra.w >= 3 && panel.ultra.h >= 3 ? 12 : 0
                delegate: Rectangle {
                  required property int index
                  x: (index % 4) * panel.ultra.w
                  y: Math.floor(index / 4) * panel.ultra.h
                  width: panel.ultra.w
                  height: panel.ultra.h
                  color: root.ultraCursor === index ? Qt.rgba(root.matchText.r, root.matchText.g, root.matchText.b, 0.45) : "transparent"
                  border.width: 1
                  border.color: Qt.rgba(root.matchText.r, root.matchText.g, root.matchText.b, 0.7)
                }
              }
            }
          }
        }
      }

      // Status strip.
      Rectangle {
        visible: root.statusBar && !root.settingsOpen
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: Style.spacing.lg
        width: status.implicitWidth + Style.spacing.xl * 2
        height: status.implicitHeight + Style.spacing.md * 2
        radius: Style.cornerRadius
        color: root.labelBackground
        border.width: 1
        border.color: root.labelBorder

        Text {
          id: status
          anchors.centerIn: parent
          font.family: root.fontFamily
              textFormat: Text.PlainText
          font.pixelSize: Style.font.body
          color: root.labelText
          text: {
            var g = panel.grid, f = panel.fine
            return "grid " + g.cols + "x" + g.rows + " (" + Math.round(g.cellW) + "x" + Math.round(g.cellH) + "px)"
              + (root.finePass ? "   fine " + f.cols + "x" + f.rows + " (" + Math.round(f.subW) + "x" + Math.round(f.subH) + "px)" : "   fine off")
              + (root.finePass && root.thirdLevel ? "   third 4x3 (" + Math.round(panel.ultra.w) + "x" + Math.round(panel.ultra.h) + "px)" : "")
              + "   typed: " + (root.typed || "-")
              + "   letters or arrows+Enter; Shift=right, Ctrl=middle, Alt=double; Space=move only; Tab=scroll; ? settings; Esc closes"
          }
        }
      }

      // Settings card. Every persisted setting is editable here.
      Rectangle {
        visible: root.settingsOpen
        anchors.centerIn: parent
        width: settingsCol.implicitWidth + Style.spacing.huge * 2
        height: settingsCol.implicitHeight + Style.spacing.huge * 2
        radius: Style.cornerRadius
        color: root.labelBackground
        border.width: 2
        border.color: root.matchText
        z: 10

        Column {
          id: settingsCol
          anchors.centerIn: parent
          spacing: Style.spacing.sm

          Text {
            font.family: root.fontFamily; textFormat: Text.PlainText; font.pixelSize: Style.font.heading; font.bold: true
            color: root.matchText; text: "Mouseless settings"
          }
          Text {
            font.family: root.fontFamily; textFormat: Text.PlainText; font.pixelSize: Style.font.bodySmall; color: root.labelText
            opacity: 0.7; text: root.settingsPath
          }
          Item { width: 1; height: Style.spacing.sm }

          Repeater {
            model: [
              { key: "+ / -", name: "Grid cell size", value: root.cell + "px  (" + panel.grid.cols + "x" + panel.grid.rows + " on this screen)" },
              { key: "1", name: "Label keys", value: root.labelSet === "alphabet" ? "a-z rows x a-z columns (26x26 max)" : "home row asdfghjkl; x top row qwertyuiop (10x10)" },
              { key: "2", name: "Fine pass", value: root.finePass ? "on (third key refines inside the cell)" : "off (second key clicks the cell centre)" },
              { key: "3", name: "Fine block rows", value: root.fineRows + " (" + panel.fine.cols + "x" + panel.fine.rows + " here)" },
              { key: "4", name: "Background dim", value: Math.round(root.dim * 100) + "%" },
              { key: "5", name: "Status bar", value: root.statusBar ? "shown" : "hidden" },
              { key: "6", name: "Arrow highlight starts", value: root.startAtPointer ? "under the pointer" : "at screen centre" },
              { key: "7", name: "Third level", value: root.thirdLevel ? "on (4x3 qwer/asdf/zxcv inside the subcell, " + Math.round(panel.ultra.w) + "x" + Math.round(panel.ultra.h) + "px)" : "off" },
              { key: "0", name: "Reset to defaults", value: "" }
            ]
            delegate: Row {
              required property var modelData
              spacing: Style.spacing.lg
              Rectangle {
                width: Style.space(56); height: keyText.implicitHeight + Style.spacing.xs * 2
                radius: Style.cornerRadius; color: "transparent"
                border.width: 1; border.color: root.matchText
                Text {
                  id: keyText; anchors.centerIn: parent
                  font.family: root.fontFamily; textFormat: Text.PlainText; font.pixelSize: Style.font.body; font.bold: true
                  color: root.matchText; text: modelData.key
                }
              }
              Text {
                width: Style.space(180); anchors.verticalCenter: parent.verticalCenter
                font.family: root.fontFamily; textFormat: Text.PlainText; font.pixelSize: Style.font.body; color: root.labelText
                text: modelData.name
              }
              Text {
                anchors.verticalCenter: parent.verticalCenter
                font.family: root.fontFamily; textFormat: Text.PlainText; font.pixelSize: Style.font.body; color: root.labelText
                opacity: 0.8; text: modelData.value
              }
            }
          }

          Item { width: 1; height: Style.spacing.sm }
          Text {
            font.family: root.fontFamily; textFormat: Text.PlainText; font.pixelSize: Style.font.bodySmall; color: root.labelText
            opacity: 0.7; text: "Changes save immediately.  ? or Esc closes this card."
          }
        }
      }
    }
  }
}
