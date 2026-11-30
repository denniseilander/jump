#!/bin/sh
set -e
cd "$(dirname "$0")/.."
CONFIG="${1:-release}"
VARIANT="${2:-prod}"

if [ "$VARIANT" = "dev" ]; then
  NAME="Jump Dev"
  BUNDLE_ID="io.github.denniseilander.jump.dev"
  DEFAULTS="io.github.denniseilander.jump.dev"
  SCHEME="jump-dev"
  ICON="Resources/AppIcon-Dev.png"
else
  NAME="Jump SSH"
  BUNDLE_ID="io.github.denniseilander.jump.app"
  DEFAULTS="io.github.denniseilander.jump"
  SCHEME="jump"
  ICON="Resources/AppIcon.png"
fi

swift build -c "$CONFIG" --product JumpApp
swift build -c "$CONFIG" --product jump
BIN="$(swift build -c "$CONFIG" --show-bin-path)"
APP="build/$NAME.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/JumpApp" "$APP/Contents/MacOS/$NAME"
cp "$BIN/jump" "$APP/Contents/Resources/jump"
ICONSET="$(mktemp -d)/AppIcon.iconset"
mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
  sips -z $size $size "$ICON" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
  sips -z $((size * 2)) $((size * 2)) "$ICON" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
cp Resources/AppIcon*.png "$APP/Contents/Resources/"
VERSION="$(sed -n 's/^public let jumpVersion = "\(.*\)"/\1/p' Sources/JumpCore/Doctor.swift)"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>$NAME</string>
  <key>CFBundleDisplayName</key><string>$NAME</string>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleExecutable</key><string>$NAME</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>JumpDefaultsSuite</key><string>$DEFAULTS</string>
  <key>JumpURLScheme</key><string>$SCHEME</string>
  <key>LSMinimumSystemVersion</key><string>15.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.developer-tools</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>CFBundleURLTypes</key>
  <array>
    <dict>
      <key>CFBundleURLName</key><string>$BUNDLE_ID</string>
      <key>CFBundleURLSchemes</key><array><string>$SCHEME</string></array>
    </dict>
  </array>
  <key>NSAppleEventsUsageDescription</key><string>Jump opens your SSH connections in Terminal or iTerm2.</string>
</dict>
</plist>
PLIST
codesign --force --sign - "$APP/Contents/Resources/jump"
codesign --force --sign - "$APP"
echo "$APP" > build/last-app-path
echo "$APP"
