# Configuration

[Back to the README](../README.md)


"Settings…" in the ▦ menu (or `rejig settings`) covers gaps, borders, float rules, the menu-bar readout,
new and fixed-size windows, borders, the direction-key preset, and every shortcut: click one, press
the new keys. It writes `~/.config/rejig/config.json`, which can also be edited
by hand; the file holds only the keys that differ from the defaults.

The file is read as JSON5, so comments, trailing commas and unquoted keys are
fine. Add a `$schema` line and editors that understand JSON Schema (VS Code,
Neovim with `jsonls`) complete and check every key:

```json
{ "$schema": "https://raw.githubusercontent.com/adrianmross/rejig/main/config.schema.json" }
```

A mistake costs only its own setting: a value that can't be used is left at its default, and the ▦ menu
and `rejig status` say which it was, a binding to a command that doesn't exist included. A file that can't be
read at all, a bracket short, leaves the last good settings in use until it is mended.

Saving from Settings rewrites the file without its comments; a file that had
comments is copied to `config.bak.json` first.


```json
{
  "gaps": { "inner": 5, "top": 7, "left": 5, "bottom": 5, "right": 5, "accordion": 30 },
  "float": ["keepassxc", "messages"],
  "tile": ["com.mitchellh.ghostty"],
  "workspaces": {},
  "rules": [],
  "border": { "active": "#E1E3E4", "others": false, "inactive": "#494D64", "width": 5 },
  "fixedSize": "float",
  "menuBarShown": true,
  "menuBar": "all",
  "menuBarIcon": false,
  "keys": "macos",
  "newWindows": "float",
  "style": "highlight",
  "launcher": "cmd-space",
  "searchPanel": true,
  "spotlight": "commands",
  "rex": true,
  "startup": [],
  "modes": { "main": { "alt-enter": ["fullscreen"] } }
}
```

`fixedSize` decides what happens to a window that won't take the size of its
tile, like System Settings with its fixed width: `"float"` (default) takes it out
of the layout, `"tile"` keeps it in at whatever size it does take. With
`menuBarShown` off Rejig keeps out of the menu bar, and opening the app again
(or `rejig menu`) brings its menu up. `menuBar` is
`"all"` (every display's workspace), `"focused"` (one number) or `"icon"`;
`menuBarIcon` adds the icon before the numbers, and `menuBarTiled` cuts
the focused display's number out of a filled square while its window is tiled.
`animate` (default on) glides
windows to their places, tiled and floating; it
is also off while Reduce Motion is on in System Settings. `pace` is how fast:
`"quick"`, `"normal"` or `"slow"`. The border marks the
focused window; `border.others` outlines the other tiled windows too, in
`border.inactive`. A window loses its border while it moves and gets it back once in
place; `border.moving` keeps it on all the way. `style` is `"highlight"` (borders),
`"shadow"` (a glow round the focused window) or `"plain"`. `keys` picks the
keybinding preset: `"macos"` (default) is Control-Option-arrows to focus and
Control-Option-Shift-arrows to move, `"vim"` is Option-h/j/k/l,
`"rex"` puts everything on Control-Command (numbers, `[` `]`, `D`), and presets
saved from Settings live under `presets`. Default keys that would type a bracket, a
brace or another plain character on the keyboard in use (Option-5 to Option-9 on a German one) get
Control as well: Control-Option-5. Keys you set yourself are never moved. `newWindows` is what happens to a window opened after Rejig started:
`"float"` (default) leaves it where and at the size macOS restored it until you
toggle it into the layout (`Option-Control-F`), `"tile"` lays it out at once, which
shows as a jump because a window can only be resized after it appears. Windows
already open at launch, and apps in `tile`, are tiled either way. `highlight`
turns the borders off. In
`modes`, an empty list (`"alt-tab": []`) unbinds a default key.

`displayGaps` gives a display gaps of its own, by any part of its name; what an entry leaves out is as in
`gaps`. `solo`, in either, is the widest a tile gets with the workspace to itself, centred, for a wide display:

```json
{ "displayGaps": { "built-in": { "top": 0 }, "DELL": { "inner": 12, "solo": 1800 } } }
```

`workspaces` says which apps a workspace is for, by bundle ID or name. Going there opens those not running, and
an [app key](controls.md#app-keys) opens one there. An app opened any other way opens where you are; to have macOS
itself put it on one desktop, or show it on all of them, use Options › Assign To in its Dock menu.

```json
{ "workspaces": { "3": ["com.tinyspeck.slackmacgap", "Mail"] } }
```

`rules` runs commands on a window as it opens, chosen by `app` (name or bundle ID), `title` (a case-insensitive
pattern) or both:

```json
{
  "rules": [
    { "app": "Slack", "run": ["move-node-to-workspace 3 --stay"] },
    { "app": "Safari", "title": "^Downloads", "run": ["layout floating", "snap right-third"] }
  ]
}
```

Any [command](scripting.md) that acts on a window will do. Every rule that fits runs, in order. Without `--stay` you
go to the workspace with the window. Sending a window to a workspace that isn't showing plays the slide and takes the
pointer for a moment, as it does by hand; for an app you open with an app key, `workspaces` avoids that. Rules leave
alone dialogs, new tabs, windows opened into a split, held windows and those already open when Rejig starts.
Settings › Apps can send an app to a workspace.

`floatTitles` floats windows by title, as `float` does by app: `["picture in picture"]`. A window goes by
the first title it has.

`switching` is how another workspace comes: `"slide"` (default) is macOS's own, `"short"` a much quicker one and
`"instant"` none at all. The last two are for Rejig's own keys and commands, on the display the pointer is on. They
work as a very fast trackpad swipe, which macOS has no official way to make. If
macOS does not take three in a row, Rejig goes back to the desktop shortcuts, slide and all, and `rejig diagnostics` says so.

`launcher` is the keys that open your launcher: `"cmd-space"` for Spotlight,
`"alt-space"` for Ferrocast, or whatever yours uses. Rejig presses them after a
split. With `"searchPanel": false` it presses them for `search` too, in place of
its own panel; with `"launcher": "none"` as well, Control-Option-P is left free.

`spotlight` is what Spotlight finds: `"commands"` (default), `"windows"` for
those and every open window by title, or `"off"`. Window titles are then file
names in Rejig's folder on this Mac until the window closes or Rejig quits.
See [launchers](launchers.md).

`rex` (default on) hears from the Rex terminal while it runs. See
[What needs you](scripting.md#what-needs-you).

Bindings and commands are plain words (`alt-shift-h`, `move left`,
`resize smart -50`, ...). Reload from Settings > Advanced, or `Option-Shift-;` then `Esc`.

