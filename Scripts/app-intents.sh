#!/bin/sh
# Writes the app's Metadata.appintents, by which Shortcuts and Spotlight know its actions.
# Xcode does this in a build of its own; `swift build` does not. Usage: app-intents.sh <Rejig.app>
# Needs the compiler to have been given Scripts/app-intents.json (the Makefile does).
set -e
app=$1
if ! tool=$(xcrun --find appintentsmetadataprocessor 2>/dev/null); then
  echo "no Xcode: built without Shortcuts actions" >&2
  exit 0
fi
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# where Swift 6.4's build system leaves them, or else where the older one does
for objects in .build/out/Intermediates.noindex/rejig.build/Release/rejig-p.build .build/release/rejig.build; do
  [ -s "$work/values" ] || [ ! -d "$objects" ] || find -L "$PWD/$objects" -name '*.swiftconstvalues' >"$work/values"
done
[ -s "$work/values" ] || { echo "the compiler left no constant values for App Intents" >&2; exit 1; }
find "$PWD/Sources/rejig" -name '*.swift' >"$work/sources"
"$tool" --output "$app/Contents/Resources" \
  --toolchain-dir "$(dirname "$(dirname "$(dirname "$tool")")")" \
  --module-name rejig --sdk-root "$(xcrun --sdk macosx --show-sdk-path)" \
  --xcode-version "$(xcodebuild -version | awk '/Build version/ {print $3}')" \
  --platform-family macOS --deployment-target 13.0 --target-triple "$(uname -m)-apple-macos13.0" \
  --binary-file "$app/Contents/MacOS/rejig" --source-file-list "$work/sources" \
  --swift-const-vals-list "$work/values" --compile-time-extraction --force
for action in RunRejigCommand GoToWindow; do
  grep -q "$action" "$app/Contents/Resources/Metadata.appintents/extract.actionsdata" || { echo "$action is missing from the App Intents metadata" >&2; exit 1; }
done
