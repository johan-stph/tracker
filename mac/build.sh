#!/bin/sh
set -eu
export MACOSX_DEPLOYMENT_TARGET=15.0
cd "$(dirname "$0")/.."
cargo build --locked --release -p tracker -p tracker-desktop
app="${TRACKER_APP_DIR:-dist}/Tracker.app"
version=$(target/release/tracker --version | awk '{print $2}')
mkdir -p "$app/Contents/Resources" "$app/Contents/MacOS" "$app/Contents/Helpers"
cp target/release/tracker "$app/Contents/Helpers/tracker"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Tracker</string>
<key>CFBundleIdentifier</key><string>local.tracker.desktop</string>
<key>CFBundleIconFile</key><string>Tracker.icns</string>
<key>CFBundleName</key><string>Tracker</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>$version</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
swiftc -parse-as-library -module-cache-path "$PWD/target/swift-cache" mac/Icon.swift -o target/tracker-icon
target/tracker-icon "$app/Contents/Resources/Tracker.icns"
swiftc -parse-as-library -module-cache-path "$PWD/target/swift-cache" -O -import-objc-header mac/bridge/Tracker.h -L target/release -ltracker_desktop -lsqlite3 mac/Store.swift mac/Intake.swift mac/Tracker.swift -o "$app/Contents/MacOS/Tracker"
codesign --force --sign - "$app/Contents/Helpers/tracker"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
