# Changelog

What changed in each release of Rejig. Settings > About shows the same list.

## 0.6.1 (2026-12-26)

The highlight now gets out of the way while a window moves.

### Changed

- **The highlight hides while a window moves** and comes back once the window is in place, also when you drag one. To keep it on all the way, open Settings > Appearance > Borders and accordion and turn on "Keep the highlight on windows while they move", or set `border.moving` in the config.

### Under the hood

- The code is reorganized and easier to read. Commands, shortcuts and saved settings are unchanged.
- The Raycast extension uses version 2 of Raycast's API, which brings a fixed esbuild.

## 0.6.0 (2026-12-26)

Choose how workspaces switch, give your apps keys, and keep a window with tabs in one tile.

### New

- **Three ways to switch workspaces:** macOS's slide, a short slide, or instant. macOS's slide stays the default; the choice is in Settings > Advanced > Motion. It works on the display the pointer is on. Sending a window to another workspace still slides.
- **App keys.** Give an app a key in Settings > Apps: it goes to the app's window on any workspace, then to its next one, or opens the app. For scripts: `rejig open <app>`.
- **Apps for a workspace.** Going to the workspace opens those that aren't running.
- **Gaps for each display**, and a widest size for a window that has the workspace to itself.
- **Float by title:** keep windows out of the tiles by what their title says.
- `rejig balance` makes a workspace's tiles the same size (B in service mode), and `rejig focus recent` goes back to the last window you used.

### Fixed

- A window with tabs keeps its one tile as you open, choose and close tabs.
- The highlight no longer sits too low on a window under the menu bar, and it follows windows sooner.
- A window that is slow to resize no longer takes nearly the whole workspace from its neighbour.

### Good to know

- The short slide and instant use something macOS has no official way to do. Where macOS doesn't take it, Rejig goes back to macOS's slide. They are not tested on macOS 27.3 yet.

## 0.5.1 (2026-12-25)

Your layouts survive a restart of Rejig, and Rejig says why when a key or a command can't do its job.

### New

- **Layouts come back.** From this version on, when Rejig restarts or updates, every desktop has its tiles, sizes and floating windows as you left them, and tiling stays off where it was off.
- **Reasons on screen.** When a key can't do what it says, a line at the bottom of the screen says why.
- **Shortcut already in use?** Settings tells you what has it before you take it.
- **Pause** is a command, and can have a key of its own.
- **For scripts:** `rejig status`, `rejig diagnostics`, `rejig --version`, `rejig <command> --help`, and `on` or `off` for `tiling` and `pause`.

### Changed

- A mistake in the config costs only the setting it is in, and Rejig tells you about it. If the file can't be read at all, your last good settings stay.
- Commands that do nothing exit 1 and say so. A flag or word Rejig doesn't know stops the command.
- On keyboards where the default shortcuts would type brackets or braces, they move to Control-Option.
- The welcome has the full steps for macOS 27.3, works from the keyboard and follows Reduce Motion.

### Fixed

- **Security:** two commands meant only for testing, `press` and `drag`, let other programs you run type and click with Rejig's permission. They are removed.
- Closing Settings gives the keyboard back to the app you were in, and Command-W closes it.
- The search panel animates on its first opening and takes what you type every time.
- Two windows of one app in the same place are no longer mixed up.
- The setup no longer reopens when only a desktop shortcut is off.

## 0.5.0 (2026-12-24)

Windows glide into place, any window or command is a few letters away, and Rejig tells you when a terminal needs you.

### New

- **Windows glide.** Tiles and floating windows move to their places together, with the border travelling along. Press another key midway and they turn from where they are. "Glide windows into place" in Settings turns it off, and so does macOS's Reduce Motion; Advanced has a slower and a quicker pace.
- **Search.** Control-Option-P finds any window, on any desktop, and every command. Prefer your own launcher? Turn off "Use Rejig's search panel" in Settings and the same key opens that instead.
- **Rejig in your launcher.** Commands show up in Spotlight, there is a Raycast extension in `extras/raycast`, and any other launcher can use `rejig items`. Choosing Rejig itself opens its menu.
- **What needs you.** When a Rex terminal, or a script using `rejig notify`, is blocked, failed or done, the menu bar shows it and Control-Option-N takes you there. For long commands in any terminal, add `eval "$(rejig hook zsh)"` to `~/.zshrc`.
- **macOS 27.3.** The welcome explains the new permission screen, and tells you if Rejig was allowed for some apps only.

### Changed

- Settings and menus take the look of the macOS they run on, instead of an older one.
- Settings opens on a short page with the essentials. The rest is in Advanced.
- Rejig can stay out of the menu bar: turn off "Show Rejig in the menu bar". Opening Rejig again brings its menu up.
- Control-Option-P and Control-Option-N are new shortcuts. If you use either elsewhere, change them in Settings > Keybindings.
- Only the focused window is outlined. "Outline other tiled windows too" in Settings brings the rest back; if you chose a colour for them, nothing changes.
- Commands that find no window to act on now exit 1 and say so.

### Fixed

- A script that stopped reading Rejig's answer could freeze window management.
- Closing Settings while recording a shortcut left every shortcut off.
- Switching desktop while a window was being moved to another one could leave the mouse button held down.
- An ended `hold` could let go of a window something else had since taken.
- Laying out windows waits less on slow apps.

## 0.4.2 (2026-12-24)

### New

- The number of the focused workspace gets a filled square in the menu bar while its window is tiled. Settings can turn it off.
- Snapping to fourths and sixths, `reasonable-size`, `maximize-width` and `minimize`.

### Fixed

- The setup asks for Accessibility the way recent versions of macOS want, and opens the right page.
- Snapping, moving and resizing work while a launcher or panel has the keyboard.

## 0.4.1 (2026-12-03)

### Fixed

- The menu bar icon has the right size. Service mode shows only its symbol.

## 0.4.0 (2026-12-03)

### New

- A Tips tab in Settings, with short tutorials.
- The menu bar shows Rejig's logo, and can show whether the focused window is tiled or floating.
- The key that opens service mode closes it too, and Command-comma there shows its keys.
- `snap maximize` a second time puts the window back.

### Fixed

- Mission Control shows the windows of the current desktop in its thumbnail again.
- The room of a closed tile is given back sooner.
- Floating windows that sit side by side trade places.

## 0.3.1 (2026-12-02)

### New

- Rejig updates itself.
- Workspaces 1 to 9.

### Fixed

- The layout holds around windows that close without a word, won't shrink to their tile, or are slow to answer.
- Floating windows and tiles are kept when Rejig restarts.
- A split opens its empty half right away, and Escape cancels it.

## 0.3.0 (2026-12-01)

### New

- The config can have comments and trailing commas (JSON5), and a JSON Schema lets editors check and complete it.

## 0.2.0 (2026-11-21)

The first public release.
