# Development

[Back to the README](../README.md)

```sh
make test     # unit tests
make app      # build/Rejig.app
make install  # build, copy to ~/Applications and restart Rejig
make smoke    # run the window commands against the installed app, on the agent screen
make awkward  # the same with windows that misbehave on purpose
```

`make app` also runs Xcode's App Intents processor. Without Xcode the app is
built with no Shortcuts actions.

## Source layout

`Sources/TileCore` is the layout engine, snap geometry and fuzzy matching, with
no AppKit. `Sources/rejig` is the app and the CLI. `Sources/awkward` is the
misbehaving window that `make awkward` uses.

In `Sources/rejig`:

| Files | |
|---|---|
| `Manager`, `Events`, `Tracking`, `Reconcile`, `Layout` | the window manager: its state, what it listens to, which windows exist, updating the trees, placing windows |
| `Focus`, `Marks`, `Borders`, `Motion` | keyboard focus, the marks around windows, animation |
| `Win`, `Spaces`, `Swipe` | Accessibility calls for a window, desktops, switching without the slide |
| `Tabs`, `Memory`, `Apps` | tabbed windows, layouts kept across a restart, going to an app |
| `Grammar`, `Commands`, `*Commands`, `WindowQueries` | parsing a command, running it |
| `Server`, `Help`, `main` | the socket and the CLI |
| `AppDelegate`, `Settings`, `About`, `Changelog`, `Search`, `Onboarding`, `WelcomeViews`, `Tips`, `Toast` | menu bar, windows and messages |
| `Spotlight`, `Intents` | commands and windows in Spotlight and Shortcuts |
| `Notices`, `Rex` | what is waiting for the user, and hearing it from Rex |

A new command goes in `Grammar` (what it accepts), `Commands` (`perform`) and
`Help`.

## Notarizing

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

1. Raise `CFBundleShortVersionString` and `CFBundleVersion` in `Info.plist`.
2. `make changelog` adds the version to `CHANGELOG.md`, drafted by
   [git-cliff](https://git-cliff.org) (`brew install git-cliff`) from the `feat`,
   `fix`, `perf` and `refactor` commits since the last tag. Rewrite the draft for
   people who use Rejig. The unit tests fail until the version has its section.
3. `make release`, on `main`, notarizes, signs the feed, publishes `Rejig.zip` and
   `appcast.xml` as GitHub release `v<version>` and starts the tap's bump job,
   which moves the cask to it for new installs.

That one section is what Settings > About, the update window and the GitHub
release show.
