#!/usr/bin/env bash
# Narrator adapters for harnesses that don't use Claude-style hooks.json:
# Kimi Code ([[hooks]] in config.toml), OpenCode (plugin), Hermes (plugin), Pi (extension).
# Called by install-voice-out.sh. Safe to re-run; backs up first.
#   scripts/install-voice-adapters.sh [--dry-run] [--remove]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VS="$HOME/.voice-stack"
BACKUPS="$VS/backups"
VOICE="$VS/bin/voice"
DRY=0; REMOVE=0
for arg in "$@"; do
  case "$arg" in --dry-run) DRY=1 ;; --remove) REMOVE=1 ;; *) echo "unknown option: $arg" >&2; exit 2 ;; esac
done
stamp() { date +%Y%m%d-%H%M%S; }
backup() { [[ -e "$1" ]] && (( ! DRY )) && cp -R "$1" "$BACKUPS/$(basename "$(dirname "$1")" | tr -d .)-$(basename "$1").$(stamp)" || true; }
log() { (( DRY )) || printf -- '- %s\n' "$*" >> "$VS/CHANGELOG.md"; }
mkdir -p "$BACKUPS"

# ---- Kimi Code: a marked [[hooks]] block at the end of ~/.kimi-code/config.toml
KIMI_CFG="$HOME/.kimi-code/config.toml"
if [[ -f "$KIMI_CFG" ]] && { (( REMOVE )) || command -v kimi >/dev/null; }; then
  block=$(cat <<EOF
# >>> voice-stack narrator (managed by coding_voiceby_default; remove with install-voice-adapters.sh --remove)
[[hooks]]
event = "Stop"
command = "$VOICE hook kimi"
timeout = 5

[[hooks]]
event = "UserPromptSubmit"
command = "$VOICE hook kimi"
timeout = 5

[[hooks]]
event = "Interrupt"
command = "$VOICE hook kimi"
timeout = 5
# <<< voice-stack narrator
EOF
)
  current=$(sed '/^# >>> voice-stack narrator/,/^# <<< voice-stack narrator/d' "$KIMI_CFG")
  if (( REMOVE )); then wanted="$current"; else wanted="$(printf '%s\n\n%s' "$current" "$block")"; fi
  if [[ "$(cat "$KIMI_CFG")" == "$wanted" ]]; then
    echo "  $KIMI_CFG: already up to date"
  elif (( DRY )); then
    echo "  $KIMI_CFG: would $( ((REMOVE)) && echo remove || echo add) voice hooks"
  else
    backup "$KIMI_CFG"; printf '%s\n' "$wanted" > "$KIMI_CFG"
    echo "  $KIMI_CFG: $( ((REMOVE)) && echo removed || echo added) voice hooks (Stop, UserPromptSubmit, Interrupt)"
    log "kimi: voice hooks block in ~/.kimi-code/config.toml ($( ((REMOVE)) && echo removed || echo added))"
  fi
fi

# ---- OpenCode: plugin file in ~/.config/opencode/plugins/
OC_DIR="$HOME/.config/opencode/plugins"
OC_FILE="$OC_DIR/voice-narrator/index.js"  # OpenCode 2 plugins are folders
if (( REMOVE )) || command -v opencode >/dev/null; then
  if (( REMOVE )); then
    [[ -f "$OC_FILE" ]] && { backup "$OC_FILE"; (( DRY )) || rm -rf "$(dirname "$OC_FILE")"; echo "  removed $OC_FILE"; log "opencode: removed plugin"; }
  elif cmp -s "$ROOT/narrator/adapters/opencode/voice-narrator.js" "$OC_FILE" 2>/dev/null; then
    echo "  $OC_FILE: already up to date"
  elif (( DRY )); then echo "  would install $OC_FILE"
  else
    mkdir -p "$(dirname "$OC_FILE")"; backup "$OC_FILE"
    cp "$ROOT/narrator/adapters/opencode/voice-narrator.js" "$OC_FILE"
    echo "  installed $OC_FILE"; log "opencode: installed plugin ~/.config/opencode/plugins/voice-narrator/index.js"
  fi
fi

# ---- Hermes: plugin folder in ~/.hermes/plugins/, enabled with hermes' own command
HP_DIR="$HOME/.hermes/plugins/voice-narrator"
if [[ -d "$HOME/.hermes" ]] && { (( REMOVE )) || command -v hermes >/dev/null; }; then
  if (( REMOVE )); then
    if [[ -d "$HP_DIR" ]]; then
      (( DRY )) || { command -v hermes >/dev/null && { hermes plugins disable voice-narrator >/dev/null 2>&1 || true; }; backup "$HP_DIR"; rm -rf "$HP_DIR"; }
      echo "  removed $HP_DIR"; log "hermes: disabled and removed voice-narrator plugin"
    fi
  elif diff -rq "$ROOT/narrator/adapters/hermes/voice-narrator" "$HP_DIR" >/dev/null 2>&1; then
    echo "  $HP_DIR: already up to date"
  elif (( DRY )); then echo "  would install $HP_DIR and run: hermes plugins enable voice-narrator"
  else
    backup "$HOME/.hermes/config.yaml"
    mkdir -p "$HP_DIR"; cp "$ROOT"/narrator/adapters/hermes/voice-narrator/{plugin.yaml,__init__.py} "$HP_DIR/"
    hermes plugins enable voice-narrator 2>&1 | tail -1 | sed 's/^/  /'
    echo "  installed $HP_DIR"; log "hermes: installed ~/.hermes/plugins/voice-narrator, hermes plugins enable voice-narrator"
  fi
