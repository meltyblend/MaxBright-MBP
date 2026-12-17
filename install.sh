#!/usr/bin/env bash
# Installs the latest MaxBright release, adds the `maxbright` command and starts the app:
#   curl -fsSL https://raw.githubusercontent.com/meltyblend/MaxBright-MBP/main/install.sh | bash
# Running it again updates MaxBright. To remove it:
#   curl -fsSL https://raw.githubusercontent.com/meltyblend/MaxBright-MBP/main/install.sh | bash -s -- --uninstall
set -euo pipefail

REPO="meltyblend/MaxBright-MBP"
BUNDLE_ID="io.github.maxbright"
BIN_DIRS=(/usr/local/bin /opt/homebrew/bin "$HOME/.local/bin")

fail() {
    echo "MaxBright: $*" >&2
    exit 1
}

# Quitting restores the display: macOS resets the gamma table when the process exits.
quit_running_app() {
    local uid
    uid="$(id -u)"
    if ! pgrep -u "$uid" -x MaxBright >/dev/null; then
        return 0
    fi

    osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
    local i
    for i in {1..25}; do
        if ! pgrep -u "$uid" -x MaxBright >/dev/null; then
            return 0
        fi
        sleep 0.2
    done

    pkill -u "$uid" -x MaxBright >/dev/null 2>&1 || true
    for i in {1..10}; do
        if ! pgrep -u "$uid" -x MaxBright >/dev/null; then
            return 0
        fi
        sleep 0.2
    done
}

unregister_login_item() {
    local app_path="$1"
    local bin="$app_path/Contents/MacOS/MaxBright"
    [[ -x "$bin" ]] || return 0
    "$bin" --unregister-login-item >/dev/null 2>&1 &
    local pid=$!
    local i
    for i in {1..15}; do
        if ! kill -0 "$pid" 2>/dev/null; then
            wait "$pid" 2>/dev/null || true
            return 0
        fi
        sleep 0.2
    done
    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
}

mode="install"
case "${1:-}" in
    "")
        if [[ "$#" -gt 0 ]]; then
            fail "unknown argument: \"$1\". Usage: install.sh [--uninstall]"
        fi
        ;;
    --uninstall)
        if [[ "$#" -gt 1 ]]; then
            fail "unexpected arguments after --uninstall."
        fi
        mode="uninstall"
        ;;
    -h|--help)
        echo "Usage: install.sh [--uninstall]"
        exit 0
        ;;
    *)
        fail "unknown argument: $1. Usage: install.sh [--uninstall]"
        ;;
esac

