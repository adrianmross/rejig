#!/usr/bin/env bash
# Opens a PR in adrianmross/homebrew-tap moving the rejig cask to a release.
#   Scripts/bump-cask.sh 0.3.0
set -euo pipefail
v="${1:?version, e.g. 0.3.0}"
dir="$(mktemp -d)"
trap 'rm -rf "$dir"' EXIT
gh release download "v$v" -R adrianmross/rejig -p Rejig.zip -D "$dir"
sha="$(shasum -a 256 "$dir/Rejig.zip" | cut -d' ' -f1)"
gh repo clone adrianmross/homebrew-tap "$dir/tap" -- -q
cd "$dir/tap"
git switch -q -c "chore/rejig-$v"
sed -i '' -e "s/^  version \".*\"/  version \"$v\"/" -e "s/^  sha256 \".*\"/  sha256 \"$sha\"/" Casks/rejig.rb
git commit -qam "chore(rejig): rejig $v"
git push -q -u origin "chore/rejig-$v"
gh pr create --fill --base main
