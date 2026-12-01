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
# Remove every login item named Handy (Handy's own toggle and ours can both add one).
while osascript -e 'tell application "System Events" to delete login item "Handy"' >/dev/null 2>&1; do
  echo "  login item removed"
done

if [[ "${1:-}" == "--remove-app" ]]; then
  brew uninstall --cask handy
  echo "  Handy removed. Its settings and models stay in ~/Library/Application Support/com.pais.handy"
fi
echo "Backups of earlier settings: $BACKUPS"
