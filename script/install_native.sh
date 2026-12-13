#!/usr/bin/env bash
# Personal installation. Existing installations may be updated explicitly.
set -euo pipefail
cd "$(dirname "$0")/.."
name="FileBot Native.app"
app="$HOME/Applications/$name"
cli="$HOME/.local/bin/filebot-native"
target="$app/Contents/MacOS/filebot-native"
if [[ -e "$cli" || -L "$cli" ]]; then
    if [[ ! -L "$cli" || "$(readlink "$cli")" != "$target" ]]; then
        echo "A different executable already exists at $cli" >&2
        exit 1
    fi
fi
if [[ -e "$app" || -L "$app" ]]; then
    if [[ "$#" != 1 || "$1" != --update || -L "$app" ]]; then
        echo "Installation already exists. Quit FileBot Native and use --update to replace this personal build." >&2
        exit 1
    fi
    [[ "$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" == local.filebot.native ]]
    for pid in $(pgrep -x FileBotMac || true); do
        if [[ "$(ps -p "$pid" -o comm=)" == "$app/Contents/MacOS/FileBotMac" ]]; then
            echo "Quit the installed FileBot Native before updating." >&2
            exit 1
        fi
    done
fi
CONFIGURATION=release ./script/build_and_run.sh --build
mkdir -p "$HOME/Applications" "$HOME/.local/bin"
stage="$(mktemp -d "$HOME/Applications/.filebot-native.XXXXXXXX")"
trap 'if [[ ! -e "$stage/previous.app" ]]; then rm -rf "$stage"; fi' EXIT
ditto "dist/$name" "$stage/$name"
codesign --verify --strict --deep "$stage/$name"
if [[ -e "$app" ]]; then mv "$app" "$stage/previous.app"; fi
if ! mv "$stage/$name" "$app"; then
    if [[ -e "$stage/previous.app" && ! -e "$app" ]]; then mv "$stage/previous.app" "$app"; fi
    exit 1
fi
if [[ ! -L "$cli" ]]; then ln -s "$target" "$cli"; fi
"$cli" --help >/dev/null
if [[ -e "$stage/previous.app" ]]; then
    backup="$HOME/Library/Application Support/FileBot Native/Backups"
    mkdir -p "$backup"
    mv "$stage/previous.app" "$backup/FileBot Native $(date +%Y%m%d-%H%M%S).app"
fi
echo "Installed $app and $cli"
/usr/bin/open "$app"
