# Mouseless

An Omarchy overlay plugin that moves and clicks the mouse pointer from the keyboard.
It replaces `warpd` on Hyprland with a native Quickshell overlay.

Status: hint mode works with click, double click, move-only, and scroll. Normal and grid modes are not built yet. See `docs/PLAN.md`.

## Modes

- **Hint**: two-letter labels cover the screen in a 26x26 grid. The first letter picks
  the row, the second the column. The chosen cell then splits into a keyboard-shaped
  block of single-letter subcells (`q w e r t` / `a s d f g` / `z x c v b`), drawn
  magnified, and the third letter resolves the exact point. On 1920x1080 that is a
  74x42px cell refined to about 15x14px. The final key left-clicks; hold Shift for a
  right click or Ctrl for a middle click. `+` and `-` resize the coarse grid, Backspace
  steps back, Esc closes.
- **Arrows**: the arrow keys move a highlight that starts on the cell under the pointer.
  Enter drills into that cell, the arrows then move within the fine block, and Enter
  clicks. Shift and Ctrl with Enter pick the button as above.
- **Other actions on the final key**: Alt double-clicks. Space moves the pointer to the
  current selection and closes without clicking (hover menus, tooltips).
- **Scroll**: Tab parks the pointer on the current selection, closes the overlay, and
  enters a Hyprland submap named `mouseless-scroll`. Arrows or `hjkl` scroll, Shift
  scrolls faster, PgUp/PgDn page, Enter clicks where the pointer is (Shift right, Ctrl
  middle). Esc, Space, or Tab leave the submap. A pill at the bottom shows while it is
  active. The submap is defined by the plugin at runtime through `hyprctl eval`, so
  nothing needs adding to `bindings.lua`.

Why scroll needs a submap: on Hyprland a layer surface with exclusive keyboard focus
also receives every pointer event, regardless of its input region, so nothing can be
scrolled underneath the overlay while it is open. Note too that `wlrctl` scroll events
only reach an app after the virtual pointer has moved at least once; the plugin nudges
it one pixel out and back after each warp.
- **Grid**: the screen splits in four. Each key press narrows to one quarter.
- **Normal**: `h j k l` move the pointer with acceleration. `m , .` click left, middle, right.

## Settings

Press `?` inside the overlay for the settings card. Each row has a key; changes save
immediately to `~/.config/omarchy/mouseless.json`, which is also watched so hand edits
apply on the next open.

| Key | Setting | Values |
|---|---|---|
| `+` `-` | Grid cell size (minimum px per cell; also works outside the card) | 24 to 200 |
| `1` | Label keys | `alphabet` (a-z rows x a-z columns, up to 26x26) or `homerow` (`asdfghjkl;` rows x `qwertyuiop` columns, 10x10) |
| `2` | Fine pass | on: third key refines inside the cell. off: second key clicks the cell centre |
| `3` | Fine block rows | 3 (`qwert`/`asdfg`/`zxcvb`) or 2 (`qwer`/`asdf`) |
| `4` | Background dim | 0%, 25%, 50% |
| `5` | Status bar | shown or hidden |
| `6` | Arrow highlight starts | under the pointer or at screen centre |
| `7` | Third level | off, or on: after the fine key the subcell splits into an unlabeled 4x3 keyed `qwer` / `asdf` / `zxcv`. Enter clicks the subcell centre. Best paired with home-row labels or a coarser grid, where a fine subcell is 30px or more |
| `0` | Reset to defaults | |

## Install

Clicks go through [`wlrctl`](https://git.sr.ht/~brocellous/wlrctl) (AUR), which uses
the `wlr-virtual-pointer` protocol: no daemon, no `/dev/uinput`. Pointer moves use the
Hyprland dispatcher directly.

```
omarchy pkg aur add wlrctl
omarchy plugin add https://github.com/wkuehler/omarchy-mouseless
```

Bind a mode in `~/.config/hypr/bindings.lua`:

```lua
o.bind("SUPER + M", "Mouse: hint mode", "omarchy-shell shell toggle wkuehler.mouseless")
```

## Development

The shell only watches `~/.config/omarchy/plugins/` with `inotifywait -r`, which does
not follow symlinks, so the git checkout lives there and `~/projects/personal/
omarchy-mouseless` is a symlink to it. Saving a file logs "Local plugin changed" but
this keepLoaded overlay kept serving the old component in testing, so apply changes with
`omarchy restart shell`. Run `scripts/check` before committing.
