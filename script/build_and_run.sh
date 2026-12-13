#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
MODE="${1:-run}"
CONFIG="${CONFIGURATION:-debug}"
NAME="FileBot Native"
ID="local.filebot.native"
APP="$PWD/dist/$NAME.app"
EXE="$APP/Contents/MacOS/FileBotMac"
DATA="src/main/resources/dev/davamu/filebotpro/data"
case "$MODE" in
  run|--verify|--logs|--telemetry|--debug|--build) ;;
  *) echo "usage: $0 [--build|--verify|--debug|--logs|--telemetry]" >&2; exit 2 ;;
esac
if ! command -v xz >/dev/null; then
    echo "Install xz for build-time catalog extraction with brew install xz" >&2
    exit 1
fi

swift build -c "$CONFIG"
BIN="$(swift build -c "$CONFIG" --show-bin-path)"
mkdir -p dist
STAGE="$(mktemp -d "$PWD/dist/.stage.XXXXXXXX")"
trap 'rm -rf "$STAGE"' EXIT
BUNDLE="$STAGE/$NAME.app"
RES="$BUNDLE/Contents/Resources"
mkdir -p "$BUNDLE/Contents/MacOS" "$RES"
cp "$BIN/FileBotMac" "$BIN/filebot-native" "$BUNDLE/Contents/MacOS/"
mkdir -p "$RES/Logos"
cp packaging/native/Logos/*.svg "$RES/Logos/"
cp packaging/native/AppIcon.icns packaging/native/Assets.car LICENSE.md THIRD_PARTY_NOTICES.md NATIVE.md "$DATA/anidb.LICENSE.txt" "$RES/"
for catalog in moviedb anidb; do
    xz -dc "$DATA/$catalog.txt.xz" > "$RES/$catalog.txt"
    test -s "$RES/$catalog.txt"
done
cat > "$BUNDLE/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>FileBotMac</string>
    <key>CFBundleIdentifier</key><string>$ID</string>
    <key>CFBundleName</key><string>$NAME</string>
    <key>CFBundleDisplayName</key><string>$NAME</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleIconName</key><string>AppIcon</string>
    <key>CFBundleVersion</key><string>3</string>
    <key>CFBundleShortVersionString</key><string>0.2.1</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>CFBundleDocumentTypes</key>
    <array><dict>
        <key>CFBundleTypeName</key><string>Media</string>
        <key>CFBundleTypeRole</key><string>Viewer</string>
        <key>LSHandlerRank</key><string>Alternate</string>
        <key>LSItemContentTypes</key>
        <array><string>public.movie</string><string>public.audio</string><string>org.matroska.mkv</string><string>public.folder</string><string>org.matroska.srt</string></array>
    </dict></array>
</dict></plist>
PLIST
plutil -lint "$BUNDLE/Contents/Info.plist"
codesign --force --sign - "$BUNDLE/Contents/MacOS/filebot-native"
codesign --force --sign - "$BUNDLE"
codesign --verify --deep --strict "$BUNDLE"
# Only stop a development copy launched from this checkout. Never stop the installed app.
if [[ "$MODE" != --build ]]; then
    for pid in $(pgrep -x FileBotMac || true); do
        if [[ "$(ps -p "$pid" -o comm=)" == "$EXE" ]]; then kill -TERM "$pid"; fi
    done
fi
if [[ -e "$APP" ]]; then
    [[ ! -L "$APP" && "$(plutil -extract CFBundleIdentifier raw "$APP/Contents/Info.plist")" == "$ID" ]]
    mv "$APP" "$STAGE/previous.app"
fi
mv "$BUNDLE" "$APP"
echo "$APP"
case "$MODE" in
  --build) exit 0 ;;
  --debug) exec lldb -- "$EXE" ;;
esac
/usr/bin/open -n "$APP"
case "$MODE" in
  --verify)
    sleep 2
    for pid in $(pgrep -x FileBotMac || true); do
        if [[ "$(ps -p "$pid" -o comm=)" == "$EXE" ]]; then exit 0; fi
    done
    echo "Could not verify the newly launched app." >&2
    exit 1 ;;
  --logs) /usr/bin/log stream --info --style compact --predicate 'process == "FileBotMac"' ;;
  --telemetry) /usr/bin/log stream --info --style compact --predicate "subsystem == \"$ID\"" ;;
esac
