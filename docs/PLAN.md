# Mouseless plan

Written 2026-09-05. Goal: a keyboard-driven pointer overlay for Omarchy that does what `warpd` does, built as a Quickshell overlay plugin.

## Why not warpd

`warpd` v1.3.5 (extra repo) destroys its probe `wl_surface` before its `zwlr_layer_surface_v1`. Hyprland 0.56 rejects that order with `wl_display: error 0: invalid object`, and the process then spins. Upstream master fixes the order, but the AUR `warpd-git` build is the only packaged fix. A native plugin removes the dependency, follows the Omarchy theme, and hot-reloads.

## Building blocks already verified on this machine

| Need | Solution | Verified |
|---|---|---|
| Fullscreen overlay with exclusive keyboard | `PanelWindow` on `WlrLayer.Overlay`, `WlrKeyboardFocus.Exclusive`, `ExclusionMode.Ignore` (same as `wkuehler.amateur-exam-quiz`, `Quiz.qml:236`) | yes |
| Move the pointer to absolute coords | `hyprctl dispatch 'hl.dsp.cursor.move({x=X,y=Y})'` (Hyprland 0.56 Lua dispatcher). From QML: `Hyprland.dispatch()` in `Quickshell.Hyprland`, or a `Process`. | yes |
| Read current pointer position | `hyprctl cursorpos` | yes |
| Click and scroll | `wlrctl pointer click left` (AUR 0.2.2, `wlr-virtual-pointer`, no daemon) | not yet installed |
| Drag (press/release) | `ydotool` (extra 1.0.4, needs `ydotoold` + `/dev/uinput` access). Optional, phase 3. | not yet installed |
| Multi-monitor | `Variants { model: Quickshell.screens }`, one window per screen. Layout coords are global. | pattern known |

`wtype` is installed but is keyboard-only. It cannot click.

## Progress

- 2026-09-05: hint grid overlay renders on SUPER+M (`omarchy-shell shell toggle wkuehler.mouseless`).
  Two-pass hint decided on: 26x26 row-major labels, then a magnified keyboard-shaped
  5x3 fine block inside the chosen cell. No pointer move or click yet.
- 2026-09-05 (later): clicks via `wlrctl` (AUR), arrow-key navigation, settings card with
  `~/.config/omarchy/mouseless.json`, optional third level (4x3), Alt double click, Space
  move-only, Tab scroll mode via a runtime-defined Hyprland submap. Findings that changed
  the plan: `hl.dsp.cursor.move` works from a `Process`; Hyprland forces pointer focus to
  any exclusive-keyboard layer surface, so clicks happen after the overlay closes and
  scrolling needs the submap; `wlrctl pointer scroll` only lands after a virtual motion
  event, so every warp is followed by a one-pixel nudge.

## Phases

### Phase 1: skeleton and normal mode

- `manifest.json` with `kinds: ["overlay"]`, `keepLoaded: true`, entry `Mouseless.qml`.
- `Mouseless.qml`: `Variants` over screens, each a transparent `PanelWindow` on the Overlay layer with exclusive keyboard focus. `visible` bound to a `property bool active`. IPC: `open`, `close`, `toggle`, `setMode(name)`.
- `Pointer.qml` (singleton or plain object): holds `x`, `y` in global coords. `moveTo(x,y)` runs the Hyprland dispatcher. `click(button)` and `scroll(dx,dy)` run `wlrctl`. On open, read `hyprctl cursorpos` once.
- Normal mode: `Keys.onPressed` for `h j k l`, a `Timer` at 60 Hz while a key is held, velocity that ramps from 4 px to 40 px per tick over 300 ms. `Shift` multiplies by 4. `m` left, `,` middle, `.` right, `Esc` closes. `e` and `r` scroll down and up. Clicking closes the overlay unless `Ctrl` is held.
- Draw a small crosshair at the pointer position so the user sees the target with the real cursor hidden under the overlay.

### Phase 2: hint mode

- Grid of labels, default 2-character labels from `asdfghjkl;` and `qwertyuiop`, about 26 columns by 16 rows on 1920x1080, configurable via `hintSize`.
- Typing narrows the visible labels; a full match calls `moveTo(center)` and drops into normal mode (warpd behavior). `Enter` in hint mode clicks immediately.
- Two-pass hint (`hint2`): after the first match, redraw a fine grid inside the chosen cell.

### Phase 3: grid mode and polish

- Grid mode: four quadrants, `u i j k` select top-left, top-right, bottom-left, bottom-right. Each press halves the region and moves the pointer to its center.
- Drag via `ydotool` press/release, behind a setting so the plugin works without `ydotoold`.
- Settings schema: hint characters, hint size, acceleration, colors follow the theme by default.
- `preview.png`, README, `scripts/check`, `omarchy plugin validate`.

## Binds (replace the warpd ones in `~/.config/hypr/bindings.lua`)

```lua
o.bind("SUPER + M",        "Mouse: hint",   "omarchy-shell wkuehler.mouseless open hint")
o.bind("SUPER + CTRL + M", "Mouse: normal", "omarchy-shell wkuehler.mouseless open normal")
o.bind("SUPER + ALT + M",  "Mouse: grid",   "omarchy-shell wkuehler.mouseless open grid")
```

## Open questions

- Does `Hyprland.dispatch()` in Quickshell 0.3.1 pass the Lua string through unchanged, or does it expect the legacy `movecursor x y` form? Test on day one. Fallback is a `Process` running `hyprctl`.
- Does a click from `wlrctl` land on the window under the overlay, or on the overlay itself? The quiz overlay ignores pointer input, so check that `wlrctl` events reach the app below. If they do not, close the overlay for one frame before clicking.
- Latency of one `hyprctl` process per tick in normal mode. If it stutters, batch to 30 Hz or keep one `hyprctl --batch` pipe open.

## Reference

- Existing overlay plugin: `~/.config/omarchy/plugins/wkuehler.amateur-exam-quiz/Quiz.qml`
- Existing bar widget with repo layout: `~/projects/personal/omarchy-restic-monitor`
- Quickshell modules: `/usr/lib/qt6/qml/Quickshell/{Hyprland,Wayland,Io}`
- Omarchy shell plugins for patterns: `/usr/share/omarchy/shell/plugins/`
- warpd upstream: https://github.com/rvaiya/warpd (`src/platform/linux/wayland/`)
