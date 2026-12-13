#!/usr/bin/env bash
# All sample files live in a temporary directory. No service accounts are needed.
set -euo pipefail
cd "$(dirname "$0")/.."
swift test -c release
CONFIGURATION=release ./script/build_and_run.sh --build
app="$PWD/dist/FileBot Native.app"
cli="$app/Contents/MacOS/filebot-native"
resources="$app/Contents/Resources"
for key in CFBundleIconFile CFBundleIconName; do
    test "$(plutil -extract "$key" raw "$app/Contents/Info.plist")" = AppIcon
done
cmp packaging/native/AppIcon.icns "$resources/AppIcon.icns"
cmp packaging/native/Assets.car "$resources/Assets.car"
for logo in plex plex-light jellyfin kodi emby; do
    cmp "packaging/native/Logos/$logo.svg" "$resources/Logos/$logo.svg"
done
sample="$(mktemp -d)"
trap 'rm -rf "$sample"' EXIT
mkdir "$sample/Input" "$sample/Library"
printf 'movie\n' > "$sample/Input/The.Matrix.1999.mkv"
printf 'subtitle\n' > "$sample/Input/The.Matrix.1999.en.srt"
ln -s "$cli" "$sample/filebot-native"
PATH="$sample:$PATH" filebot-native rename "$sample/Input" --match --output "$sample/Library" > "$sample/preview.txt"
grep -F 'Movies/The Matrix (1999) {tmdb-603}/The Matrix (1999).mkv' "$sample/preview.txt"
grep -F 'Movies/The Matrix (1999) {tmdb-603}/The Matrix (1999).en.srt' "$sample/preview.txt"
if "$cli" rename "$sample/Input" --output "$sample/Library" --action test --apply 2>/dev/null; then
    echo "Contradictory preview and apply flags were accepted" >&2
    exit 1
fi
if "$cli" watch "$sample/Input" --output "$sample/Input" --apply 2>/dev/null; then
    echo "A watcher accepted overlapping folders" >&2
    exit 1
fi
test -z "$(ls -A "$sample/Library")"
"$cli" checksum "$sample/Input" > "$sample/checksums.sha256"
mv "$sample/checksums.sha256" "$sample/Input"
"$cli" verify "$sample/Input/checksums.sha256"
for exe in "$app/Contents/MacOS/"*; do
    if otool -L "$exe" | grep -Ei 'lib(jvm|jli|java)'; then exit 1; fi
done
codesign --verify --deep --strict "$app"
echo "Native release checks passed."