if [[ "$mode" == "uninstall" ]]; then
    app_candidates=(/Applications/MaxBright.app "$HOME/Applications/MaxBright.app")

    protected_paths=()
    for installed_app in "${app_candidates[@]}"; do
        if [[ -e "$installed_app" ]]; then
            parent_dir="$(dirname "$installed_app")"
            if [[ ! -w "$parent_dir" || ! -w "$installed_app" ]]; then
                protected_paths+=("$installed_app")
            fi
        fi
    done
    for dir in "${BIN_DIRS[@]}"; do
        link="$dir/maxbright"
        if [[ -L "$link" && "$(readlink "$link")" == */MaxBright.app/* && ! -w "$dir" ]]; then
            protected_paths+=("$link")
        fi
    done
    if [[ "${#protected_paths[@]}" -gt 0 ]]; then
        fail "cannot uninstall because protected path(s) are not writable: ${protected_paths[*]}. Rerun with sudo or adjust permissions before uninstalling."
    fi

    for installed_app in "${app_candidates[@]}"; do
        if [[ -d "$installed_app" ]]; then
            unregister_login_item "$installed_app"
        fi
    done

    quit_running_app

    failed_paths=()
    for installed_app in "${app_candidates[@]}"; do
        if [[ -e "$installed_app" ]]; then
            if ! rm -rf "$installed_app" 2>/dev/null; then
                failed_paths+=("$installed_app")
            fi
        fi
    done

    for dir in "${BIN_DIRS[@]}"; do
        link="$dir/maxbright"
        if [[ -L "$link" && "$(readlink "$link")" == */MaxBright.app/* ]]; then
            if ! rm -f "$link" 2>/dev/null; then
                failed_paths+=("$link")
            fi
        fi
    done

    defaults delete "$BUNDLE_ID" >/dev/null 2>&1 || true
    tccutil reset Accessibility "$BUNDLE_ID" >/dev/null 2>&1 || true

    if [[ "${#failed_paths[@]}" -gt 0 ]]; then
        fail "could not remove protected path(s): ${failed_paths[*]}. Rerun with sudo or remove them manually."
    fi

    echo "MaxBright has been uninstalled."
    exit 0
fi

[[ "$(uname -s)" == Darwin ]] || fail "MaxBright only runs on macOS."
[[ "$(sysctl -n hw.optional.arm64 2>/dev/null)" == 1 ]] || fail "MaxBright needs an Apple silicon Mac."
(( $(sw_vers -productVersion | cut -d. -f1) >= 13 )) || fail "MaxBright needs macOS 13 Ventura or later."

APP_DIR=/Applications
if [[ -e "/Applications/MaxBright.app" ]]; then
    [[ -w "/Applications" && -w "/Applications/MaxBright.app" ]] \
        || fail "/Applications/MaxBright.app is not writable. Rerun with sudo or remove it first."
elif [[ ! -w "$APP_DIR" ]]; then
    APP_DIR="$HOME/Applications"
fi
APP="$APP_DIR/MaxBright.app"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

echo "Downloading MaxBright…"
curl -fsSL "https://github.com/$REPO/releases/latest/download/MaxBright.zip" -o "$tmp/MaxBright.zip" \
    || fail "the download failed. Check your connection and try again."
if curl -fsSL "https://github.com/$REPO/releases/latest/download/MaxBright.zip.sha256" -o "$tmp/MaxBright.zip.sha256" 2>/dev/null; then
    expected_sha="$(awk '{print $1}' "$tmp/MaxBright.zip.sha256" | tr -d '\r' | tr '[:upper:]' '[:lower:]')"
    actual_sha="$(shasum -a 256 "$tmp/MaxBright.zip" | awk '{print $1}')"
    if [[ -z "$expected_sha" || ! "$expected_sha" =~ ^[0-9a-f]{64}$ || "$expected_sha" != "$actual_sha" ]]; then
        fail "checksum verification failed for MaxBright.zip."
    fi
else
    echo "Warning: MaxBright.zip.sha256 was not found in the release; skipping checksum verification." >&2
fi
ditto -x -k "$tmp/MaxBright.zip" "$tmp"
[[ -d "$tmp/MaxBright.app" ]] || fail "the download didn't contain MaxBright.app."

quit_running_app
mkdir -p "$APP_DIR"
rm -rf "$APP"
ditto "$tmp/MaxBright.app" "$APP"
# curl doesn't mark downloads as quarantined, but clear the flag in case the zip arrived some other way, since
# MaxBright isn't notarized and Gatekeeper would refuse to open it.
xattr -dr com.apple.quarantine "$APP" 2>/dev/null || true
# Each release has a new ad-hoc signature, so an Accessibility grant for an earlier version no longer matches.
# Clear it so the new version can ask again.
tccutil reset Accessibility "$BUNDLE_ID" >/dev/null 2>&1 || true

linked=""
for dir in "${BIN_DIRS[@]}"; do
    if [[ -d "$dir" && -w "$dir" && ":$PATH:" == *":$dir:"* ]]; then
        ln -sf "$APP/Contents/Resources/maxbright" "$dir/maxbright"
        linked="$dir/maxbright"
        break
    fi
done

open "$APP"

echo
echo "MaxBright is installed in $APP_DIR and running in the menu bar (the sun icon)."
if [[ -n "$linked" ]]; then
    echo "Control it from the terminal with \`maxbright\`. Try \`maxbright --help\`."
else
    echo "To use the maxbright command, link it into a folder on your PATH:"
    echo "  ln -s \"$APP/Contents/Resources/maxbright\" /usr/local/bin/maxbright"
fi
echo "To boost with F1/F2 past full brightness, allow MaxBright under"
echo "System Settings › Privacy & Security › Accessibility when it asks."
