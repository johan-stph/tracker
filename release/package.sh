#!/usr/bin/env bash
# Run from the repository root on Apple Silicon.
set -euo pipefail
test "$(uname -s)-$(uname -m)" = Darwin-arm64
export MACOSX_DEPLOYMENT_TARGET=15.0
cargo test --locked --workspace
cargo build --locked --workspace --release

root="${CARGO_TARGET_DIR:-target}"
version=$("$root/release/tracker" --version | awk '{print $2}')
name="tracker-$version-aarch64-apple-darwin.tar.gz"
mkdir -p "$root/dist"
desktop="tracker-desktop-$version-aarch64-apple-darwin.zip"
export TRACKER_APP_DIR="$PWD/target/release-desktop"
./mac/build.sh
./mac/test.sh
ditto -c -k --norsrc --keepParent "$TRACKER_APP_DIR/Tracker.app" "$root/dist/$desktop"
COPYFILE_DISABLE=1 tar -czf "$root/dist/$name" -C "$root/release" tracker tracker-mcp
cd "$root/dist"
for asset in "$name" "$desktop"; do
  shasum -a 256 "$asset" > "$asset.sha256"
  shasum -a 256 -c "$asset.sha256"
done

# Exercise the extracted pair against a disposable store.
temp=$(mktemp -d)
trap 'rm -rf "$temp"' EXIT
tar -xzf "$name" -C "$temp"
ditto -x -k "$desktop" "$temp"
cd "$temp"
codesign --verify --deep --strict Tracker.app
test "$(plutil -extract CFBundleShortVersionString raw Tracker.app/Contents/Info.plist)" = "$version"
test -x Tracker.app/Contents/MacOS/Tracker
test "$(Tracker.app/Contents/Helpers/tracker --version)" = "tracker $version"
export TRACKER_HOME="$temp/data" CODEX_HOME="$temp/codex" TRACKER_WORKSPACE=other
for tool in tracker tracker-mcp; do
  codesign --verify "$tool"
  otool -L "$tool" | awk 'NR > 1 && $1 !~ /^\/(usr\/lib|System\/Library)\// {print; exit 1}'
done
./tracker -w other track TEST-1 --json
./tracker -w other skill install --json
test -s "$CODEX_HOME/skills/tracker/SKILL.md"
echo '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"topics"}}' |
  ./tracker-mcp | jq -e '.result.content[0].text | fromjson | .[0].title == "TEST-1"'