fi

# ---- Pi: extension in ~/.pi/agent/extensions/
PI_DIR="$HOME/.pi/agent/extensions"
PI_FILE="$PI_DIR/voice-narrator.ts"
if (( REMOVE )) || { command -v pi >/dev/null && [[ -f "$ROOT/narrator/adapters/pi/voice-narrator.ts" ]]; }; then
  if (( REMOVE )); then
    [[ -f "$PI_FILE" ]] && { backup "$PI_FILE"; (( DRY )) || rm -f "$PI_FILE"; echo "  removed $PI_FILE"; log "pi: removed extension"; }
  elif cmp -s "$ROOT/narrator/adapters/pi/voice-narrator.ts" "$PI_FILE" 2>/dev/null; then
    echo "  $PI_FILE: already up to date"
  elif (( DRY )); then echo "  would install $PI_FILE"
  else
    mkdir -p "$PI_DIR"; backup "$PI_FILE"; cp "$ROOT/narrator/adapters/pi/voice-narrator.ts" "$PI_FILE"
    echo "  installed $PI_FILE"; log "pi: installed ~/.pi/agent/extensions/voice-narrator.ts"
  fi
fi

# ---- DeepSeek Harness (dsh): plugin mounted host-level in the dsh-tui profile
DSH_PROFILE="$HOME/.dsh/profiles/dsh-tui"
DSH_DIR="$DSH_PROFILE/voice-narrator"
DSH_FILE="$DSH_DIR/voice-narrator.mjs"
DSH_PATCH="$DSH_PROFILE/cordis.patch.yml"
DSH_START="# >>> voice-stack (coding_voiceby_default/scripts/install-voice-adapters.sh)"
DSH_END="# <<< voice-stack"
if (( REMOVE )) || { [[ -f "$DSH_PATCH" ]] && [[ -f "$ROOT/narrator/adapters/dsh/voice-narrator.mjs" ]]; }; then
  if [[ -f "$DSH_PATCH" ]] && grep -qF "$DSH_START" "$DSH_PATCH"; then has_row=1; else has_row=0; fi
  if (( REMOVE )); then
    if (( has_row )); then
      backup "$DSH_PATCH"
      (( DRY )) || awk -v s="$DSH_START" -v e="$DSH_END" '$0==s{skip=1} !skip{print} $0==e{skip=0}' "$DSH_PATCH" > "$DSH_PATCH.voice-tmp" \
        && cat "$DSH_PATCH.voice-tmp" > "$DSH_PATCH" && rm -f "$DSH_PATCH.voice-tmp"
      echo "  removed voice-narrator row from $DSH_PATCH"; log "dsh: removed voice-narrator row from dsh-tui cordis.patch.yml"
    fi
    [[ -d "$DSH_DIR" ]] && { backup "$DSH_DIR"; (( DRY )) || rm -rf "$DSH_DIR"; echo "  removed $DSH_DIR"; log "dsh: removed plugin"; }
  elif (( DRY )); then
    cmp -s "$ROOT/narrator/adapters/dsh/voice-narrator.mjs" "$DSH_FILE" 2>/dev/null || echo "  would install $DSH_FILE"
    (( has_row )) || echo "  would add a voice-narrator insert row to $DSH_PATCH"
  else
    if ! cmp -s "$ROOT/narrator/adapters/dsh/voice-narrator.mjs" "$DSH_FILE" 2>/dev/null; then
      mkdir -p "$DSH_DIR"; backup "$DSH_FILE"; cp "$ROOT/narrator/adapters/dsh/voice-narrator.mjs" "$DSH_FILE"
      echo "  installed $DSH_FILE"; log "dsh: installed $DSH_FILE"
    else echo "  $DSH_FILE: already up to date"; fi
    if (( ! has_row )); then
      backup "$DSH_PATCH"
      printf '\n%s\n# Speaks a short summary when a turn completes (TUI only; headless and web stay quiet).\n- insert:\n    - id: voice-narrator\n      name: %s\n%s\n' \
        "$DSH_START" "$DSH_FILE" "$DSH_END" >> "$DSH_PATCH"
      echo "  added voice-narrator row to $DSH_PATCH"; log "dsh: added voice-narrator insert row to dsh-tui cordis.patch.yml (backed up)"
    else echo "  $DSH_PATCH: row already present"; fi
  fi
fi

exit 0
