const assert = require("node:assert")
const fs = require("node:fs")
const path = require("node:path")
// Strip the QML pragma so node can load the file.
const src = fs.readFileSync(path.join(__dirname, "..", "HintModel.js"), "utf8").replace(".pragma library", "")
const m = {}
new Function("module", src)(m)
const { label, layout, screenAt, latinKey, CYRILLIC_KEYS, LATIN_KEYS, fineLayout, fineLabel, ultraLayout, LABEL_SETS, sanitizeSettings, defaultSettings, cycle, DIM_STEPS } = m.exports

const A = LABEL_SETS.alphabet
let g = layout(1920, 1080, 40, A.rows, A.cols)
assert.deepStrictEqual([g.cols, g.rows, g.count], [26, 26, 676])
assert.ok(Math.abs(g.cellW * g.cols - 1920) < 1e-6)
g = layout(1920, 1080, 64, A.rows, A.cols)
assert.deepStrictEqual([g.cols, g.rows], [26, 16])

const H = LABEL_SETS.homerow
g = layout(1920, 1080, 40, H.rows, H.cols)
assert.deepStrictEqual([g.cols, g.rows], [10, 10])
assert.strictEqual(label(0, g.cols, H.rows, H.cols), "aq")
assert.strictEqual(label(11, g.cols, H.rows, H.cols), "sw")

// Screens share one global coordinate space; the right screen starts at 1920.
const screens = [{ name: "left", x: 0, y: 0, width: 1920, height: 1080 },
                 { name: "right", x: 1920, y: 0, width: 1920, height: 1080 }]
assert.strictEqual(screenAt(screens, 0, 0), screens[0])
assert.strictEqual(screenAt(screens, 1919, 1079), screens[0])
assert.strictEqual(screenAt(screens, 1920, 0), screens[1])
assert.strictEqual(screenAt(screens, 2629, 699), screens[1])
assert.strictEqual(screenAt(screens, 3840, 0), null)
assert.strictEqual(screenAt(screens, -1, 0), null)

// Russian layout: hint labels stay Latin, so Cyrillic input maps back to the
// key at the same physical position. Non-Cyrillic input passes through.
assert.strictEqual(latinKey("ф"), "a")
assert.strictEqual(latinKey("ы"), "s")
assert.strictEqual(latinKey("ж"), ";")
assert.strictEqual(latinKey("б"), ",")
assert.strictEqual(latinKey("ю"), ".")
assert.strictEqual(latinKey("ё"), "`")
assert.strictEqual(latinKey("a"), "a")
assert.strictEqual(latinKey("1"), "1")
// One missing or extra letter would shift every mapping after it.
assert.strictEqual(CYRILLIC_KEYS.length, LATIN_KEYS.length)
assert.strictEqual(Array.from(CYRILLIC_KEYS).map(latinKey).join(""), LATIN_KEYS)

// Row-major: first letter is the row.
assert.strictEqual(label(0, 26, A.rows, A.cols), "aa")
assert.strictEqual(label(26, 26, A.rows, A.cols), "ba")
const seen = new Set()
for (let i = 0; i < 676; i++) seen.add(label(i, 26, A.rows, A.cols))
assert.strictEqual(seen.size, 676)

// Fine pass on a 74x42 cell is a 5x3 keyboard block; 2 rows gives 3x2.
let f = fineLayout(1920 / 26, 1080 / 26, 3)
assert.deepStrictEqual([f.cols, f.rows, f.keys], [5, 3, "qwertasdfgzxcvb"])
assert.strictEqual(fineLabel(6, f), "s")
f = fineLayout(1920 / 26, 1080 / 26, 2)
assert.deepStrictEqual([f.cols, f.rows, f.keys], [4, 2, "qwerasdf"])

// Settings sanitising keeps valid values and drops junk.
assert.deepStrictEqual(sanitizeSettings(null), defaultSettings())
const s = sanitizeSettings({ cell: 999, labels: "homerow", finePass: "yes", fineRows: 5, dim: 0.5, statusBar: false, bogus: 1 })
assert.deepStrictEqual(s, { cell: 200, labels: "homerow", finePass: true, fineRows: 3, thirdLevel: false, dim: 0.5, statusBar: false, startAtPointer: true })
assert.strictEqual(sanitizeSettings({ thirdLevel: true }).thirdLevel, true)

// Third level: 4x3 keyed qwer/asdf/zxcv inside a fine subcell.
const u = ultraLayout(f.subW, f.subH)
assert.deepStrictEqual([u.cols, u.rows, u.keys], [4, 3, "qwerasdfzxcv"])
assert.ok(Math.abs(u.w * 4 - f.subW) < 1e-9)
assert.strictEqual(cycle(DIM_STEPS, 0.5), 0)
assert.strictEqual(cycle(DIM_STEPS, 0), 0.25)
console.log("hint-model ok")
