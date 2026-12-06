#!/usr/bin/env bash
# Remove spoken summaries from every coding agent on this machine.
# Backs up every file before changing it; logs to ~/.voice-stack/CHANGELOG.md.
#
#   scripts/uninstall-voice-out.sh              remove hooks, plugins, instruction blocks, background servers
#   scripts/uninstall-voice-out.sh --dry-run    show what would change
#   scripts/uninstall-voice-out.sh --voicemode  also remove the VoiceMode Claude plugin and marketplace
#   scripts/uninstall-voice-out.sh --purge      also delete the engine and models (~2.6 GB); keeps
#                                               ~/.voice-stack/backups and CHANGELOG.md
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VS="$HOME/.voice-stack"
BACKUPS="$VS/backups"
MARKER="/.voice-stack/bin/voice hook"
DRY=0; VOICEMODE=0; PURGE=0
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY=1 ;; --voicemode) VOICEMODE=1 ;; --purge) PURGE=1 ;;
    -h|--help) sed -n '2,10p' "$0"; exit 0 ;;
    *) echo "unknown option: $arg" >&2; exit 2 ;;
  esac
done
DRYFLAG=""; (( DRY )) && DRYFLAG="--dry-run"
say() { printf '\n== %s\n' "$*"; }
log() { (( DRY )) || { mkdir -p "$VS"; printf -- '- %s\n' "$*" >> "$VS/CHANGELOG.md"; }; }
run() { if (( DRY )); then echo "  would run: $*"; else "$@"; fi; }
(( DRY )) || { mkdir -p "$VS"; printf '\n## %s, uninstall-voice-out.sh on %s\n' "$(date '+%Y-%m-%d %H:%M')" "$(hostname -s)" >> "$VS/CHANGELOG.md"; }

say "Hooks (Claude, Codex, Grok, Qwen)"
for f in "$HOME/.claude/settings.json" "$HOME/.codex/hooks.json" "$HOME/.qwen/settings.json" "$HOME/.grok/hooks/voice-narrator.json"; do
  [[ -f "$f" ]] && python3 "$ROOT/scripts/lib/hookmerge.py" remove "$f" "$MARKER" --backup-dir "$BACKUPS" $DRYFLAG
done
GROK_FILE="$HOME/.grok/hooks/voice-narrator.json"
if [[ -f "$GROK_FILE" ]] && python3 -c 'import json,sys; sys.exit(0 if not json.load(open(sys.argv[1])).get("hooks") else 1)' "$GROK_FILE"; then
  run rm -f "$GROK_FILE"; echo "  removed $GROK_FILE"
fi
for c in voice-off voice-on voice-again; do
  [[ -f "$HOME/.claude/commands/$c.md" ]] && { (( DRY )) || cp "$HOME/.claude/commands/$c.md" "$BACKUPS/claude-commands-$c.md.$(date +%Y%m%d-%H%M%S)"; run rm -f "$HOME/.claude/commands/$c.md"; }
done
log "removed voice hooks (Claude, Codex, Grok, Qwen) and /voice-off /voice-on"

say "Plugins (Kimi, OpenCode, Hermes, Pi)"
bash "$ROOT/scripts/install-voice-adapters.sh" --remove $DRYFLAG

say "Spoken-summary instructions"
for f in "$HOME/.claude/CLAUDE.md" "$HOME/.codex/AGENTS.md" "$HOME/.grok/AGENTS.md" \
         "$HOME/.config/opencode/AGENTS.md" "$HOME/.qwen/QWEN.md" "$HOME/.hermes/SOUL.md" "$HOME/.pi/agent/AGENTS.md" "$HOME/.dsh/AGENTS.md"; do
  [[ -f "$f" ]] && python3 "$ROOT/scripts/lib/instructions.py" remove "$f" --backup-dir "$BACKUPS" $DRYFLAG
done
log "removed voice-stack block from agent instruction files"

if [[ "$(uname)" == "Darwin" ]]; then
  say "Background servers"
  for label in local.ian.voice-kokoro local.ian.voice-relay; do
    plist="$HOME/Library/LaunchAgents/$label.plist"
    [[ -f "$plist" ]] || continue
    run launchctl bootout "gui/$(id -u)/$label" 2>/dev/null || true
    (( DRY )) || cp "$plist" "$BACKUPS/$label.plist.$(date +%Y%m%d-%H%M%S)"
    run rm -f "$plist"; echo "  stopped and removed $label"
  done
  log "stopped and removed LaunchAgents local.ian.voice-kokoro / local.ian.voice-relay"
fi

if [[ -f "$HOME/.ssh/config" ]] && grep -q '^# >>> voice-stack relay' "$HOME/.ssh/config"; then
  say "SSH voice aliases"
  if (( DRY )); then echo "  would remove the strix1-voice / strix2-voice / aimacmini-voice block from ~/.ssh/config"
  else bash "$ROOT/scripts/ssh-voice-aliases.sh" --remove; fi
fi

if (( VOICEMODE )) && command -v claude >/dev/null; then
  say "VoiceMode Claude plugin"
  run claude plugin uninstall voicemode@voicemode || true
  run claude plugin marketplace remove voicemode || true
  echo "  ~/.voicemode is left as it is; its earlier settings are in $BACKUPS/voicemode.env.*"
  log "claude plugin uninstall voicemode@voicemode; marketplace remove voicemode"
fi

if (( PURGE )); then
  say "Engine and models"
  for d in venv hf lib bin state logs; do [[ -e "$VS/$d" ]] && run rm -rf "${VS:?}/$d"; done
  echo "  kept $BACKUPS and $VS/CHANGELOG.md"
  log "purged ~/.voice-stack engine, models, logs (kept backups and changelog)"
fi

say "Done"
echo "  Nothing will speak now. Open agent sessions keep their hooks until they restart."
