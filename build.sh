#!/bin/zsh
# Builds Ledge.app and installs it to ~/Applications. Needs only the Xcode Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release
BIN=$(swift build -c release --show-bin-path)
"$BIN/Ledge" --self-test

APP=build/Ledge.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/Ledge" "$APP/Contents/MacOS/Ledge"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>Ledge</string>
  <key>CFBundleDisplayName</key><string>Ledge</string>
  <key>CFBundleIdentifier</key><string>com.naman.ledge</string>
  <key>CFBundleExecutable</key><string>Ledge</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST

# Ad-hoc signature: enough to run on this Mac. (Permissions macOS grants are tied to the signature, so a
# rebuild may ask again; a stable local identity like NotchPad's can be added later.)
codesign --force --deep --sign - "$APP"
mkdir -p ~/Applications
# Stop the running one and wait for it to go (it gives the Mac's Dock back on its way out).
pkill -x Ledge 2>/dev/null || true
for i in {1..50}; do pgrep -x Ledge >/dev/null || break; sleep 0.1; done
rm -rf ~/Applications/Ledge.app
cp -R "$APP" ~/Applications/Ledge.app
echo "Installed ~/Applications/Ledge.app"
