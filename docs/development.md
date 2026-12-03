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
false` stops that) and says so in its menu. A copy installed with Homebrew
checks the cask instead and offers "Upgrade and Restart", which runs `brew
upgrade --cask rejig` and reopens Rejig; its output goes to
`~/Library/Logs/rejig-upgrade.log`. A copy from the zip is shown the release
page, and the new zip replaces the old app by hand.

## Releasing to Homebrew

`make release`, on `main` after the version in `Info.plist` has been raised,
notarizes, publishes `Rejig.zip` as GitHub release `v<version>` and starts the
tap's bump job, which moves the cask to it. That job also runs every six hours,
so a release made any other way reaches Homebrew without a further step.
