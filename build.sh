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
  <key>NSCalendarsFullAccessUsageDescription</key><string>Ledge shows your next events on the dock and adds events you ask for. Nothing leaves your Mac.</string>
  <key>NSCalendarsUsageDescription</key><string>Ledge shows your next events on the dock and adds events you ask for. Nothing leaves your Mac.</string>
  <key>NSRemindersFullAccessUsageDescription</key><string>Ledge shows your reminders on the dock, ticks them off and adds ones you ask for. Nothing leaves your Mac.</string>
  <key>NSContactsUsageDescription</key><string>Ledge shows the people you pick on the dock, starts calls and messages with them, and looks up a number when you ask it to draft a message. Nothing leaves your Mac.</string>
  <key>NSAppleEventsUsageDescription</key><string>Ledge does what you ask in other apps (adds a note, switches dark mode) and shows your unread mail count and latest note on the dock.</string>
  <key>NSMicrophoneUsageDescription</key><string>Ledge shows your microphone level and records voice notes when you click those widgets. Nothing leaves your Mac.</string>
  <key>NSRemindersUsageDescription</key><string>Ledge shows your reminders on the dock, ticks them off and adds ones you ask for. Nothing leaves your Mac.</string>
</dict></plist>
PLIST

# Sign with the stable local identity NotchPad set up (notchpad/scripts/setup-signing.sh), so macOS keeps the
# permissions you give Ledge (Accessibility, for minimised windows and badges) across rebuilds. An ad-hoc signature
# changes with every build and macOS then forgets them; that is the fallback only.
KC="$HOME/Library/Keychains/notchpad-signing.keychain-db"
PASSFILE="$HOME/Library/Application Support/NotchPad/signing-keychain-password"
if [[ -f "$KC" && -f "$PASSFILE" ]] && security unlock-keychain -p "$(cat "$PASSFILE")" "$KC" 2>/dev/null; then
  codesign --force --deep --sign "NotchPad Local Signing" --keychain "$KC" "$APP"
else
  echo "warning: no local signing identity; using an ad-hoc signature (permissions will not survive a rebuild)" >&2
  codesign --force --deep --sign - "$APP"
fi
mkdir -p ~/Applications
# Stop the running one and wait for it to go (it gives the Mac's Dock back on its way out).
pkill -x Ledge 2>/dev/null || true
for i in {1..50}; do pgrep -x Ledge >/dev/null || break; sleep 0.1; done
rm -rf ~/Applications/Ledge.app
cp -R "$APP" ~/Applications/Ledge.app
echo "Installed ~/Applications/Ledge.app"

# The `desk` command (one command for the dock, NotchPad and Lumen): built and checked beside the app.
mkdir -p "$HOME/.local/bin"
swiftc -O -o "$HOME/.local/bin/desk" Tools/desk.swift && "$HOME/.local/bin/desk" --self-test >/dev/null && echo "Installed ~/.local/bin/desk"
