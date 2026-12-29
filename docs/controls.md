# Controls

[Back to the README](../README.md)


Option-h/j/k/l with `"keys": "vim"`, Control-Option-arrows by default, and
workspaces 1 to 9. Service mode
(`Option-Shift-;`) shows `✦` in the menu bar; every service key returns
to main mode.

Search: `Control-Option-P` (or "Search…" in the ▦ menu, or `rejig search`) opens
a panel that finds windows by app and title, on any desktop, and every command by
name. A few letters are enough and words can come in any order: `gh pr` finds
"GitHub Pull Request", `half l` finds "Left half". Before anything is typed it
lists windows, last used first, so Return goes back to the window before this
one. Arrows (or Control-N and Control-P) choose, Return goes, Esc closes. A
window on another desktop is switched to, and a minimized one comes back from the
Dock. A window on a desktop not visited since Rejig started shows only its app's
name, unless Rejig has Screen Recording permission. Settings › Keybindings has the same search for shortcuts.
To use Ferrocast, Raycast or another launcher instead, turn off "Use Rejig's
search panel" in Settings › General: the same key then opens your launcher.

`Control-Option-N` goes to what needs you, a terminal that is blocked or done:
see [What needs you](scripting.md#what-needs-you).

`Option-Control-T` (or "Tile This Workspace" in the menu) turns tiling off for
the workspace you are in: its windows stay where they are and macOS handles them
as usual until you turn it back on, when the previous layout returns. Other
workspaces are unaffected.

A restart, or an update, leaves layouts as they were on every desktop, and tiling off where it was off.

`pause` stops every key and all tiling until it is run again; a command you type in a terminal still
moves its window. It has no key until you give it one in Settings › Keybindings; that key keeps working while Rejig is
paused.

When a key can't do what it says, a line at the bottom of the screen gives the reason: splitting a floating window,
for one.

The menu bar shows the workspace on each display, left to right, with a star on
the display that has keyboard focus: `3|2*|5`. A `?` appears only if the private call for desktop numbers stops working
and a desktop's number hasn't been learned yet.

Split: `Option-D` (right) or `Option-Shift-D` (down) halves the focused tile and
opens the launcher (`launcher`, Command-Space by default); whatever window opens
next, or whichever open window you pick from the Dock or Cmd-Tab within 30
seconds, takes the new half. `Option-[` and `Option-]` step through workspaces.

### In Mission Control

However Mission Control is opened, by a swipe too, Rejig's keys show next to what they act on: those for desktops under the
row of desktops, those for a window on that window, and those for the layout at the bottom. The window is the one under the
pointer, or the one used last if there is none; the panel has its app's name, and its title too if the app shows several.
`U` shows only while there is something to undo, and `E` only while there is an empty desktop to remove.

| Key | |
|---|---|
| `N` | add a desktop |
| `M` | add a desktop and send the window there |
| `Option-1` to `Option-9` | send the window to that desktop, on the same display |
| `X` | remove the desktop you are on |
| `U` | undo the last `N`, `M`, `X`, `E`, `Shift`-number or `Option`-number; again for the one before |
| `R` | name the desktop |
| `E` | remove every empty desktop |
| `1` to `9` | go to a desktop |
| `Shift-1` to `Shift-9` | remove that desktop |
| `B` | make the tiles of the desktop you are on the same size |
| `Delete` | reset its layout |
| `F` | float or tile the window |

`Control-Option-B`, `Control-Option-Shift-Delete` and `Control-Option-F` do the same there as everywhere.
The usual keys that send a window to a desktop work there too, and Mission Control stays open.

- A removed desktop's windows go to the desktop on its left, or on its right if it was the first. Rejig drags them there in
  Mission Control, a little under a second for each, and ignores the mouse meanwhile. Minimized and hidden
  windows can't be dragged, so macOS puts them on the first desktop, as it does with all of them by itself.
- A removed desktop comes back with its windows and layout, and those `E` removed come back together. An added one goes
  only while it is still empty. Undoing `M` or `Option`-number brings the window back. Undo reaches back to when Rejig started.
- `E` leaves desktops that are showing or have a name.
- Names show in search and in `rejig list-workspaces`. macOS keeps its own "Desktop 1".
- A display keeps at least one desktop. With several displays, `N`, `X`, `R` and `M` mean the one the pointer is on.

Change the keys, or turn them off, in Settings › Keybindings. The same from a terminal: `rejig workspace new`,
`workspace remove [n]`, `workspace undo`, `workspace remove-empty`, `workspace name [n] mail` and
`move-node-to-workspace new`. `N` in service mode does the last one too.

Service mode shows its keys the same way. `"keyHints": false` leaves both out.

### App keys

A key can go to an app: Settings › Apps › App Keys, or in the config
`"ctrl-alt-cmd-t": ["open com.mitchellh.ghostty"]`. It goes to the app's window last used, on any workspace; pressed
again, to its next window; and it opens the app if it is not running. With `--toggle` a second press hides the app instead, which
makes any floating window one to call up and put away. From a terminal: `rejig open Safari`.

`Control-Option-B` (`balance`, or `B` in service mode) makes the desktop's tiles the same size again, and
`Control-Option-Shift-Delete` (or `R` in service mode) resets its layout.

`focus recent` goes back and forth between the last two windows used of those showing. It has no key until you give it one.

A window with tabs, in Finder, Safari or a terminal, is one tile, whichever tab is chosen.

### Floating windows

The focus keys reach them like any other window. The move keys
step a floating window around its display: each press moves
it one step along that axis through near half, full span, far half. So left then
up is the top-left quarter, right from there is the top half, right again the
top-right quarter, and one more carries on to the next display. Moved toward
another floating window lying right beside it, the two trade places instead, as
tiles would. `fullscreen` on a floating window fills the display; again puts it
back.

Named places work on any window: Control-Option
with `U` `I` `J` `K` for the quarters, `D` `S` `G` for thirds, `E` `R` for two
thirds, `C` to centre, Return to maximise and Delete to restore the size from
before the first snap. (`F` and `T` are already taken here, hence `S` and `R`.)
A tiled window leaves the layout to take a place.

The ▦ menu's "Snap This Window" lists every place with its picture and keys, and
"Move in Layout" and "Join With" do the same for a tile. Also:
left or right half pressed again goes to two thirds, then a third (`cycle`);
`snap almost-maximize` and `snap maximize-height`; `move-to-display next|prev`
(Control-Option-Command-arrows); `stack next|prev` steps through windows sharing
a spot, an accordion's or several snapped to the same place. A tiled window moved
past the edge of its workspace stays put: another display is `move-to-display`.
`focus` looks on its own display first, then goes to the window last used on the
display that side; a snapped window dragged away takes back its earlier size
(`restoreOnDrag`). `edgeSnap` (off by default) snaps a window dragged to a screen
edge or corner, showing where it will land; turn off "Drag windows to screen
edges to tile" in System Settings › Desktop & Dock first, or both will act.
`haptics` taps the trackpad at a snap place, `cursorFollows` takes the pointer to
the other display with the window, and `stageStrip` keeps that many points clear
for Stage Manager's strip while Stage Manager is on. The grow and shrink keys
repeat while held, and work on floating windows too. Settings › Advanced exports
and imports the config file. With `"style": "shadow"` the glow's size is
`border.width` ("Shadow size" in Settings › Appearance).
macOS's own keys work on them too (Cmd-Tab, Cmd-`, and Window > Move & Resize).

With the mouse: moving or resizing a tiled window takes it out of the layout,
floating exactly as you left it (`"drag": "float"`, the default). With
`"drag": "adjust"` it stays tiled instead: resize it and its neighbours give way,
drop it onto another tiled window and they trade places. The ▦ menu has "Float
This Window" / "Tile This Window" for the focused window; macOS gives no way to
add that to a window's own right-click menu. A window that will not take the size
of its tile (System Settings has a fixed width) floats automatically, unless
`fixedSize` is `"tile"`; `Option-Control-F` forces one back into the layout.

Any command can also be sent from a terminal:

```sh
rejig focus left
```

`Backspace` in service mode closes every other tiled window on the
workspace by pressing each window's own close button, so apps still show their
unsaved-changes prompts and nothing is discarded silently.

