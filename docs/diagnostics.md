# Diagnostics, troubleshooting, rollback

[Back to the README](../README.md)


"Copy Diagnostics" in the menu, or from a terminal:

```sh
rejig diagnostics
```

If Rejig doesn't answer, `pkill -USR1 -x rejig` has it write the same to
`~/Library/Logs/rejig-diagnostics.txt`. `rejig status` is the short version, as JSON.

The report shows permission state, which desktop shortcuts are on, hotkeys that
could not be registered, reconcile timings, and every tiled window per display.

## Troubleshooting

- **Nothing tiles.** The permission to move windows is off (System & App Protection Override on
  macOS 27.3 and later, Accessibility before macOS 27), or Rejig is paused (it starts
  paused when it finds another tiling manager running). Check the menu. New windows float until
  you tile them (Option-Control-F), unless Settings › General says otherwise.
- **A key does nothing.** A line on screen says why. No line: another app has the key, and the ▦ menu
  lists those it could not register.
- **Beep on a workspace key** (Option-1 to Option-9). That desktop's shortcut is off, and the setup panel
  opens; or there is no such desktop, and you can add it in Mission Control.
- **Settings went back to an earlier state.** The config file has a mistake: see the ▦ menu or `rejig status`.
- **Permission asked again after a rebuild.** The build was ad-hoc signed.
  `make` picks a Developer ID or a self-signed `Rejig Local Code Signing` cert
  when either exists — `Scripts/make-local-signing-cert.sh` creates one — or
  pass an identity: `make install SIGN_ID="Developer ID Application: ..."`.
- **Reconciles are slow.** The diagnostics name the slowest apps to answer. An
  app that times out is skipped until it next does something.

## Rollback

Pause from the menu to stop all hotkeys and window writes at once, or quit.
To remove it, if it came from Homebrew:

```sh
brew uninstall --cask rejig
```

From source, `make uninstall`. From the zip, quit it and put Rejig in the Trash. Then take it off the
list in System Settings › Privacy & Security, and, for no trace at all:

```sh
rm -rf ~/.config/rejig ~/"Library/Application Support/rejig" ~/.claude/skills/rejig
```

```sh
defaults delete com.adrianmross.rejig
```

The "Switch to Desktop" shortcuts it turned on are macOS's own and stay on: System Settings › Keyboard ›
Keyboard Shortcuts › Mission Control.

Rejig changes no other window manager's config. Quit Rejig before starting
another; if it finds one running at launch, it starts paused.

