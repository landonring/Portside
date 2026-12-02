#!/bin/bash
#
# Portside installer / updater / uninstaller.
#
# Downloads or reads a local zip, verifies its SHA-256 and code signature, then
# installs to /Applications (falling back to ~/Applications).
#
set -euo pipefail

SCRIPT_VERSION="1.5.2"
APP_NAME="Portside"
EXECUTABLE="Portside"
BUNDLE_ID="com.landonring.portside"
DEFAULT_BASE_URL="https://github.com/landonring/Portside/releases/latest/download"

SOURCE=""
PREFIX=""
DO_UNINSTALL=0
DO_PURGE=0
NO_LAUNCH=0
SKIP_CHECKSUM=0
EXPECTED_CHECKSUM=""

WORK_DIR=""

info() { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mwarning:\033[0m %s\n' "$*" >&2; }
fail() { printf '\033[1;31merror:\033[0m %s\n' "$*" >&2; exit 1; }

usage() {
    cat <<USAGE
Portside installer v${SCRIPT_VERSION}

Usage: install.sh [path-or-url] [options]

  path-or-url        A local .zip, or a URL to one. Defaults to the latest release.
  --prefix DIR       Install into DIR instead of /Applications or ~/Applications.
  --uninstall        Remove the application.
  --purge            Remove the application and its local preferences.
  --no-launch        Install without opening the app.
  --skip-checksum    Install without verifying the SHA-256.
  --checksum SHA     Require this expected SHA-256.
  -h, --help         Show this help.
  --version          Show the script version.
USAGE
}

cleanup() {
    if [ -n "$WORK_DIR" ] && [ -d "$WORK_DIR" ]; then
        rm -rf "$WORK_DIR"
    fi
}
trap cleanup EXIT

# MARK: - Arguments

while [ $# -gt 0 ]; do
    case "$1" in
        --prefix)
            [ $# -ge 2 ] || fail "--prefix needs a directory"
            PREFIX="$2"
            shift 2
            ;;
        --uninstall)    DO_UNINSTALL=1; shift ;;
        --purge)        DO_UNINSTALL=1; DO_PURGE=1; shift ;;
        --no-launch)    NO_LAUNCH=1; shift ;;
        --skip-checksum) SKIP_CHECKSUM=1; shift ;;
        --checksum)
            [ $# -ge 2 ] || fail "--checksum needs a value"
            EXPECTED_CHECKSUM="$2"
            shift 2
            ;;
        -h|--help)      usage; exit 0 ;;
        --version)      echo "$SCRIPT_VERSION"; exit 0 ;;
        -*)             fail "Unknown option: $1" ;;
        *)
            [ -z "$SOURCE" ] || fail "Only one path or URL may be given"
            SOURCE="$1"
            shift
            ;;
    esac
done

[ "$(uname -s)" = "Darwin" ] || fail "Portside runs on macOS only."
info "macOS $(sw_vers -productVersion) on $(uname -m)"

# MARK: - Destination

if [ -n "$PREFIX" ]; then
    DEST_DIR="$PREFIX"
elif [ -w "/Applications" ]; then
    DEST_DIR="/Applications"
else
    DEST_DIR="$HOME/Applications"
fi
TARGET="${DEST_DIR}/${APP_NAME}.app"

quit_running_app() {
    if pgrep -x "$EXECUTABLE" >/dev/null 2>&1; then
        info "Quitting running ${APP_NAME}"
        osascript -e "quit app \"${APP_NAME}\"" >/dev/null 2>&1 || true
        for _ in $(seq 1 20); do
            pgrep -x "$EXECUTABLE" >/dev/null 2>&1 || break
            sleep 0.1
        done
        if pgrep -x "$EXECUTABLE" >/dev/null 2>&1; then
            pkill -x "$EXECUTABLE" 2>/dev/null || true
            sleep 0.3
        fi
    fi
}

# MARK: - Uninstall

if [ "$DO_UNINSTALL" -eq 1 ]; then
    quit_running_app

    if [ -d "$TARGET" ]; then
        info "Removing ${TARGET}"
        rm -rf "$TARGET"
    else
        warn "Nothing installed at ${TARGET}"
    fi

    rm -f "$HOME/Library/LaunchAgents/${BUNDLE_ID}.plist"

    if [ "$DO_PURGE" -eq 1 ]; then
        info "Removing local preferences"
        defaults delete "$BUNDLE_ID" >/dev/null 2>&1 || true
        rm -rf "$HOME/Library/Application Support/${APP_NAME}"
        rm -f "$HOME/Library/Preferences/${BUNDLE_ID}.plist"
    fi

    echo ""
    info "${APP_NAME} removed"
    exit 0
