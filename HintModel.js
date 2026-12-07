.pragma library
// Pure grid math for hint mode. No Qt imports so it runs under node for tests.

// Coarse labels are row-major: first char from rowChars, second from colChars.
function label(index, cols, rowChars, colChars) {
  var row = Math.floor(index / cols)
  var col = index % cols
  return rowChars.charAt(row) + colChars.charAt(col)
}

// Densest grid whose cells are at least `cell` px on each axis, capped by the
// label alphabets. Cells stretch to fill the screen exactly.
function layout(width, height, cell, rowChars, colChars) {
  cell = Math.max(1, cell)
  var cols = Math.max(1, Math.min(colChars.length, Math.floor(width / cell)))
  var rows = Math.max(1, Math.min(rowChars.length, Math.floor(height / cell)))
  return { cols: cols, rows: rows, count: cols * rows, cellW: width / cols, cellH: height / rows }
}

// Screen containing a global point, or null. Screens and the pointer share
// one global coordinate space.
function screenAt(screens, x, y) {
  for (var i = 0; i < screens.length; i++) {
    var s = screens[i]
    if (x >= s.x && y >= s.y && x < s.x + s.width && y < s.y + s.height) return s
  }
  return null
}

// Hint labels are always Latin, but the key producing them can be in another
// layout. These are the standard ЙЦУКЕН letters in keyboard order, paired with
// the Latin key at the same physical position.
var CYRILLIC_KEYS = "йцукенгшщзхъфывапролджэячсмитьбюё"
var LATIN_KEYS = "qwertyuiop[]asdfghjkl;'zxcvbnm,.`"

function latinKey(ch) {
  var i = CYRILLIC_KEYS.indexOf(ch)
  return i < 0 ? ch : LATIN_KEYS.charAt(i)
}

// Fine pass: one coarse cell splits into a keyboard-shaped block of single
// letter subcells, `rows` deep from the top (q-row, a-row, z-row) and as many
// columns as keeps the subcells roughly square, at most ten.
var KEY_ROWS = ["qwertyuiop", "asdfghjkl;", "zxcvbnm,./"]

function fineLayout(cellW, cellH, rows) {
  rows = Math.max(1, Math.min(KEY_ROWS.length, rows || 3))
  var cols = Math.max(1, Math.min(10, Math.round(cellW / cellH * rows)))
  var keys = ""
  for (var r = 0; r < rows; r++) keys += KEY_ROWS[r].slice(0, cols)
  return { cols: cols, rows: rows, count: cols * rows, keys: keys, subW: cellW / cols, subH: cellH / rows }
}

function fineLabel(index, fine) {
  return fine.keys.charAt(index)
}

// Optional third level: one fine subcell splits into an unlabeled 4x3 block
// keyed like the left hand block of the keyboard.
var ULTRA_KEYS = "qwerasdfzxcv"

function ultraLayout(subW, subH) {
  return { cols: 4, rows: 3, count: 12, keys: ULTRA_KEYS, w: subW / 4, h: subH / 3 }
}

// Settings persisted to the config file. Every key here can be changed from
// the overlay's settings card.
var LABEL_SETS = {
  alphabet: { rows: "abcdefghijklmnopqrstuvwxyz", cols: "abcdefghijklmnopqrstuvwxyz" },
  homerow:  { rows: "asdfghjkl;", cols: "qwertyuiop" }
}
var DIM_STEPS = [0, 0.25, 0.5]

function defaultSettings() {
  return { cell: 40, labels: "alphabet", finePass: true, fineRows: 3, thirdLevel: false, dim: 0.25, statusBar: true, startAtPointer: true }
}

// Merge a parsed config object over the defaults, dropping anything invalid.
function sanitizeSettings(obj) {
  var d = defaultSettings()
  if (!obj || typeof obj !== "object") return d
  if (typeof obj.cell === "number" && isFinite(obj.cell)) d.cell = Math.max(24, Math.min(200, Math.round(obj.cell)))
  if (LABEL_SETS[obj.labels]) d.labels = obj.labels
  if (typeof obj.finePass === "boolean") d.finePass = obj.finePass
  if (obj.fineRows === 2 || obj.fineRows === 3) d.fineRows = obj.fineRows
  if (typeof obj.thirdLevel === "boolean") d.thirdLevel = obj.thirdLevel
  if (DIM_STEPS.indexOf(obj.dim) >= 0) d.dim = obj.dim
  if (typeof obj.statusBar === "boolean") d.statusBar = obj.statusBar
  if (typeof obj.startAtPointer === "boolean") d.startAtPointer = obj.startAtPointer
  return d
}

function cycle(list, value) {
  var i = list.indexOf(value)
  return list[(i + 1) % list.length]
}

if (typeof module !== "undefined") module.exports = {
  label: label, layout: layout, screenAt: screenAt, latinKey: latinKey,
  CYRILLIC_KEYS: CYRILLIC_KEYS, LATIN_KEYS: LATIN_KEYS,
  fineLayout: fineLayout, fineLabel: fineLabel, ultraLayout: ultraLayout, ULTRA_KEYS: ULTRA_KEYS,
  LABEL_SETS: LABEL_SETS, DIM_STEPS: DIM_STEPS,
  defaultSettings: defaultSettings, sanitizeSettings: sanitizeSettings, cycle: cycle
}
