#!/bin/bash
#
# Builds Portside into dist/: a universal .app bundle, a zipped payload and
# SHA256SUMS. Signing follows whatever identity this Mac has; ad-hoc otherwise.
#
set -euo pipefail

cd "$(dirname "$0")"

APP_NAME="Portside"
EXECUTABLE="Portside"
BUNDLE_ID="com.landonring.portside"
VERSION="1.5.2"
MIN_MACOS="13.0"
BUILD_NUMBER="$(date +%Y%m%d%H%M)"

DIST_DIR="dist"
APP_BUNDLE="${DIST_DIR}/${APP_NAME}.app"
ZIP_PATH="${DIST_DIR}/${APP_NAME}-${VERSION}.zip"
ICON_SOURCE="Sources/Portside/Resources/icon-1024.png"

ARM_SCRATCH=".build-arm64"
X86_SCRATCH=".build-x86_64"

info()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
warn()  { printf '\033[1;33mwarning:\033[0m %s\n' "$*" >&2; }
fail()  { printf '\033[1;31merror:\033[0m %s\n' "$*" >&2; exit 1; }

# MARK: - Compile

build_arch() {
    local arch="$1"
    local scratch="$2"
    swift build -c release --arch "$arch" --scratch-path "$scratch" >/dev/null
}

bin_path() {
    local arch="$1"
    local scratch="$2"
    swift build -c release --arch "$arch" --scratch-path "$scratch" --show-bin-path
}

info "Building arm64"
ARM_BINARY=""
if build_arch arm64 "$ARM_SCRATCH"; then
    ARM_BINARY="$(bin_path arm64 "$ARM_SCRATCH")/${EXECUTABLE}"
    [ -f "$ARM_BINARY" ] || ARM_BINARY=""
else
    warn "arm64 build failed; shipping x86_64 only"
fi

info "Building x86_64"
build_arch x86_64 "$X86_SCRATCH"
X86_BINARY="$(bin_path x86_64 "$X86_SCRATCH")/${EXECUTABLE}"
[ -f "$X86_BINARY" ] || fail "x86_64 binary not found at ${X86_BINARY}"

# MARK: - Bundle

info "Assembling ${APP_NAME}.app"
rm -rf "$DIST_DIR"
mkdir -p "${APP_BUNDLE}/Contents/MacOS" "${APP_BUNDLE}/Contents/Resources"

STAGED_BINARY="${DIST_DIR}/${EXECUTABLE}.staged"
if [ -n "$ARM_BINARY" ]; then
    lipo -create "$ARM_BINARY" "$X86_BINARY" -output "$STAGED_BINARY"
else
    cp "$X86_BINARY" "$STAGED_BINARY"
fi
mv "$STAGED_BINARY" "${APP_BUNDLE}/Contents/MacOS/${EXECUTABLE}"
chmod +x "${APP_BUNDLE}/Contents/MacOS/${EXECUTABLE}"

if [ -f "$ICON_SOURCE" ]; then
    ICONSET_DIR="$(mktemp -d)/AppIcon.iconset"
    mkdir -p "$ICONSET_DIR"
    for dimension in 16 32 128 256 512; do
        sips -z "$dimension" "$dimension" "$ICON_SOURCE" \
            --out "${ICONSET_DIR}/icon_${dimension}x${dimension}.png" >/dev/null
        sips -z "$((dimension * 2))" "$((dimension * 2))" "$ICON_SOURCE" \
            --out "${ICONSET_DIR}/icon_${dimension}x${dimension}@2x.png" >/dev/null
    done
    iconutil -c icns "$ICONSET_DIR" -o "${APP_BUNDLE}/Contents/Resources/AppIcon.icns"
else
    warn "no source icon at ${ICON_SOURCE}; bundle will have no icon"
fi

cat > "${APP_BUNDLE}/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleDisplayName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleExecutable</key>
    <string>${EXECUTABLE}</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>LSMinimumSystemVersion</key>
    <string>${MIN_MACOS}</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.developer-tools</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSHumanReadableCopyright</key>
    <string>Copyright © $(date +%Y) Portside. All rights reserved.</string>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsLocalNetworking</key>
        <true/>
    </dict>
</dict>
</plist>
PLIST

printf 'APPL????' > "${APP_BUNDLE}/Contents/PkgInfo"

# MARK: - Sign

info "Signing"
IDENTITY=""
if security find-identity -v -p codesigning 2>/dev/null | grep -q "Developer ID Application"; then
    IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null \
        | grep "Developer ID Application" | head -1 | sed -E 's/.*"(.*)"/\1/')"
elif security find-identity -v -p codesigning 2>/dev/null | grep -q "Apple Development"; then
    IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null \
        | grep "Apple Development" | head -1 | sed -E 's/.*"(.*)"/\1/')"
fi

if [ -n "$IDENTITY" ]; then
    echo "    using identity: ${IDENTITY}"
    codesign --force --deep --options runtime --timestamp --sign "$IDENTITY" "$APP_BUNDLE" 2>/dev/null \
        || codesign --force --deep --sign "$IDENTITY" "$APP_BUNDLE"
else
    echo "    no signing identity found, using ad-hoc signature"
    codesign --force --deep --sign - "$APP_BUNDLE"
fi

codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE" 2>&1 | sed 's/^/    /'

# MARK: - Package

info "Packaging"
ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$ZIP_PATH"
cp install.sh "${DIST_DIR}/install.sh"
chmod +x "${DIST_DIR}/install.sh"

(
    cd "$DIST_DIR"
    shasum -a 256 "$(basename "$ZIP_PATH")" > SHA256SUMS
)

ARCHS="$(lipo -archs "${APP_BUNDLE}/Contents/MacOS/${EXECUTABLE}")"
SIZE="$(du -h "$ZIP_PATH" | cut -f1)"

echo ""
info "Built ${APP_NAME} ${VERSION} (${ARCHS}), ${SIZE} compressed"
echo "    app        ${APP_BUNDLE}"
echo "    payload    ${ZIP_PATH}"
echo "    checksums  ${DIST_DIR}/SHA256SUMS"
echo ""
echo "    Install locally:  ./dist/install.sh --no-launch"
echo ""
echo "    Release assets to upload:"
echo "      install.sh"
echo "      $(basename "$ZIP_PATH")"
echo "      SHA256SUMS"