fi

# MARK: - Fetch

WORK_DIR="$(mktemp -d)"

if [ -z "$SOURCE" ]; then
    info "Looking up the latest release"
    curl -fL --retry 3 --silent --show-error \
        "${DEFAULT_BASE_URL}/SHA256SUMS" -o "${WORK_DIR}/SHA256SUMS" \
        || fail "Could not reach ${DEFAULT_BASE_URL}/SHA256SUMS"

    ZIP_NAME="$(awk '/\.zip$/ {print $2}' "${WORK_DIR}/SHA256SUMS" | head -1)"
    [ -n "$ZIP_NAME" ] || fail "SHA256SUMS does not list a .zip payload"

    SOURCE="${DEFAULT_BASE_URL}/${ZIP_NAME}"
    info "Downloading ${ZIP_NAME}"
elif [ -f "$SOURCE" ]; then
    info "Installing from local file"
    if [ -f "$(dirname "$SOURCE")/SHA256SUMS" ]; then
        cp "$(dirname "$SOURCE")/SHA256SUMS" "${WORK_DIR}/SHA256SUMS"
    fi
fi

ARCHIVE="${WORK_DIR}/payload.zip"

case "$SOURCE" in
    http://*|https://*)
        curl -fL --retry 3 --progress-bar "$SOURCE" -o "$ARCHIVE" \
            || fail "Download failed: ${SOURCE}"
        ;;
    *)
        cp "$SOURCE" "$ARCHIVE" || fail "Could not read ${SOURCE}"
        ;;
esac

[ -f "$ARCHIVE" ] || fail "No archive to install"

# MARK: - Verify

if [ -n "$EXPECTED_CHECKSUM" ]; then
    ACTUAL="$(shasum -a 256 "$ARCHIVE" | awk '{print $1}')"
    [ "$ACTUAL" = "$EXPECTED_CHECKSUM" ] \
        || fail "Checksum mismatch: expected ${EXPECTED_CHECKSUM}, got ${ACTUAL}"
    info "Checksum matches the expected value"
elif [ "$SKIP_CHECKSUM" -eq 1 ]; then
    warn "Skipping checksum verification"
elif [ -f "${WORK_DIR}/SHA256SUMS" ]; then
    ACTUAL="$(shasum -a 256 "$ARCHIVE" | awk '{print $1}')"
    if grep -q "$ACTUAL" "${WORK_DIR}/SHA256SUMS"; then
        info "SHA-256 verified"
    else
        fail "SHA-256 mismatch against SHA256SUMS"
    fi
else
    warn "No SHA256SUMS available for this archive; skipping checksum"
fi

info "Unpacking"
ditto -x -k "$ARCHIVE" "$WORK_DIR/unpacked" || fail "Could not unpack the archive"

APP_SOURCE="$(find "$WORK_DIR/unpacked" -maxdepth 1 -name '*.app' -type d | head -1)"
[ -n "$APP_SOURCE" ] || fail "Archive does not contain an .app bundle"
[ -x "${APP_SOURCE}/Contents/MacOS/${EXECUTABLE}" ] || fail "Bundle is missing its executable"

if codesign --verify --deep --strict "$APP_SOURCE" 2>/dev/null; then
    info "Code signature verified"
else
    warn "Code signature is not valid; continuing (ad-hoc builds may report this)"
fi

# MARK: - Install

mkdir -p "$DEST_DIR"
quit_running_app

info "Installing to ${TARGET}"
# Stage next to the destination, then rename into place: rm + ditto alone would
# leave the app missing for the length of the copy.
STAGED="${DEST_DIR}/.${APP_NAME}.installing"
rm -rf "$STAGED"
ditto "$APP_SOURCE" "$STAGED"
xattr -dr com.apple.quarantine "$STAGED" 2>/dev/null || true
rm -rf "$TARGET"
mv "$STAGED" "$TARGET"

INSTALLED_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' \
    "${TARGET}/Contents/Info.plist" 2>/dev/null || echo "unknown")"

echo ""
info "${APP_NAME} ${INSTALLED_VERSION} installed at ${TARGET}"
echo "    local data   ~/Library/Preferences/${BUNDLE_ID}.plist"
echo "    update       re-run this script"
echo "    uninstall    install.sh --uninstall"
echo "    purge        install.sh --purge"

if [ "$NO_LAUNCH" -eq 0 ]; then
    info "Launching"
    open "$TARGET"
fi
