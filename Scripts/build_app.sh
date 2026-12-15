#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="Launchpad"
APP_VERSION="${1:-1.0.0}"
APP_VERSION="${APP_VERSION#v}"
GITHUB_REPO="${2:-sangikousenuser/mac-launchpad}"
BUILD_NUMBER="${GITHUB_RUN_NUMBER:-1}"

APP_BUNDLE="$ROOT_DIR/$APP_NAME.app"
BUILD_DIR="$ROOT_DIR/.build/release"
ICONSET_DIR="$ROOT_DIR/.build/AppIcon.iconset"

cd "$ROOT_DIR"

echo "1. Building release binary (v$APP_VERSION)..."
swift build -c release

echo "2. Generating Launchpad app icon..."
rm -rf "$ICONSET_DIR"
swift "$ROOT_DIR/Scripts/generate_icon.swift" "$ICONSET_DIR"
iconutil -c icns "$ICONSET_DIR" -o "$ROOT_DIR/.build/AppIcon.icns"

echo "3. Assembling $APP_NAME.app bundle..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS"
mkdir -p "$APP_BUNDLE/Contents/Resources"

cp "$BUILD_DIR/Launchpad" "$APP_BUNDLE/Contents/MacOS/Launchpad"
cp "$ROOT_DIR/.build/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"

cat > "$APP_BUNDLE/Contents/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>ja</string>
    <key>CFBundleDisplayName</key>
    <string>Launchpad</string>
    <key>CFBundleExecutable</key>
    <string>Launchpad</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.local.maclaunchpad</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>Launchpad</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>GitHubRepo</key>
    <string>${GITHUB_REPO}</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <true/>
</dict>
</plist>
EOF

echo "4. Code-signing (ad-hoc)..."
codesign --force --deep --sign - "$APP_BUNDLE"

echo "Done! Built: $APP_BUNDLE (v$APP_VERSION)"
