#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d "$PWD/target/test-launch.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/codex" <<'STUB'
#!/bin/sh
set -eu
if test "$1" = exec; then
  while test "$1" != -o; do shift; done
  input=$(cat)
  case "$input" in
    *"Unrelated orchestra rehearsal"*)
      echo '{"workspace":"","newWorkspace":"orchestra","topic":"","area":"","title":"Rehearsal","summary":"Schedule rehearsal","action":"Reply","reason":"Unrelated to software","people":[]}' > "$2"
      exit ;;
    *"Sample Outlook paste"*) ;;
    *) exit 1 ;;
  esac
  echo '{"workspace":"tracker","newWorkspace":"","topic":"","area":"","title":"Proposal","summary":"Short summary","action":"Reply","reason":"Subject match","people":[]}' > "$2"
  exit
fi
test "$TRACKER_WORKSPACE" = tracker
if test "$1" = resume; then
  test "$#" = 2
  test "$2" = 12345678-1111-2222-3333-444444444444
  exit
fi
test "$1" = --
CODEX_THREAD_ID=12345678-1111-2222-3333-444444444444 "$TEST_HELPER" -w tracker context "$TRACKER_CODEX_TOPIC" --json >/dev/null
printf %s "$2" > prompt
STUB
cat > "$tmp/claude" <<'STUB'
#!/bin/sh
set -eu
test "$TRACKER_WORKSPACE" = tracker
if test "$1" = --resume; then
  test "$#" = 2
  test "$2" = "$(cat claude-id)"
  exit
fi
test "$#" = 3
printf %s "$2" > claude-id
test "$1" = --session-id
shift 2
case "$1" in -*) exit 1 ;; esac
printf %s "$1" > prompt
STUB
chmod +x "$tmp/codex" "$tmp/claude"
swiftc -parse-as-library -module-cache-path "$PWD/target/swift-cache" -O -import-objc-header mac/bridge/Tracker.h -L target/release -ltracker_desktop -lsqlite3 mac/Store.swift mac/Intake.swift mac/Integration.swift -o "$tmp/test"
PATH="$tmp:$PATH" TRACKER_HOME="$tmp/isolated-tracker-test" TEST_HELPER="${TRACKER_APP_DIR:-$PWD/dist}/Tracker.app/Contents/Helpers/tracker" "$tmp/test"
