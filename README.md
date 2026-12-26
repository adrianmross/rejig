# Rejig

A small Swift/AppKit tiling window manager for macOS that uses real Spaces, so
desktops, Mission Control and Cmd-Tab keep working as macOS intends. Tiles and
accordions, focus and move keys, snap places, fuzzy search for any window or command, borders, workspaces by number, and
a CLI with JSON for scripts and agents. No scripting addition, SIP stays on.

![Four windows tiled on one desktop: an editor on the left, a terminal with the focus border top right, an issue list and a music player under it](docs/images/rejig-tiles.webp)

## Install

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
unzip it and move it to `~/Applications`. Requires macOS 13 or later. Either
way Rejig then looks daily for a newer release and installs it.

## First run

The first launch opens a welcome with the setup and a checklist to try the keys
on your own windows (replay: `rejig welcome`; spare window: `rejig practice`).

1. **Permission to move windows.** Click "Grant Access". On macOS 27.3 and later,
   click +, pick Rejig, choose "Override System Protections" and confirm; before that, drag
   the icon into the list and switch it on. The only permission needed (Screen Recording only for the
   agent screen's live view).
2. **Desktop shortcuts.** "Turn On" ticks macOS's "Switch to Desktop 1" to "9";
   that is how workspaces are switched. Add desktops in Mission Control for more
   workspaces.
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
| Option-Shift-; | service mode (Esc leaves) |

Search finds any window, on any desktop, and any command:

![The search panel](docs/images/rejig-search.webp)

`"keys": "vim"` uses Option-h/j/k/l. On a keyboard that types brackets or braces with
Option, as a German one does, the keys in the way get Control as well. Any command also runs from a terminal:
`rejig focus left`. Everything else: [docs/controls.md](docs/controls.md).

## Configuration

Settings… in the ▦ menu (or `rejig settings`) edits everything and writes
`~/.config/rejig/config.json`, which holds only the keys that differ from the
defaults. Full reference and key presets: [docs/configuration.md](docs/configuration.md).

## Scripting and agents

`rejig <command>` talks to the running app over a Unix socket and prints output
or the reason on stderr (exit 1). `rejig --help` lists commands, `rejig snap --help` explains one, `rejig api`
gives them as JSON, `list-windows` and `list-workspaces` print JSON, `rejig
events` streams events, `rejig hold` hands a window to an agent, and the agent
screen is a monitor-less display where windows can work without moving anyone's
desktop. `rejig skill show` prints a guide for agents. See
[docs/scripting.md](docs/scripting.md).

## Public API

Rejig uses public APIs (Accessibility, Carbon hotkeys, `NSWorkspace`), SIP stays
on, and there are three read-only private calls, for desktop numbers and window numbers, each with a
fallback. The agent screen uses a private API (`CGVirtualDisplay`), and switching workspaces
without the slide an undocumented event, each only when asked for. The complete table is in [docs/public-api.md](docs/public-api.md).

## More

- [Status: what is working and what is only built](docs/status.md)
- [Diagnostics, troubleshooting, rollback](docs/diagnostics.md) (`make uninstall` removes it)
- [The launch film](docs/launch-film.md)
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
