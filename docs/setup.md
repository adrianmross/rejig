# Setup

[Back to the README](../README.md)


```sh
make install
```

This builds `Rejig.app`, signs it, copies it to `~/Applications` and opens it.
Then:

The first launch opens a welcome: a hello, the setup below, a choice of keys
(macOS or Vim first), a checklist to try them on your own windows, and a
goodbye. Replay it from Settings > Tips or with `rejig welcome`. `rejig
practice` opens a spare floating window to try things on. The setup step ticks off two things:

1. **Permission to move windows.** Click "Grant Access". On macOS 27.3 and later,
   click + in System & App Protection Override and pick Rejig (Homebrew puts it in
   Applications, `make install` in the Applications folder of your home). Choose
   "Override System Protections" ("Choose Apps" would leave it with some of your
   windows only), press OK beside each item, then "Allow System & App Protection
   Override", give your password and press "Modify Settings". Before that, the list is called Accessibility (Device Control and Data
   Access on 27.0 to 27.2): drag the icon in and switch it on. This is the only permission Rejig needs; Screen Recording is asked for
   only if you open the agent screen's live view.
2. **Desktop shortcuts.** "Turn On" ticks macOS's "Switch to Desktop 1" to "9"
   (Control-1 to Control-9 unless you chose other keys), which is how workspaces
   are switched. From a script: `rejig enable-desktop-shortcuts`. Add desktops
   in Mission Control if you want more workspaces; a shortcut does nothing until
   its desktop exists.

After the first run the setup step closes by itself when both are done, and
comes back from the menu or when you press a workspace key whose shortcut is off.
Close it with only the shortcuts missing and it stays away until then.

3. **Start at login** is in Settings > General.

Recommended in System Settings > Desktop & Dock: turn off "Automatically
rearrange Spaces based on most recent use" (otherwise desktop numbers shuffle),
and it is fine to leave macOS's own tiling on ("Drag windows to screen edges to
tile", Window > Move & Resize): Rejig never writes a floating window's frame,
so native tiling works on floating windows and on workspaces with tiling off. On
a tiled window, a native tile is treated like any mouse resize.

