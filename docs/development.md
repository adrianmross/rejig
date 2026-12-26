# Development

[Back to the README](../README.md)


```sh
make test
```


`make test` runs the unit tests: `TileCoreTests` for the layout engine, snap
geometry and fuzzy matching, `RejigTests` for the config file, commands and key
names. `make smoke` drives
the installed app through its window commands on the agent screen. `Manager.swift`
holds state, events and reconciling; `Commands.swift` is everything `rejig
<command>` can do; `Win.swift` is every read and write of a window;
`Tabs.swift` keeps a tabbed window in its tile, `Apps.swift` goes to apps, `Swipe.swift` switches without the slide.
`Search.swift` is the search panel, `Spotlight.swift` and `Intents.swift` the same list
for Spotlight and Shortcuts. `Grammar.swift` says what a command may look like, and refuses the rest; `Memory.swift` keeps layouts
across a restart; `Toast.swift` is the line on screen when a key can't do its job. `Notices.swift` is what needs its user and
`Rex.swift` hears it from Rex. `make app` also runs Xcode's App Intents processor, which
`swift build` does not; without Xcode the app is built with no Shortcuts actions.

`make notarize` builds, signs with the Developer ID in the keychain, has Apple
notarize it and leaves `build/Rejig.zip` and `build/appcast.xml`.

## Updates

Rejig updates itself with [Sparkle](https://sparkle-project.org). Once a day it
reads the feed at `releases/latest/download/appcast.xml`, downloads a newer
release in the background, checks it against the public key in `Info.plist`
(`SUPublicEDKey`) and installs it when Rejig next quits. A build made with
`make install` is replaced the same way once a release has a higher build
number.
`"updates": false` stops the daily look; "Check for Updates…" in the menu
always works. The Homebrew cask is marked `auto_updates`, so brew leaves
upgrades to the app.

The private half of the signing key is in the login keychain of the Mac that
releases ("Private key for signing Sparkle updates"). Without it no installed
copy will accept a new release: export a copy with
`.build/artifacts/sparkle/Sparkle/bin/generate_keys -x <file>` and keep it safe.

## Releasing

`make release`, on `main` after `CFBundleShortVersionString` and
`CFBundleVersion` in `Info.plist` have both been raised, notarizes, signs the
feed, publishes `Rejig.zip` and `appcast.xml` as GitHub release `v<version>`
and starts the tap's bump job, which moves the cask to it for new installs.
