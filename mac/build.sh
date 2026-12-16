#!/bin/zsh
# Builds "Design Studio.app" and installs it to /Applications.
set -euo pipefail
cd "$(dirname "$0")"
SCRATCH="$HOME/Library/Caches/DesignStudioBuild"   # keep build artifacts out of iCloud
APP="$SCRATCH/Design Studio.app"

# Version: VERSION holds the marketing version (edit it to release); the build number goes up by one per build.
VERSION="$(tr -d '[:space:]' < VERSION)"
BUILD=$(( $(cat BUILD 2>/dev/null || echo 0) + 1 ))
echo "$BUILD" > BUILD

echo "→ Compiling $VERSION ($BUILD)…"
if ! swift build -c release --scratch-path "$SCRATCH/swift" > "$SCRATCH/build.log" 2>&1; then
  grep -E "error:" "$SCRATCH/build.log" | sort -u
  echo "✗ Build failed — app not installed"; exit 1
fi
BIN="$(swift build -c release --scratch-path "$SCRATCH/swift" --show-bin-path)/DesignStudio"
[ -x "$BIN" ] || { echo "Build failed"; exit 1; }

echo "→ Making icon…"
ICONSET="$SCRATCH/AppIcon.iconset"; rm -rf "$ICONSET"; mkdir -p "$ICONSET"
swift make-icon.swift "$SCRATCH/icon_1024.png"
for s in 16 32 128 256 512; do
  sips -z $s $s "$SCRATCH/icon_1024.png" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) "$SCRATCH/icon_1024.png" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$SCRATCH/AppIcon.icns"

echo "→ Bundling…"
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Design Studio"
cp "$SCRATCH/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
# Sparkle (the updater) travels inside the app.
SPARKLE="$SCRATCH/swift/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework"
mkdir -p "$APP/Contents/Frameworks"; ditto "$SPARKLE" "$APP/Contents/Frameworks/Sparkle.framework"
install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP/Contents/MacOS/Design Studio" 2>/dev/null || true
[ -d Skills ] && cp -R Skills "$APP/Contents/Resources/Skills"   # built-in skills
find "$APP" -name .DS_Store -delete   # Finder litter never ships
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Design Studio</string>
  <key>CFBundleDisplayName</key><string>Design Studio</string>
  <key>CFBundleIdentifier</key><string>local.designstudio</string>
  <key>CFBundleExecutable</key><string>Design Studio</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>__VERSION__</string>
  <key>CFBundleVersion</key><string>__BUILD__</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.graphics-design</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSSupportsAutomaticGraphicsSwitching</key><true/>
</dict></plist>
PLIST
sed -i '' -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD/" "$APP/Contents/Info.plist"
# One-Auth sign-in: app identifier (API key) + product id from oneauth.env.
# The key is a PUBLIC app identifier: it ships in the app and can't create or change licences. It's revocable server-side.
if [ -f oneauth.env ]; then
  set -a; source ./oneauth.env; set +a
  PB=/usr/libexec/PlistBuddy; PL="$APP/Contents/Info.plist"
  [ -n "${ONEAUTH_API_KEY:-}" ] && $PB -c "Add :OneAuthAPIKey string $ONEAUTH_API_KEY" "$PL"
  [ -n "${ONEAUTH_PRODUCT:-}" ] && $PB -c "Add :OneAuthProduct string $ONEAUTH_PRODUCT" "$PL"
  [ -n "${ONEAUTH_BASE_URL:-}" ] && $PB -c "Add :OneAuthBaseURL string $ONEAUTH_BASE_URL" "$PL"
else
  echo "  (no oneauth.env: One-Auth sign-in won't work in this build)"
fi
# Updates: feed address and public key from updater.env (see release.sh); without it the app builds with the updater off.
if [ -f updater.env ]; then
  source ./updater.env
  PB=/usr/libexec/PlistBuddy; PL="$APP/Contents/Info.plist"
  $PB -c "Add :SUFeedURL string https://github.com/${UPDATE_REPO}/releases/latest/download/appcast.xml" "$PL"
  $PB -c "Add :SUPublicEDKey string ${SU_PUBLIC_KEY}" "$PL"
else
  echo "  (no updater.env: this build can't check for updates)"
fi
codesign --force --deep -s - "$APP" >/dev/null 2>&1

echo "→ Installing to /Applications…"
rm -rf "/Applications/Design Studio.app"
cp -R "$APP" "/Applications/Design Studio.app"
echo "✓ Done: /Applications/Design Studio.app ($VERSION, build $BUILD)"
