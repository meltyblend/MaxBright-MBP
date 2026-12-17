#!/usr/bin/env bash
# Builds MaxBright.app into ./build. Pass "install" to also copy it to /Applications, launch it, and put the
# `maxbright` command on the PATH, or "release" to package it as build/MaxBright.zip for a GitHub release.
set -euo pipefail
cd "$(dirname "$0")"

usage() {
    echo "Usage: $0 [release | install]"
}

if [[ "$#" -gt 1 ]]; then
    usage >&2
    exit 1
fi

mode=""
if [[ "$#" -eq 1 ]]; then
    case "$1" in
        release|install)
            mode="$1"
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            usage >&2
            exit 1
            ;;
    esac
fi

swift build -c release --arch arm64
BIN="$(swift build -c release --arch arm64 --show-bin-path)/MaxBright"

APP="build/MaxBright.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/MaxBright"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp Resources/maxbright "$APP/Contents/Resources/maxbright"
chmod +x "$APP/Contents/Resources/maxbright"
codesign --force --sign - "$APP"
echo "Built $APP"

if [[ "$mode" == "release" ]]; then
    rm -f build/MaxBright.zip build/MaxBright.zip.sha256
    ditto -c -k --keepParent "$APP" build/MaxBright.zip
    (cd build && shasum -a 256 MaxBright.zip > MaxBright.zip.sha256)
    echo "Packaged build/MaxBright.zip and build/MaxBright.zip.sha256"
fi

if [[ "$mode" == "install" ]]; then
    BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' Resources/Info.plist)"
    UID_NUM="$(id -u)"
    if pgrep -u "$UID_NUM" -x MaxBright >/dev/null; then
        osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
        for _ in {1..25}; do
            pgrep -u "$UID_NUM" -x MaxBright >/dev/null || break
            sleep 0.2
        done
        if pgrep -u "$UID_NUM" -x MaxBright >/dev/null; then
            pkill -u "$UID_NUM" -x MaxBright >/dev/null 2>&1 || true
            for _ in {1..10}; do
                pgrep -u "$UID_NUM" -x MaxBright >/dev/null || break
                sleep 0.2
            done
        fi
    fi
    if [[ ! -w /Applications ]] || [[ -e /Applications/MaxBright.app && ! -w /Applications/MaxBright.app ]]; then
        echo "Error: /Applications/MaxBright.app is not writable. Rerun with sudo or check permissions." >&2
        exit 1
    fi
    rm -rf /Applications/MaxBright.app
    ditto "$APP" /Applications/MaxBright.app
    # Ad-hoc signed builds get a new identity each time, so an earlier Accessibility grant no longer matches.
    # Clear it so the new build can ask again.
    tccutil reset Accessibility "$BUNDLE_ID" >/dev/null 2>&1 || true
    open /Applications/MaxBright.app
    echo "Installed to /Applications/MaxBright.app"

    # Put the `maxbright` command on the PATH, linked into the installed app so it stays in step with it.
    for dir in /usr/local/bin /opt/homebrew/bin "$HOME/.local/bin"; do
        if [[ -d "$dir" && -w "$dir" && ":$PATH:" == *":$dir:"* ]]; then
            ln -sf /Applications/MaxBright.app/Contents/Resources/maxbright "$dir/maxbright"
            echo "Linked the maxbright command into $dir"
            exit 0
        fi
    done
    echo "To use the maxbright command, link it into a folder on your PATH:"
    echo "  ln -s /Applications/MaxBright.app/Contents/Resources/maxbright /usr/local/bin/maxbright"
fi
