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
mic, clam = s.get("selected_microphone"), s.get("clamshell_microphone")
line("OK" if not mic and not clam else "WARN",
     f"microphone: {mic or 'system default'}" + (f", lid-closed mic: {clam}" if clam else "")
     + ("" if not mic and not clam else " (a named mic bypasses scripts/mic-router.sh; set Default in Handy)"))
line("OK", f"custom words: {len(s.get('custom_words') or [])}")
PY
)
else
  bad "no Handy settings at $HANDY_STORE (open Handy and finish onboarding)"
fi
if [[ -f "$HANDY_LOG" ]]; then
  reg=$(grep 'Registered handy-keys shortcut: transcribe' "$HANDY_LOG" | tail -1 | sed 's/.*transcribe -> //')
  # Handy rotates this log without keeping the old one, so absence is "unknown", not failure.
  [[ -n "$reg" ]] && ok "last registered hotkey: $reg" \
    || warn "hotkey registration not in the current log (it rotates); press the hotkey once to confirm"
  grep -q 'permission to simulate input' "$HANDY_LOG" && ok "Accessibility granted (can paste)" \
    || warn "Accessibility not confirmed in the current log (it rotates); if text never pastes, check Privacy & Security > Accessibility"
fi
HANDY_HF="$HOME/Library/Application Support/com.pais.handy/hf"
if launchctl print "gui/$(id -u)/local.ian.handy" >/dev/null 2>&1; then
  ok "starts at login (LaunchAgent local.ian.handy)"
else
  warn "LaunchAgent local.ian.handy not loaded (run scripts/install.sh)"
fi
# Whichever HF_HOME the running Handy has, its model must resolve to the SSD.
pid=$(pgrep -x handy | head -1)
model=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["settings"].get("selected_model",""))' "$HANDY_STORE" 2>/dev/null || true)
if [[ -n "$pid" && "$model" == */*/* ]]; then
  proc_hf=$(python3 "$ROOT/scripts/lib/procenv.py" "$pid" HF_HOME || true)
  proc_hf="${proc_hf:-$(launchctl getenv HF_HOME 2>/dev/null || echo "$HOME/.cache/huggingface")}"
  repo_dir="models--$(cut -d/ -f1-2 <<<"$model" | sed 's#/#--#')"
  real=$(python3 -c 'import os,sys;print(os.path.realpath(sys.argv[1]))' "$proc_hf/hub/$repo_dir")
  if [[ ! -d "$real" ]]; then
    warn "model folder not found at $proc_hf/hub/$repo_dir (Handy may re-download it)"
  elif [[ "$real" == /Volumes/* ]]; then
    warn "model loads from an external drive ($real); run scripts/install.sh"
  else
    ok "model loads from the internal SSD, however Handy was started"
  fi
fi

echo "Menu bar app (optional)"
VOICEBAR_APP="$HOME/Applications/VoiceBar.app"
if [[ -x "$VOICEBAR_APP/Contents/MacOS/VoiceBar" ]]; then
  ok "installed $("$VOICEBAR_APP/Contents/MacOS/VoiceBar" --version 2>/dev/null || echo '?')"
  pgrep -xq VoiceBar && ok "running" || warn "not running (open $VOICEBAR_APP, or log out and in)"
  launchctl print "gui/$(id -u)/local.ian.voicebar" >/dev/null 2>&1 \
    && ok "starts at login (LaunchAgent local.ian.voicebar)" \
    || warn "LaunchAgent local.ian.voicebar not loaded (run scripts/install-menubar.sh)"
  # The menu reads and writes through these two voice subcommands; an older installed copy lacks them.
  "$HOME/.voice-stack/bin/voice" state >/dev/null 2>&1 \
    && ok "voice command supports the menu ('voice state')" \
    || warn "installed voice command is too old for the menu (run scripts/install-voice-out.sh)"
else
  echo "  not installed (build it with scripts/build-menubar.sh, then scripts/install-menubar.sh)"
fi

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
lid=$(ioreg -r -k AppleClamshellState -d 4 2>/dev/null); [[ "$lid" == *'"AppleClamshellState" = Yes'* ]] && lid=closed || lid=open
if [[ "$lid" == closed && "$in_dev" == "MacBook Pro Microphone" ]]; then
  bad "default input is the MacBook mic but the lid is closed: it records silence (scripts/mic-router.sh --once)"
else
  pick=$("$ROOT/scripts/mic-router.sh" --print 2>/dev/null || true)
  if [[ -n "$pick" && "$in_dev" == "$pick" ]]; then ok "default input: $in_dev (lid $lid)"
  else warn "default input: ${in_dev:-unknown} (lid $lid); mic-router would pick ${pick:-nothing}"; fi
fi
if launchctl print "gui/$(id -u)/local.ian.mic-router" >/dev/null 2>&1; then
  ok "mic router running (LaunchAgent local.ian.mic-router)"
else
  warn "mic router not running (run scripts/install.sh)"
fi
ok "default output: ${out_dev:-unknown}"
if system_profiler SPBluetoothDataType 2>/dev/null | grep -B3 'Product ID: 0x2027' | grep -q 'AirPods'; then
  ok "AirPods Pro 3 (product ID 0x2027) known to Bluetooth"
else
  warn "AirPods Pro 3 not found in Bluetooth list"
fi

echo
(( fails )) && echo "$fails failing, $warns warnings." && exit 1
echo "All required checks pass ($warns warnings)."
