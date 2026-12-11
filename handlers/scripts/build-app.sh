#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIG="${1:-release}"
VERSION="$(<VERSION)"
swift build -c "$CONFIG" --product Handlers
swift build -c "$CONFIG" --product HandlersHelper
BINDIR="$(swift build -c "$CONFIG" --show-bin-path)"
BIN="$BINDIR/Handlers"
HELPER_ID="dev.handlers.Handlers.helper"
SIGN_ID="${CODESIGN_IDENTITY:--}"
APP="build/Handlers.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Library/LaunchDaemons"
cp "$BIN" "$APP/Contents/MacOS/Handlers"
cp "$BINDIR/HandlersHelper" "$APP/Contents/MacOS/HandlersHelper"
cat > "$APP/Contents/Library/LaunchDaemons/$HELPER_ID.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$HELPER_ID</string>
  <key>BundleProgram</key><string>Contents/MacOS/HandlersHelper</string>
  <key>MachServices</key><dict><key>$HELPER_ID</key><true/></dict>
  <key>AssociatedBundleIdentifiers</key><array><string>dev.handlers.Handlers</string></array>
</dict>
</plist>
PLIST
cp Assets/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Handlers</string>
  <key>CFBundleDisplayName</key><string>Handlers</string>
  <key>CFBundleIdentifier</key><string>dev.handlers.Handlers</string>
  <key>CFBundleExecutable</key><string>Handlers</string>
  <key>CFBundleIconFile</key><string>AppIcon.icns</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST
codesign --force --options runtime --identifier "$HELPER_ID" --sign "$SIGN_ID" "$APP/Contents/MacOS/HandlersHelper"
codesign --force --options runtime --sign "$SIGN_ID" "$APP"
echo "Built $APP"
