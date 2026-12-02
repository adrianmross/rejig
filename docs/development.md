# Development

[Back to the README](../README.md)


```sh
make test
```


`make test` runs the unit tests: `TileCoreTests` for the layout engine and snap
geometry, `RejigTests` for the config file and key names. `make smoke` drives
the installed app through its window commands on the agent screen. `Manager.swift`
holds state, events and reconciling; `Commands.swift` is everything `rejig
<command>` can do.

`make notarize` builds, signs with the Developer ID in the keychain, has Apple
notarize it and leaves `build/Rejig.zip` to hand to another Mac. Rejig asks
GitHub once at launch and daily whether a newer release exists (`"updates":
false` stops that) and says so in its menu; "Check for Updates…" opens the
release page. Nothing installs itself: the new zip replaces the old app by hand.

## Releasing to Homebrew

After a GitHub release with `Rejig.zip`, run `Scripts/bump-cask.sh <version>` to open the cask bump PR in adrianmross/homebrew-tap.
