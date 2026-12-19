#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d "$PWD/target/test-launch.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/codex" <<'STUB'
#!/bin/sh
set -eu
test "$TRACKER_WORKSPACE" = tracker
test "$1" = --
printf %s "$2" > prompt
STUB
cat > "$tmp/claude" <<'STUB'
#!/bin/sh
set -eu
test "$TRACKER_WORKSPACE" = tracker
test "$#" = 1
case "$1" in -*) exit 1 ;; esac
printf %s "$1" > prompt
STUB
chmod +x "$tmp/codex" "$tmp/claude"
swiftc -parse-as-library -module-cache-path "$PWD/target/swift-cache" -O -import-objc-header mac/bridge/Tracker.h -L target/release -ltracker_desktop -lsqlite3 mac/Store.swift mac/Integration.swift -o "$tmp/test"
PATH="$tmp:$PATH" TRACKER_HOME="$tmp/isolated-tracker-test" TEST_HELPER="${TRACKER_APP_DIR:-$PWD/dist}/Tracker.app/Contents/Helpers/tracker" "$tmp/test"
