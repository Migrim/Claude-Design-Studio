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

./build.sh
OUT="$SCRATCH/release"; rm -rf "$OUT"; mkdir -p "$OUT"
ditto -c -k --sequesterRsrc --keepParent "/Applications/Design Studio.app" "$OUT/Design-Studio-$VERSION.zip"
# Signs with the private key in your login Keychain (made once by generate_keys) and writes appcast.xml.
"$BIN/generate_appcast" --download-url-prefix "https://github.com/$UPDATE_REPO/releases/download/$TAG/" "$OUT"
NOTES="${1:-Design Studio $VERSION}"
gh release create "$TAG" "$OUT/Design-Studio-$VERSION.zip" "$OUT/appcast.xml" --repo "$UPDATE_REPO" --title "Design Studio $VERSION" --notes "$NOTES"
echo "✓ Published $TAG. Installed copies will find it at their next check."
