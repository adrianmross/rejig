# Diagnostics, troubleshooting, rollback

[Back to the README](../README.md)


"Copy Diagnostics" in the menu, or from a terminal:

```sh
pkill -USR1 -x rejig
```

```sh
cat "$HOME/Library/Logs/rejig-diagnostics.txt"
```

The report shows permission state, which desktop shortcuts are on, hotkeys that
could not be registered, reconcile timings, and every tiled window per display.

## Troubleshooting

- **Nothing tiles.** Accessibility is off, or Rejig is paused (it starts
  paused when it finds another tiling manager running). Check the menu.
- **Beep on Option-number.** That desktop's shortcut is off; the setup panel opens.
- **Option-number does nothing.** That desktop doesn't exist; add it in Mission Control.
- **Permission asked again after a rebuild.** The build was ad-hoc signed.
  `make` picks a Developer ID or a self-signed `Rejig Local Code Signing` cert
  when either exists — `Scripts/make-local-signing-cert.sh` creates one — or
  pass an identity: `make install SIGN_ID="Developer ID Application: ..."`.
- **Reconciles are slow.** The diagnostics name the slowest apps to answer. An
  app that times out is skipped until it next does something.

## Rollback

Pause from the menu to stop all hotkeys and window writes at once, or quit.
To remove it completely:

```sh
make uninstall
```

Rejig changes no other window manager's config. Quit Rejig before starting
another; if it finds one running at launch, it starts paused.

