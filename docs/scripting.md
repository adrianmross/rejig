# Scripting

[Back to the README](../README.md)


`rejig <command>` talks to the running app over a Unix socket
(`~/Library/Application Support/rejig/server.sock`, readable by you alone) and
waits for its answer: output on stdout, or the reason on stderr with exit
status 1. It returns when the command has finished, including a workspace
slide. `rejig --help` lists the commands, `rejig api` gives the same list as
JSON, and `rejig skill show` prints a guide for agents (`rejig skill install`
puts it in `~/.claude/skills/rejig`).

The socket speaks JSON lines: send `{"command": "focus left"}`, read
`{"ok": true, "out": ""}`. `{"command": "subscribe"}` keeps the connection
open and receives one event per line.

- `--window-id <CGWindowID>` on any window command acts on that window instead
  of the focused one. The number is matched to a window by owning app and frame.
- A command that finds nothing to act on exits 1 and says so. An argument with
  spaces works in quotes: `rejig hold --by "my agent"`.
- `rejig list-windows` and `rejig list-workspaces` print JSON.
- `rejig move-node-to-workspace 3 --window-id ID --stay` sends a window away and
  puts your workspace, focus and pointer back. `rejig fetch --window-id ID
  --workspace 3` goes and gets it. Each plays the Space slide twice.
- `rejig hold --window-id ID --by NAME` hands a window to an agent: Rejig never
  tiles, resizes or focuses it until `rejig release` (all, or one with
  `--window-id`). Add `--workspace N` to send it there in the same step. While
  anything is held the menu shows "Release N Windows Held by NAME".
  `--owner-pid PID` ends the hold when that process exits, so a crashed agent
  leaves nothing held.
- `--rex-session LABEL` in place of `--window-id` names the macOS window showing
  that Rex session (matched by its title). On `hold` it also ends the hold when
  the session ends.
- `rejig events` prints events as JSON lines until interrupted:
  `window-opened`, `window-closed`, `focus-changed` (each with id, pid, app,
  title), `workspace-changed` (the desktop showing on each display),
  `held-changed`, `screen-locked` and `screen-unlocked`. While the screen is
  locked macOS won't say where windows are, so window commands exit 1 saying so.
- `list-windows` also lists windows Rejig has never met (state `unseen`), such
  as those on hidden desktops after a restart, with what the window server
  knows: id, pid, app, frame and workspace, but no title.
- `rejig items` is everything a launcher can offer, as JSON: see
  [launchers](launchers.md). `rejig reveal --window-id ID` goes to a window
  wherever it is, minimized or on another desktop.
- `rejig move --frame x,y,w,h --window-id ID` floats a window at an exact frame,
  in points from the main display's top-left; it fails if the window refuses it.
- `"unmanagedDisplays": ["name"]` in the config keeps Rejig off a display.

### The agent screen

Moving a window to another desktop always plays the slide. The agent screen is
the way round it: a 1920 x 1200 display with no monitor, made on demand, that
touches the real displays only at a corner so the pointer can't stray onto it.

- `rejig hold --window-id ID --agent-screen` moves a window there, instantly and
  without interrupting anyone; `rejig release` puts it back where it was.
- `rejig agent-screen` makes it and prints where it is; `rejig agent-screen off`
  brings everything back and removes it. It also goes when Rejig quits.
- "Show Agent Screen" in the menu (or `rejig agent-screen show`) opens a live
  view of it in a window. This is the one thing that needs Screen Recording
  permission; macOS asks the first time.
- macOS gives the agent screen's desktop a number of its own. Rejig's numbers,
  keys and menu-bar readout leave it out, so yours don't change; macOS's own
  Control-number shortcuts and Mission Control do count it.

