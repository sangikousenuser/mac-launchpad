#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_BUNDLE="$ROOT_DIR/Launchpad.app"

if [ ! -d "$APP_BUNDLE" ]; then
    echo "Error: $APP_BUNDLE not found. Run ./Scripts/build_app.sh first." >&2
    exit 1
fi

APP_VERSION="${1:-$(plutil -extract CFBundleShortVersionString raw "$APP_BUNDLE/Contents/Info.plist")}"
APP_VERSION="${APP_VERSION#v}"

DIST_DIR="$ROOT_DIR/dist"
STAGING_DIR="$ROOT_DIR/.build/dmg_staging"
DMG_NAME="Launchpad-v${APP_VERSION}.dmg"
DMG_PATH="$DIST_DIR/$DMG_NAME"

mkdir -p "$DIST_DIR"
rm -rf "$STAGING_DIR" "$DMG_PATH"
mkdir -p "$STAGING_DIR"

echo "1. Staging Launchpad.app and Applications link..."
ditto "$APP_BUNDLE" "$STAGING_DIR/Launchpad.app"
ln -s /Applications "$STAGING_DIR/Applications"

echo "2. Creating compressed DMG: $DMG_PATH..."
hdiutil create \
    -volname "Launchpad v${APP_VERSION}" \
    -srcfolder "$STAGING_DIR" \
    -ov \
    -format UDZO \
    "$DMG_PATH"

rm -rf "$STAGING_DIR"

echo "3. Generating SHA-256 checksum..."
(cd "$DIST_DIR" && shasum -a 256 "$DMG_NAME" > "${DMG_NAME}.sha256")

echo "Done! DMG created at: $DMG_PATH"
