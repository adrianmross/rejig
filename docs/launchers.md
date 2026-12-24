# Launchers

[Back to the README](../README.md)

Whatever opens your apps can also go to any window and run any of Rejig's
commands. It is the search panel's own list, handed over.

Choosing Rejig itself, while it runs, opens its menu bar menu.

## Spotlight and Shortcuts

Type a command's name in Spotlight ("left third", "split right") and press
Return: it acts on the window you were in. Settings > Advanced > "Show in
Spotlight" adds the open windows by title, or turns it all off. Commands that
close windows are left out, since Spotlight does not ask first.

Each is a small file in `~/Library/Application Support/rejig/Spotlight`, there
while Rejig runs: macOS 27 takes direct entries only from App Store apps.

Shortcuts has two actions, "Run Rejig Command" and "Go to Window", so a command
can be part of a longer shortcut, or be asked of Siri.

## Raycast

[`extras/raycast`](../extras/raycast) is an extension with one command, Rejig.
It is not in the Raycast Store: `npm install && npm run dev` in that folder adds
it to your Raycast, where it stays.

## Any other launcher

`rejig items` prints the list as JSON, windows first, the last used at the top:

```json
[
  { "kind": "window", "title": "Inbox", "subtitle": "Mail · Workspace 2",
    "app": "/System/Applications/Mail.app", "command": "reveal --window-id 4211" },
  { "kind": "command", "title": "Left third", "subtitle": "Snap",
    "keys": "⌃⌥D", "confirm": false, "command": "snap left-third" }
]
```

An entry of kind `notice` is something that needs you, and comes first: a
terminal waiting for an answer, say. See [What needs you](scripting.md#what-needs-you).

Run the one chosen with `rejig "<command>"`, after your launcher has closed. A
command acts on the window in use; add `--window-id ID` to name another. Exit
status 1 comes with the reason on stderr. `"confirm": true` marks what a launcher
should ask about first.

`rejig events` says when the list has changed (`window-opened`,
`window-closed`, `focus-changed`, `workspace-changed`, `needs-you`, `needs-you-over`), for a launcher that
keeps its own copy.
