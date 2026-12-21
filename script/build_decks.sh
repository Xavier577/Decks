#!/bin/bash
# Local development only. Never assemble or launch the upstream app here.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION=0.5.4
BUILD=20
if [ "${DECKS_STEMS:-0}" = 1 ]; then
  BUILD=21
fi
DEST="$PWD/dist"
case "${1:-}" in
  ""|--run) ;;
  --stage) DEST="$DEST/$VERSION" ;;
  *) echo "usage: $0 [--run|--stage]" >&2; exit 2 ;;
esac
APP="$DEST/Decks.app"
if [ -L dist ] || [ -L "$DEST" ] || [ -L "$APP" ]; then
  echo "Refusing a symlinked output location." >&2
  exit 1
fi
if [ -e "$APP" ] && [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Contents/Info.plist" 2>/dev/null)" != "local.xavier577.decks" ]; then
  echo "Unrecognized app already at $APP." >&2
  exit 1
fi
if /usr/bin/pgrep -x Decks >/dev/null && { [ "${1:-}" != --stage ] || [ -e "$APP" ]; }; then
  echo "Quit Decks before rebuilding. No processes were stopped." >&2
  exit 1
fi

swift build --product Waves --disable-automatic-resolution -j 4
BIN="$(swift build --show-bin-path)"
mkdir -p "$DEST"
STAGE="$(mktemp -d "$PWD/dist/.local-decks.XXXXXX")"
trap 'rm -rf -- "$STAGE"' EXIT
BUNDLE="$STAGE/Decks.app"
CONTENTS="$BUNDLE/Contents"
mkdir -p "$CONTENTS"/{MacOS,Frameworks,Resources}
cp "$BIN/Waves" "$CONTENTS/MacOS/Decks"
install_name_tool -add_rpath "@executable_path/../Frameworks" "$CONTENTS/MacOS/Decks"
ditto "$BIN/Sparkle.framework" "$CONTENTS/Frameworks/Sparkle.framework"
cp LICENSE "$CONTENTS/Resources/Waves-LICENSE.txt"
cp .build/checkouts/Sparkle/LICENSE "$CONTENTS/Resources/Sparkle-LICENSE.txt"
cp PrivacyInfo.xcprivacy "$CONTENTS/Resources/"
if [ "${DECKS_STEMS:-0}" = 1 ]; then
  bash script/live-stems/build.sh "$CONTENTS"
fi
cat > "$CONTENTS/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>Decks</string>
  <key>CFBundleName</key><string>Decks</string>
  <key>CFBundleIdentifier</key><string>local.xavier577.decks</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>LSMinimumSystemVersion</key><string>14.2</string>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>LocalDeckMixer</key><true/>
  <key>NSAppleEventsUsageDescription</key>
  <string>Decks controls playback, reads timing when Timeline is on and opens saved links in selected players. It reads song details with Track info enabled and lists YouTube Music links when you choose Read tab.</string>
  <key>NSAudioCaptureUsageDescription</key>
  <string>Decks uses system audio to find playing apps and mix one or two selected players locally. No audio is saved or sent anywhere.</string>
</dict></plist>
PLIST
cat > "$STAGE/audio.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
  <key>com.apple.security.device.audio-input</key><true/>
</dict></plist>
PLIST
plutil -lint "$CONTENTS/Info.plist"
codesign --force --sign - --entitlements "$STAGE/audio.plist" "$BUNDLE"
codesign --verify --deep --strict "$BUNDLE"
# Browsers may write metadata when loading unpacked extensions. Keep it
# outside the signed app and only replace files owned by this build.
mkdir -p "$DEST/Extensions"
for browser in Chrome Safari; do
  folder="$DEST/Extensions/$browser"
  if [ -L "$DEST/Extensions" ] || [ -L "$folder" ]; then
    echo "Refusing a symlinked extension folder." >&2
    exit 1
  fi
  mkdir -p "$folder"
  for asset in manifest.json player.js background.js popup.html popup.js; do
    if [ -L "$folder/$asset" ]; then exit 1; fi
    source="Extensions/YouTubeMusic/$asset"
    if [ "$browser" = Safari ] && [ "$asset" = manifest.json ]; then
      source=Extensions/Safari/manifest.json
    fi
    if ! cmp -s "$source" "$folder/$asset"; then
      cp "$source" "$folder/$asset"
    fi
  done
done
if [ -d "$APP" ]; then mv "$APP" "$STAGE/previous.app"; fi
if ! mv "$BUNDLE" "$APP"; then
  if [ -d "$STAGE/previous.app" ]; then mv "$STAGE/previous.app" "$APP"; fi
  exit 1
fi
echo "Built $APP (local ad hoc signature)"
if [ "${1:-}" = --run ]; then /usr/bin/open "$APP"; fi
