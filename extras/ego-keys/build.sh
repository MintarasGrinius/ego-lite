#!/bin/bash
# Builds "Ego Keys.app" into ~/Applications (or the folder given as the first argument).
set -euo pipefail
cd "$(dirname "$0")"
app="${1:-$HOME/Applications}/Ego Keys.app"
mkdir -p "$app/Contents/MacOS"
swiftc -O -swift-version 5 main.swift -o "$app/Contents/MacOS/ego-keys"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.ego-keys</string>
<key>CFBundleName</key><string>Ego Keys</string>
<key>CFBundleExecutable</key><string>ego-keys</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
# A real certificate keeps the Accessibility permission after a rebuild; "-" is the fallback.
id=$(security find-identity -v -p codesigning | awk '/Apple Development/{print $2; exit}')
codesign --force --sign "${id:--}" "$app"
echo "Built $app"
