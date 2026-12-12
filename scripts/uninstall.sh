#!/usr/bin/env bash
# Turn voice-by-default off. Keeps Handy installed unless --remove-app.
#   scripts/uninstall.sh [--remove-app]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BACKUPS="$HOME/.local/state/voice-by-default/backups"
off=$(mktemp)
trap 'rm -f "$off"' EXIT

echo "== Claude Code: voice off"
echo '{"voiceEnabled": false, "voice": {"enabled": false}}' > "$off"
python3 "$ROOT/scripts/lib/jsonmerge.py" "$HOME/.claude/settings.json" "$off" --backup-dir "$BACKUPS"

echo "== Handy: quit, stop launching at login"
osascript -e 'tell application "Handy" to quit' >/dev/null 2>&1 || true
for _ in $(seq 1 20); do pgrep -xq handy || break; sleep 0.5; done
STORE="$HOME/Library/Application Support/com.pais.handy/settings_store.json"
if [[ -f "$STORE" ]]; then
  echo '{"autostart_enabled": false}' > "$off"
  python3 "$ROOT/scripts/lib/jsonmerge.py" "$STORE" "$off" --under settings --backup-dir "$BACKUPS"
fi
launchctl bootout "gui/$(id -u)/local.ian.handy" 2>/dev/null && echo "  LaunchAgent stopped" || true
rm -f "$HOME/Library/LaunchAgents/local.ian.handy.plist"
launchctl bootout "gui/$(id -u)/local.ian.mic-router" 2>/dev/null && echo "  mic router stopped" || true
rm -f "$HOME/Library/LaunchAgents/local.ian.mic-router.plist"
echo "== Voice Bar menu bar app: stop and remove"
launchctl bootout "gui/$(id -u)/local.ian.voicebar" 2>/dev/null && echo "  menu bar app stopped" || true
rm -f "$HOME/Library/LaunchAgents/local.ian.voicebar.plist"
VOICEBAR_APP="$HOME/Applications/VoiceBar.app"
[[ -d "$VOICEBAR_APP" ]] && rm -rf "$VOICEBAR_APP" && echo "  removed $VOICEBAR_APP"
# Remove every login item named Handy (Handy's own toggle and ours can both add one).
while osascript -e 'tell application "System Events" to delete login item "Handy"' >/dev/null 2>&1; do
  echo "  login item removed"
done

echo "== Shared Hugging Face cache: undo SSD symlinks"
shared_hf="$(launchctl getenv HF_HOME 2>/dev/null || true)"; shared_hf="${shared_hf:-$HOME/.cache/huggingface}"
handy_hf="$HOME/Library/Application Support/com.pais.handy/hf"
for link in "$shared_hf"/hub/models--*; do
  [[ -L "$link" && "$(readlink "$link")" == "$handy_hf/"* ]] || continue
  name=$(basename "$link"); rm "$link"
  if [[ -d "$shared_hf/voice-by-default-backup/$name" ]]; then
    mv "$shared_hf/voice-by-default-backup/$name" "$shared_hf/hub/"
    echo "  restored $name from the drive's backup"
  else
    cp -a "$handy_hf/hub/$name" "$shared_hf/hub/" && echo "  copied $name back from the SSD"
  fi
done
rmdir "$shared_hf/voice-by-default-backup" 2>/dev/null || true

if [[ "${1:-}" == "--remove-app" ]]; then
  brew uninstall --cask handy
  brew uninstall switchaudio-osx 2>/dev/null || true
  echo "  Handy removed. Settings and the internal model copy (~2 GB) stay in"
  echo "  ~/Library/Application Support/com.pais.handy; delete that folder to reclaim the space."
fi
echo "Backups of earlier settings: $BACKUPS"
