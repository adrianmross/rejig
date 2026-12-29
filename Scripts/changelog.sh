#!/bin/sh
# changelog.sh draft <version>  adds the version to CHANGELOG.md, drafted from the commits since the last tag
# changelog.sh notes <version>  prints the version's section, as release notes
set -eu
cd "$(dirname "$0")/.."
version=$2

section() {
  awk -v heading="## $version (" '
    index($0, "## ") == 1 { inside = index($0, heading) == 1; next }
    inside { sub(/^### /, "## "); print }
  ' CHANGELOG.md
}

case $1 in
draft)
  if grep -qF "## $version (" CHANGELOG.md; then
    echo "CHANGELOG.md already has $version" >&2
    exit 1
  fi
  command -v git-cliff >/dev/null || { echo "git-cliff is missing: brew install git-cliff" >&2; exit 1; }
  new=$(git-cliff --unreleased --tag "v$version" | sed '/./,$!d')
  { sed '/^## /,$d' CHANGELOG.md; printf '%s\n\n' "$new"; sed -n '/^## /,$p' CHANGELOG.md; } >CHANGELOG.new
  mv CHANGELOG.new CHANGELOG.md
  echo "Drafted $version in CHANGELOG.md. Edit it into words for people who use Rejig."
  ;;
notes)
  notes=$(section)
  if [ -z "$notes" ]; then
    echo "CHANGELOG.md has nothing for $version: run make changelog" >&2
    exit 1
  fi
  printf '%s\n' "$notes" | sed '/./,$!d'
  ;;
esac
