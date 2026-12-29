#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="kb1"
BUNDLE_ID="com.kb1.app"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/${APP_NAME}.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

SWIFT_SCRIPT_FLAGS=()
SWIFT_BUILD_FLAGS=()
if [[ -n "${KB1_SANDBOX_CACHE:-}" ]]; then
    mkdir -p "${KB1_SANDBOX_CACHE}/mc" "${KB1_SANDBOX_CACHE}/spm-cache" "${KB1_SANDBOX_CACHE}/spm-cfg" "${KB1_SANDBOX_CACHE}/spm-sec"
    export CLANG_MODULE_CACHE_PATH="${KB1_SANDBOX_CACHE}/mc"
    export SWIFTPM_MODULECACHE_OVERRIDE="${KB1_SANDBOX_CACHE}/mc"
    export TMPDIR="${KB1_SANDBOX_CACHE}"
    SWIFT_SCRIPT_FLAGS+=(-module-cache-path "${KB1_SANDBOX_CACHE}/mc")
    SWIFT_BUILD_FLAGS+=(--disable-sandbox --cache-path "${KB1_SANDBOX_CACHE}/spm-cache" --config-path "${KB1_SANDBOX_CACHE}/spm-cfg" --security-path "${KB1_SANDBOX_CACHE}/spm-sec")
fi

echo "==> Building release binary..."
swift build --package-path "$ROOT_DIR" -c release "${SWIFT_BUILD_FLAGS[@]}" --product "$APP_NAME"
BIN_PATH="$(swift build --package-path "$ROOT_DIR" -c release "${SWIFT_BUILD_FLAGS[@]}" --show-bin-path)/$APP_NAME"

echo "==> Assembling $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp "$BIN_PATH" "$MACOS_DIR/$APP_NAME"
chmod +x "$MACOS_DIR/$APP_NAME"
cp "$ROOT_DIR/Packaging/Info.plist" "$CONTENTS_DIR/Info.plist"
printf 'APPL????' > "$CONTENTS_DIR/PkgInfo"

echo "==> Generating AppIcon.icns from AppIcon.svg..."
swift "${SWIFT_SCRIPT_FLAGS[@]}" "$ROOT_DIR/scripts/generate-icon.swift" \
    "$ROOT_DIR/Packaging/AppIcon.svg" \
    "$RESOURCES_DIR/AppIcon.icns"

SIGN_IDENTITY="${CODESIGN_IDENTITY:--}"
if [[ "$SIGN_IDENTITY" == "-" ]]; then
    echo "==> Ad-hoc code signing $APP_BUNDLE (stable identifier requirement)..."
    codesign --force --deep --sign - \
        --identifier "$BUNDLE_ID" \
        -r="designated => identifier \"$BUNDLE_ID\"" \
        "$APP_BUNDLE"
else
    echo "==> Code signing $APP_BUNDLE with identity '$SIGN_IDENTITY'..."
    codesign --force --deep --sign "$SIGN_IDENTITY" \
        --identifier "$BUNDLE_ID" \
        "$APP_BUNDLE"
fi

echo "==> Built: $APP_BUNDLE"
