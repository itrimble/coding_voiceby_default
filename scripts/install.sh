#!/usr/bin/env bash
# Voice typing by default: Handy (system-wide, every app) + Claude Code /voice.
# Safe to re-run. Backs up every file before changing it.
#
#   scripts/install.sh              apply everything
#   scripts/install.sh --dry-run    show what would change
#   scripts/install.sh --skip-claude | --skip-handy
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MERGE="python3 $ROOT/scripts/lib/jsonmerge.py"
BACKUPS="$HOME/.local/state/voice-by-default/backups"
HANDY_APP="/Applications/Handy.app"
HANDY_STORE="$HOME/Library/Application Support/com.pais.handy/settings_store.json"
CLAUDE_SETTINGS="$HOME/.claude/settings.json"

DRY=""; DO_CLAUDE=1; DO_HANDY=1
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY="--dry-run" ;;
    --skip-claude) DO_CLAUDE=0 ;;
    --skip-handy) DO_HANDY=0 ;;
    -h|--help) sed -n '2,9p' "$0"; exit 0 ;;
    *) echo "unknown option: $arg" >&2; exit 2 ;;
  esac
done

say() { printf '\n== %s\n' "$*"; }
handy_running() { pgrep -xq handy; }

[[ "$(uname)" == "Darwin" ]] || { echo "macOS only." >&2; exit 1; }

if (( DO_HANDY )); then
  say "Handy (system-wide push-to-talk)"
  if [[ ! -d "$HANDY_APP" ]]; then
    [[ -n "$DRY" ]] && echo "  would run: brew install --cask handy" || brew install --cask handy
  fi
  if [[ ! -f "$HANDY_STORE" ]]; then
    echo "  Handy has never run. Opening it: finish onboarding (permissions + model), then re-run this script."
    [[ -z "$DRY" ]] && open -a Handy
    exit 1
  fi
  if [[ "$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["settings"].get("onboarding_completed"))' "$HANDY_STORE")" != "True" ]]; then
    echo "  Handy onboarding isn't finished (permissions, model download). Finish it in the Handy window, then re-run."
    exit 1
  fi

  if [[ -n "$DRY" ]]; then
    $MERGE "$HANDY_STORE" "$ROOT/config/handy.json" --under settings --dry-run
  else
    # Handy rewrites its store on quit, so it must be closed while we edit.
    if handy_running; then
      osascript -e 'tell application "Handy" to quit' >/dev/null 2>&1 || true
      for _ in $(seq 1 20); do handy_running || break; sleep 0.5; done
      handy_running && { echo "  Handy didn't quit; close it from the menu bar and re-run." >&2; exit 1; }
    fi
    $MERGE "$HANDY_STORE" "$ROOT/config/handy.json" --under settings --backup-dir "$BACKUPS"
    open -a Handy --args --start-hidden
    echo "  Handy relaunched in the menu bar."
  fi

  # Start at login. Handy's own toggle covers this when set from its UI; a
  # login item is the belt-and-braces version that works from a script.
  if osascript -e 'tell application "System Events" to get the name of every login item' 2>/dev/null | grep -q 'Handy'; then
    echo "  Login item: present"
  elif [[ -n "$DRY" ]]; then
    echo "  would add Handy as a hidden login item"
  else
    osascript -e "tell application \"System Events\" to make login item at end with properties {path:\"$HANDY_APP\", hidden:true}" >/dev/null \
      && echo "  Login item: added" \
      || echo "  Login item: could not add (allow your terminal to control System Events, or turn on 'Launch at login' in Handy)"
  fi
fi

if (( DO_CLAUDE )); then
  say "Claude Code native voice (/voice, hold Space)"
  if command -v claude >/dev/null 2>&1; then
    $MERGE "$CLAUDE_SETTINGS" "$ROOT/config/claude-code.json" ${DRY:+--dry-run} --backup-dir "$BACKUPS"
    command claude auth status 2>/dev/null | grep -q '"authMethod": "claude.ai"' \
      || echo "  Note: /voice needs a claude.ai login (run: claude auth login). API-key and lab sessions use Handy instead."
  else
    echo "  claude not found; skipped."
  fi
fi

say "Next"
cat <<EOF
  1. Grant Handy Microphone + Accessibility in System Settings > Privacy & Security if it asked.
  2. Run: $ROOT/scripts/doctor.sh
  3. Hold Left Option, say "testing one two three", let go. Text lands where your cursor is.
  Backups of anything changed: $BACKUPS
EOF
