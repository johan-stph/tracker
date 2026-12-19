#!/usr/bin/env bash
# Run from the repository root on Apple Silicon.
set -euo pipefail
test "$(uname -s)-$(uname -m)" = Darwin-arm64
cargo test --locked --workspace
cargo build --locked --workspace --release

root="${CARGO_TARGET_DIR:-target}"
version=$("$root/release/tracker" --version | awk '{print $2}')
name="tracker-$version-aarch64-apple-darwin.tar.gz"
mkdir -p "$root/dist"
COPYFILE_DISABLE=1 tar -czf "$root/dist/$name" -C "$root/release" tracker tracker-mcp
cd "$root/dist"
shasum -a 256 "$name" > "$name.sha256"
shasum -a 256 -c "$name.sha256"

# Exercise the extracted pair against a disposable store.
temp=$(mktemp -d)
trap 'rm -rf "$temp"' EXIT
tar -xzf "$name" -C "$temp"
cd "$temp"
export TRACKER_HOME="$temp/data" CODEX_HOME="$temp/codex" TRACKER_WORKSPACE=other
for tool in tracker tracker-mcp; do
  codesign --verify "$tool"
  otool -L "$tool" | awk 'NR > 1 && $1 !~ /^\/(usr\/lib|System\/Library)\// {print; exit 1}'
done
./tracker track TEST-1
./tracker skill install
test -s "$CODEX_HOME/skills/tracker/SKILL.md"
echo '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"topics"}}' |
  ./tracker-mcp | jq -e '.result.content[0].text | fromjson | .[0].title == "TEST-1"'
