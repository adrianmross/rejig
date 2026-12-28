# Rejig

A tiling window manager for macOS that uses real Spaces, so desktops, Mission
Control and Cmd-Tab keep working. It has tiles and accordions, snapping, a
search panel for windows and commands, numbered workspaces, and a CLI for
scripts and agents. It needs no scripting addition, and SIP stays on.

![Four windows tiled on one desktop: an editor on the left, a terminal with the focus border top right, an issue list and a music player under it](docs/images/rejig-tiles.webp)

## Install

Rejig needs a Mac with Apple silicon and macOS 13 or later.

```sh
brew install --cask adrianmross/tap/rejig
```

Or from source (needs the Swift toolchain), which builds `Rejig.app`, signs it,
copies it to `~/Applications`, links `rejig` into `~/.local/bin` and opens it:

```sh
make install
```

A notarized `Rejig.zip` is also attached to each
[GitHub release](https://github.com/adrianmross/rejig/releases);
unzip it and move it to `~/Applications`. Either way Rejig then looks daily for
a newer release and installs it.

## First run

The first launch opens a welcome with the setup and a checklist to try the keys
on your own windows (replay: `rejig welcome`; spare window: `rejig practice`).

1. **Permission to move windows.** Click "Grant Access". On macOS 27.3 and later,
   click +, pick Rejig, choose "Override System Protections" and confirm. On
   earlier versions, drag the icon into the list and switch it on. The agent
   screen's live view also needs Screen Recording.
2. **Desktop shortcuts.** "Turn On" enables macOS's "Switch to Desktop 1" to "9"
   shortcuts, which Rejig uses to switch workspaces. For more workspaces, add
   desktops in Mission Control, where `N` adds one.
3. **Start at login** is in Settings > General.

Details and recommended System Settings: [docs/setup.md](docs/setup.md).

## Controls

| Keys (default `macos` preset) | Action |
|---|---|
| Control-Option-arrows | focus left/down/up/right |
| Control-Option-Shift-arrows | move window |
| Control-1 to Control-9 | workspace 1 to 9 |
| Option-[ and Option-] | previous / next workspace |
| Option-D / Option-Shift-D | split right / down |
| Option-Control-F | float or tile the focused window |
| Control-Option-N | go to the terminal that needs you |
| Option-Control-T | tiling off or on for this workspace |
| Control-Option U I J K | snap to quarters (D S G thirds, C centre, Return maximise) |
| Control-Option-P | search windows and commands |
| in Mission Control: N, X, 1 to 9 | add a desktop, remove the current one, go to one |
| Option-Shift-; | service mode (Esc leaves) |

Search finds any window, on any desktop, and any command:

![The search panel](docs/images/rejig-search.webp)

`"keys": "vim"` uses Option-h/j/k/l. On keyboards that type brackets or braces
with Option, such as German ones, the keys in the way get Control as well. The
full list is in [docs/controls.md](docs/controls.md).

## Configuration

Settings… in the ▦ menu (or `rejig settings`) edits everything and writes
`~/.config/rejig/config.json`, which holds only the keys that differ from the
defaults. Full reference and key presets: [docs/configuration.md](docs/configuration.md).

## Scripting and agents

Every command also runs from a terminal. Errors go to stderr with exit status 1.

```sh
rejig focus left
rejig list-windows   # JSON
rejig events         # one JSON event per line
rejig hold           # keep Rejig's hands off a window while a script uses it
rejig agent-screen   # a display with no monitor, for windows an agent works in
rejig --help
```

`rejig skill show` prints a guide for agents. See
[docs/scripting.md](docs/scripting.md).

## Public API

Rejig mostly uses public APIs: Accessibility, Carbon hotkeys and `NSWorkspace`.
Three read-only private calls look up desktop and window numbers, each with a
fallback. Two optional features go further: the agent screen uses a private API
(`CGVirtualDisplay`), and switching workspaces without the slide posts an
undocumented event. Adding and removing desktops presses Mission Control's own
buttons. [docs/public-api.md](docs/public-api.md) lists them all.

## More

- [Limitations](docs/limitations.md)
- [Diagnostics, troubleshooting and removal](docs/diagnostics.md)
- [Development](docs/development.md)

## Credits

Rejig began as a way to keep my [AeroSpace](https://github.com/nikitabobko/AeroSpace)
config on real macOS Spaces: the command names, key spelling, modes and the
tiles and accordion layouts come from it, and Rejig starts paused if AeroSpace is
running. The named snap places, their Control-Option keys, the menu pictures,
size cycling and edge snapping follow [Rectangle](https://github.com/rxhanson/Rectangle).
The Rex key preset, and zoom as one key that fills the screen and goes back, come
from Rex, the terminal by Superlogical.

Switching workspaces without the slide is the method of
[InstantSpaceSwitcher](https://github.com/jurplel/InstantSpaceSwitcher), see [THIRD-PARTY.md](THIRD-PARTY.md).

MIT licence, see [LICENSE](LICENSE).
