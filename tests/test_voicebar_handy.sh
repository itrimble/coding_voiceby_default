#!/usr/bin/env bash
# End-to-end test of the menu bar app's dictation toggle, with real processes but not your Handy.
# Drives `VoiceBar --handy status|stop|start` against a stand-in "Handy" (a copy of /bin/sleep) that a throwaway
# LaunchAgent starts. Needs a built binary and a logged-in desktop session; says SKIP and passes otherwise.
#   VOICEBAR_BIN=path/to/VoiceBar bash tests/test_voicebar_handy.sh
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BIN="${VOICEBAR_BIN:-$ROOT/menubar/.build/release/VoiceBar}"
[[ -x "$BIN" ]] || { echo "SKIP: no built VoiceBar at $BIN"; exit 0; }
launchctl print "gui/$(id -u)" >/dev/null 2>&1 || { echo "SKIP: no desktop launchd session here"; exit 0; }

tmp="$(cd "$(mktemp -d)" && pwd -P)"
label="local.test.voicebar-fakehandy.$$"
plist="$HOME/Library/LaunchAgents/$label.plist"
cleanup() {
  launchctl bootout "gui/$(id -u)/$label" 2>/dev/null || true
  rm -f "$plist"
  pkill -f "$tmp/handy" 2>/dev/null || true
  rm -rf "$tmp"
}
trap cleanup EXIT

cp /bin/sleep "$tmp/handy"
codesign --force --sign - "$tmp/handy" 2>/dev/null  # a copied system binary is killed for its signature until re-signed
cat > "$plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$label</string>
  <key>ProgramArguments</key><array><string>$tmp/handy</string><string>600</string></array>
  <key>RunAtLoad</key><false/>
</dict></plist>
PLIST
export VOICEBAR_HANDY_BIN="$tmp/handy" VOICEBAR_HANDY_LABEL="$label"

fails=0
check() {  # check "what" command...
  local what="$1"; shift
  if "$@"; then echo "  ok    $what"; else echo "  FAIL  $what"; fails=$((fails+1)); fi
}
alive() { pgrep -f "$tmp/handy 600" >/dev/null; }
gone_soon() { for _ in $(seq 1 20); do alive || return 0; sleep 0.25; done; return 1; }
appeared_soon() { for _ in $(seq 1 20); do alive && return 0; sleep 0.25; done; return 1; }
vb() { "$BIN" --handy "$1"; }

echo "Dictation toggle against a stand-in Handy ($tmp/handy)"
check "status says stopped before anything runs (exit 1)" bash -c "! '$BIN' --handy status >/dev/null"
check "start works even though the agent is not loaded yet (bootstrap fallback)" vb start
check "the stand-in process is really running" appeared_soon
check "status says running (exit 0)" vb status
check "start again is a no-op" bash -c "'$BIN' --handy start | grep -q 'already'"
check "stop works" vb stop
check "the stand-in process is really gone" gone_soon
check "status says stopped again" bash -c "! '$BIN' --handy status >/dev/null"
check "stop again is a no-op" bash -c "'$BIN' --handy stop | grep -q 'already'"
check "the agent stays loaded, so start works a second time" vb start
check "and it is running again" appeared_soon
check "stop once more" vb stop
check "and it is gone once more" gone_soon

echo
if (( fails )); then echo "$fails failing."; exit 1; fi
echo "All dictation toggle checks pass."
