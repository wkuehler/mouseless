# Mouseless

An Omarchy overlay plugin that moves and clicks the mouse pointer from the keyboard.
It replaces `warpd` on Hyprland with a native Quickshell overlay.

Status: planning. See `docs/PLAN.md`.

## Modes

- **Hint**: labels cover the screen in a grid. Type a label to jump the pointer there.
- **Grid**: the screen splits in four. Each key press narrows to one quarter.
- **Normal**: `h j k l` move the pointer with acceleration. `m , .` click left, middle, right.

## Install

```
omarchy plugin add https://github.com/wkuehler/omarchy-mouseless
```

Bind a mode in `~/.config/hypr/bindings.lua`:

```lua
o.bind("SUPER + M", "Mouse: hint mode", "omarchy-shell shell toggle wkuehler.mouseless")
```
