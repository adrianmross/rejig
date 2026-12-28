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

- `--window-id <CGWindowID>` (or `--window-id=<CGWindowID>`) on any window command acts on that
  window instead of the focused one.
- A flag or a word Rejig doesn't know stops the command: it exits 1 and nothing is done.
  `rejig <command> --help` explains one command.
- `tiling on|off`, `pause on|off`, `layout floating` and `layout tiling` set a state, whatever it was;
  `tiling toggle`, `pause` and `layout floating tiling` switch it.
- `rejig status` prints version, permission, mode, pause and any problems as JSON; `rejig diagnostics`
  the full report.
- A command that finds nothing to act on, or nothing to do, exits 1 and says so. An argument with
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
  `held-changed`, `screen-locked` and `screen-unlocked`, and those under
  [What needs you](#what-needs-you). While the screen is
  locked macOS won't say where windows are, so window commands exit 1 saying so.
- `rejig wait` blocks until something is so: see [Waiting](#waiting).
- `list-windows` also lists windows Rejig has never met (state `unseen`), such
  as those on hidden desktops after a restart, with what the window server
  knows: id, pid, app, frame and workspace, but no title.
- `rejig items` is everything a launcher can offer, as JSON: see
  [launchers](launchers.md). `rejig reveal --window-id ID` goes to a window
  wherever it is, minimized or on another desktop.
- `rejig move --frame x,y,w,h --window-id ID` floats a window at an exact frame,
  in points from the main display's top-left; it fails if the window refuses it.
- `"unmanagedDisplays": ["name"]` in the config keeps Rejig off a display.

### Waiting

`rejig wait` takes the place of a `sleep` in a script. These return at once if they already hold:

| | Until |
|---|---|
| `wait window` | a matching window exists, on any workspace |
| `wait no-window` | none does |
| `wait focus` | a matching window has the keyboard |
| `wait workspace <n>` | that workspace shows on a display |
| `wait unlocked` | the screen is unlocked |

`rejig wait <event>`, with any event below or in `rejig events`, waits for the next one, however things stand now.

Say which with `--app` (name or bundle ID), `--title` (a case-insensitive pattern), `--window-id`, `--rex-session`,
`--workspace`, `--state` (`tiled`, `floating`, `held` or `unseen` for a window) and, for `needs-you`, `--by`. Several
together must all fit, and one the event doesn't carry is refused. `--timeout <seconds>` gives up with exit
status 1; without it, `wait` waits for good, or until Rejig quits. The window or the event is printed as a line of JSON.

```sh
open -a Slack
id=$(rejig wait window --app Slack --timeout 20 | jq .id)
rejig move-node-to-workspace 3 --window-id "$id" --stay

rejig wait no-window --window-id "$id"          # until it is closed
rejig wait needs-you --by deploy --state error  # until that script fails
```

### What needs you

A terminal waiting for an answer, or done with a long job, says so in Rejig:
`•4` in the menu bar means something on workspace 4 needs you. Control-Option-N
(or `rejig attend`, or the top of the menu) goes to it, the most pressing first:
blocked, then failed, then done. Going to its window by any other way counts too.

- **Rex.** While [Rex](https://www.superlogical.com/rex) runs, Rejig hears from
  it (`"rex": false` stops that) and never starts it. A program that reports its
  status, as agents do, calls you when it is blocked, failed or done. A terminal
  kept open after its program ends does too. One that is in view already does not
  call, and Rejig can only tell which window is in view, not which tab.
- **Any script.** `rejig notify blocked "Which account?" --by deploy`, then
  `rejig notify clear --by deploy`. It means the last used window of the app it
  runs in, or the one named with `--window-id` or `--rex-session`. A name has one
  notice at a time; the next replaces it.
- **Commands at a prompt.** No terminal says when one of those finishes, so the
  shell has to: put `eval "$(rejig hook zsh)"` at the end of `~/.zshrc`, and one
  that took ten seconds (`REJIG_AFTER`) tells you how it went. Only the program's
  name is told, never its arguments.

`rejig events` carries all of it, so whatever reads that stream hears Rex and
Rejig alike:

| Event | With |
|---|---|
| `needs-you`, `needs-you-over` | `notice`, `state` (`blocked`, `error`, `done`), `kind` (`permission`, `question`, `auth`), `title`, `message`, `by`, `session` |
| `terminal-status` | from Rex, as the program reports it: `state` (also `working`, `idle`), `progress`, `program`, `title`, `message` |
| `terminal-exited` | `exitCode`, -1 if it was stopped by a signal |
| `terminal-bell`, `session-opened`, `session-closed` | |

Each has the window's `id`, `app` and `workspace` where known, and those from Rex
`session` and `terminal`. What is copied or selected in Rex, and terminal
folders, are never passed on.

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

