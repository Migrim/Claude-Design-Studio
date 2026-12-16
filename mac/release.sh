#!/bin/zsh
# Publishes the current VERSION as an update: builds, zips, signs it for Sparkle and uploads it to a GitHub release
# together with appcast.xml (the feed the app reads). Needs updater.env and the GitHub CLI (brew install gh; gh auth login).
set -euo pipefail
cd "$(dirname "$0")"
[ -f updater.env ] || { echo "Missing updater.env (UPDATE_REPO and SU_PUBLIC_KEY, see the README)"; exit 1; }
source ./updater.env
command -v gh >/dev/null || { echo "Install the GitHub CLI first: brew install gh && gh auth login"; exit 1; }
SCRATCH="$HOME/Library/Caches/DesignStudioBuild"
BIN="$SCRATCH/swift/artifacts/sparkle/Sparkle/bin"
VERSION="$(tr -d '[:space:]' < VERSION)"
TAG="v$VERSION"
if gh release view "$TAG" --repo "$UPDATE_REPO" >/dev/null 2>&1; then
  echo "Release $TAG already exists. Raise the number in VERSION first."; exit 1
fi

# The release is cut from what is on GitHub, so everything must be committed and pushed first.
if [ -n "$(git status --porcelain --untracked-files=no -- . ':!BUILD')" ]; then echo "Uncommitted changes: commit them first."; exit 1; fi
git push

./build.sh
OUT="$SCRATCH/release"; rm -rf "$OUT"; mkdir -p "$OUT"
ditto -c -k --sequesterRsrc --keepParent "/Applications/Design Studio.app" "$OUT/Design-Studio-$VERSION.zip"
# Signs with the private key in your login Keychain (made once by generate_keys) and writes appcast.xml.
"$BIN/generate_appcast" --download-url-prefix "https://github.com/$UPDATE_REPO/releases/download/$TAG/" "$OUT"
# Patch notes: the text you pass in, or else the "- " bullets of every commit message since the previous release
# (a commit without bullets contributes its first line).
if [ -n "${1:-}" ]; then NOTES="$1"; else
  PREV="$(git tag --sort=-v:refname | grep -vx "$TAG" | head -1)"
  NOTES="## What's new in $VERSION"$'\n'
  for c in $(git log ${PREV:+$PREV..}HEAD --reverse --format=%h); do
    body="$(git log -1 --format=%b "$c" | grep '^- ' || true)"
    NOTES+=$'\n'"${body:-- $(git log -1 --format=%s "$c")}"
  done
  echo "$NOTES"
fi
gh release create "$TAG" "$OUT/Design-Studio-$VERSION.zip" "$OUT/appcast.xml" --repo "$UPDATE_REPO" --title "Design Studio $VERSION" --notes "$NOTES"
echo "✓ Published $TAG. Installed copies will find it at their next check."
