#!/usr/bin/env bash
# Read-only health check for voice typing. Changes nothing.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# Overridable so the checks can be tested against fixtures.
HANDY_STORE="${HANDY_STORE:-$HOME/Library/Application Support/com.pais.handy/settings_store.json}"
HANDY_LOG="${HANDY_LOG:-$HOME/Library/Logs/com.pais.handy/handy.log}"
CLAUDE_SETTINGS="${CLAUDE_SETTINGS:-$HOME/.claude/settings.json}"
fails=0; warns=0
ok()   { printf '  \033[32mOK\033[0m    %s\n' "$*"; }
warn() { printf '  \033[33mWARN\033[0m  %s\n' "$*"; warns=$((warns+1)); }
bad()  { printf '  \033[31mFAIL\033[0m  %s\n' "$*"; fails=$((fails+1)); }

echo "Handy"
if [[ -d /Applications/Handy.app ]]; then
  ok "installed $(defaults read /Applications/Handy.app/Contents/Info.plist CFBundleShortVersionString)"
else
  bad "not installed (brew install --cask handy)"
fi
pgrep -xq handy && ok "running" || bad "not running (open -a Handy)"
# Checks print "LEVEL|message"; the loop reads from process substitution (not a
# pipe) so ok/warn/bad run in this shell and the counters survive.
if [[ -f "$HANDY_STORE" ]]; then
  while IFS='|' read -r lvl msg; do
    case "$lvl" in OK) ok "$msg";; WARN) warn "$msg";; *) bad "$msg";; esac
  done < <(python3 - "$HANDY_STORE" "$ROOT/config/handy.json" <<'PY'
import json, sys
s = json.load(open(sys.argv[1]))["settings"]
want = json.load(open(sys.argv[2]))
def line(level, msg): print(f"{level}|{msg}")
b = s["bindings"]["transcribe"]["current_binding"]
wb = want["bindings"]["transcribe"]["current_binding"]
line("OK" if b == wb else "WARN", f"hotkey: {b} ({s.get('shortcut_activation')})" + ("" if b == wb else f", repo config says {wb}"))
line("OK" if s.get("onboarding_completed") else "FAIL", f"onboarding completed: {s.get('onboarding_completed')}")
line("OK" if s.get("selected_model") else "FAIL", f"model: {s.get('selected_model') or 'none selected'}")
line("OK" if s.get("airpods_mode") else "WARN", f"AirPods mode: {s.get('airpods_mode')}")
line("OK", f"microphone: {s.get('selected_microphone') or 'system default'}; custom words: {len(s.get('custom_words') or [])}")
PY
)
else
  bad "no Handy settings at $HANDY_STORE (open Handy and finish onboarding)"
fi
if [[ -f "$HANDY_LOG" ]]; then
  reg=$(grep 'Registered handy-keys shortcut: transcribe' "$HANDY_LOG" | tail -1 | sed 's/.*transcribe -> //')
  [[ -n "$reg" ]] && ok "last registered hotkey: $reg" || warn "no hotkey registration in log yet"
  grep -q 'permission to simulate input' "$HANDY_LOG" && ok "Accessibility granted (can paste)" \
    || warn "no Accessibility confirmation in log; check Privacy & Security > Accessibility"
fi
osascript -e 'tell application "System Events" to get the name of every login item' 2>/dev/null | grep -q Handy \
  && ok "starts at login" || warn "not a login item"

echo "Claude Code"
if [[ -f "$CLAUDE_SETTINGS" ]]; then
  read -r lvl rest < <(python3 -c '
import json,sys
d=json.load(open(sys.argv[1])); v=d.get("voice") or {}
print("OK" if d.get("voiceEnabled") and v.get("enabled") else "FAIL", "voice:", v.get("mode","hold") if v.get("enabled") else "off")' "$CLAUDE_SETTINGS")
  if [[ $lvl == OK ]]; then ok "$rest (hold Space)"; else bad "$rest (run scripts/install.sh)"; fi
else
  bad "no Claude Code settings at $CLAUDE_SETTINGS"
fi
command claude auth status 2>/dev/null | grep -q '"authMethod": "claude.ai"' \
  && ok "logged in with claude.ai (needed for /voice)" || warn "not a claude.ai login; /voice unavailable, use Handy"

echo "Audio"
audio=$(system_profiler SPAudioDataType 2>/dev/null)
in_dev=$(echo "$audio" | awk '/^        [^ ].*:$/{d=$0} /Default Input Device: Yes/{gsub(/^ +|:$/,"",d); print d}')
out_dev=$(echo "$audio" | awk '/^        [^ ].*:$/{d=$0} /Default Output Device: Yes/{gsub(/^ +|:$/,"",d); print d}')
[[ "$in_dev" == *AirPods* ]] && ok "default input: $in_dev" || warn "default input: ${in_dev:-unknown} (not AirPods)"
ok "default output: ${out_dev:-unknown}"
if system_profiler SPBluetoothDataType 2>/dev/null | grep -B3 'Product ID: 0x2027' | grep -q 'AirPods'; then
  ok "AirPods Pro 3 (product ID 0x2027) known to Bluetooth"
else
  warn "AirPods Pro 3 not found in Bluetooth list"
fi

echo
(( fails )) && echo "$fails failing, $warns warnings." && exit 1
echo "All required checks pass ($warns warnings)."
