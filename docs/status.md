# Status

[Back to the README](../README.md)


Status as of 2026-11-17 on macOS 27.2.1 (rows with a later date say so). "Working" was exercised live on this
Mac through the CLI. "Built" means implemented, and unit-tested where it is pure
logic, but not yet exercised live.

| Feature | Status | Notes |
|---|---|---|
| Tiles, auto root orientation | built | |
| Accordion, 30 pt padding | built | |
| Updating itself (Sparkle) | built | 2026-12-02: the signed bundle and feed are checked; no update has been taken yet |
| Gaps 5 / top 7 | built | unit-tested |
| Flatten and opposite-orientation normalization | built | unit-tested |
| Focus h/j/k/l | working, partial | geometric nearest window, not a walk of the layout tree; includes floating windows |
| Move h/j/k/l, across monitors at the edge | built | unit-tested |
| Smart resize | built | unit-tested |
| Fullscreen | built | fills the workspace, not a native full-screen Space |
| Float toggle, float rules, Ghostty tile rule | built | |
| Move a floating window | working | steps through halves, quarters and displays (unit-tested; left, up, right seen live) |
| Workspace 1 to 9 | working, partial | needs the desktop shortcuts on (one button); plays the Space slide animation; a number with no desktop behind it beeps and is refused. Desktops are added in Mission Control: macOS has no public way to create one |
| Move window to workspace | working, partial | UI automation: grabs a bare part of the title bar and moves the pointer briefly. Carried a Rex window there and back; a QuickTime video window (no title bar) stayed behind |
| Back and forth | working | |
| Split right / down | working | split-down with the real hotkey put a newly launched app under the focused tile |
| Quarters, thirds, two thirds, centre, maximise, restore | built | `snap <place>`; top-left, right third and restore seen with the real hotkeys |
| Workspaces in the menu bar | working | exact numbers from the window server, seen across a switch and back |
| Move workspace to next monitor | partial | sends the workspace's tiled windows to the next monitor; the Space itself cannot move. Automating the Mission Control drag was tried and macOS refused the drop |
| Workspace to monitor assignment | unsupported | arrange desktops per display in Mission Control once; macOS remembers per display |
| Persistent workspaces | working | native Spaces persist by themselves |
| Service mode | working | entered and left with the real hotkeys |
| Mouse follows focus to another monitor | built | |
| Borders | working | exact colours and width measured on screen; tiled windows only, floating windows have none |
| Per-workspace tiling on/off | working | exercised through the CLI |
| Fixed-size windows | working | floated automatically, or tiled at their own size with `fixedSize: tile` (both seen with System Settings and QuickTime Player) |
| Start at login | built | `SMAppService`, toggled from the menu |
| Hotkey registration | working | all combinations register on macOS 27.2.1 |
| Windows on other Spaces | by design | Accessibility only lists visible Spaces; hidden workspaces keep their layout untouched |
| Manual move and resize with the mouse | built | on mouse-up: floats the window, or with `drag: adjust` resizes neighbours and swaps; not tried by hand |
| Halves, almost maximise, maximise height, half → two thirds → third | working | each checked by `make smoke` on the agent screen (2026-11-21), not yet watched on a real display |
| Grow and shrink a floating window | working | checked by `make smoke` |
| Hold a resize key to repeat | built | needs a real keyboard: a typed-by-software key reads as let go at once |
| Drag to a screen edge to snap, restore on drag-away | working | tried with a synthetic drag (a test command, since removed) on the agent screen with a TextEdit window: right and left halves, top-left quarter, top edge to maximise, and the earlier size back on drag-away, three times running. Needs macOS's own edge tiling off |
| Search panel for windows and commands | built | 2026-12-24: matching is unit-tested |
| One tile for a window with tabs | built | 2026-12-25: which window is the next tab is unit-tested |
| App keys, apps of a workspace, gaps per display, floating by title, `balance`, `focus recent` | built | 2026-12-25: the config and layout parts are unit-tested |
| Workspaces with a short slide or none (`switching`) | built | 2026-12-25: not the default; not tried on macOS 27.3 |
| Layouts kept across a restart or an update | built | 2026-12-25: the layout is unit-tested |
| Default keys clear of brackets on other keyboards | built | 2026-12-25: unit-tested; not tried on such a keyboard |
| Haptics on a snap place | built | not felt |
| Next / previous display, stacked windows | built | not exercised: this Mac has one monitor, and the agent screen is not a destination |
| Room for Stage Manager's strip | built | Stage Manager is off on this Mac; never exercised |
| Windows of menu-bar-only apps | built | float, reachable by the focus and snap keys; not yet seen on one |
| Full-screen apps | by design | a full-screen Space is left alone |

## Where it stands

As of 2026-11-21. Not a claim of parity: the table above says what has been
seen and what has only been built.

- **Demonstrated:** tiling, focus, move, layouts, service mode, borders, float
  rules, workspaces by number on real Spaces, and the snap places, by hand or by
  `make smoke`. Unit tests cover the layout engine, the config file and key names.
- **The cost of real Spaces:** switching plays the macOS slide, and sending a
  window to another desktop is UI automation that takes the pointer for about
  half a second. Virtual workspaces do both instantly. The window server's private calls for moving a
  window to a Space (`SLSMoveWindowsToManagedSpace`, and `SLSSetWindowListWorkspace`
  with a compat id) were tried on a practice window on macOS 27.2 and moved
  nothing, so doing it silently needs a scripting addition with SIP partly off,
  which this project does not use.
- **Not possible:** moving a Space to another display; assigning workspaces to monitors.
- **Recommendation:** run Rejig daily with the window manager it replaces quit
  but still installed and its config untouched. Remove that one only after a
  week in which the rollback below was never needed and the "built" rows have
  been tried by hand. If window-to-desktop moves are a large part of the day,
  the slide is the cost to weigh.

