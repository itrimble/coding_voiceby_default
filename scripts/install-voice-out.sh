#!/usr/bin/env bash
# Voice out: spoken plain-English summaries after every agent turn, local Kokoro voice.
# Safe to re-run. Backs up every file before changing it; logs to ~/.voice-stack/CHANGELOG.md.
#
#   scripts/install-voice-out.sh                 install / update on this machine
#   scripts/install-voice-out.sh --dry-run       show what would change
#   scripts/install-voice-out.sh --only-core     engine + voice command, no harness hooks
#   scripts/install-voice-out.sh --relay-to-mac  Linux box: send speech to the Mac you SSH in from
#   scripts/install-voice-out.sh --relay-over-ssh  Mac you also SSH into (the mini): local voice at its own
#                                                keyboard, the Mac you came from for SSH sessions
#   scripts/install-voice-out.sh --relay-server  the Mac you sit at: accept speech from those machines
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VS="$HOME/.voice-stack"
BACKUPS="$VS/backups"
HOOKMERGE="python3 $ROOT/scripts/lib/hookmerge.py"
VOICE="$VS/bin/voice"
MODEL="mlx-community/Kokoro-82M-bf16"
STT_MODEL="mlx-community/parakeet-tdt-0.6b-v3"
PORT=18761
AGENT_LABEL="local.ian.voice-kokoro"
AGENT_PLIST="$HOME/Library/LaunchAgents/$AGENT_LABEL.plist"
RELAY_LABEL="local.ian.voice-relay"
RELAY_PLIST="$HOME/Library/LaunchAgents/$RELAY_LABEL.plist"

DRY=0; HOOKS=1; RELAY_TO_MAC=0; RELAY_OVER_SSH=0; RELAY_SERVER=0
for arg in "$@"; do
  case "$arg" in
    --dry-run) DRY=1 ;;
    --only-core) HOOKS=0 ;;
    --relay-to-mac) RELAY_TO_MAC=1 ;;
    --relay-over-ssh) RELAY_OVER_SSH=1 ;;
    --relay-server) RELAY_SERVER=1 ;;
    -h|--help) sed -n '2,12p' "$0"; exit 0 ;;
    *) echo "unknown option: $arg" >&2; exit 2 ;;
  esac
done
DRYFLAG=""; (( DRY )) && DRYFLAG="--dry-run"

say() { printf '\n== %s\n' "$*"; }
log() { (( DRY )) || printf -- '- %s\n' "$*" >> "$VS/CHANGELOG.md"; }
run() { if (( DRY )); then echo "  would run: $*"; else "$@"; fi; }
OS="$(uname)"

mkdir -p "$VS"/{bin,lib,logs,state,backups}
[[ -f "$VS/CHANGELOG.md" ]] || printf '# Voice stack changelog\n\n' > "$VS/CHANGELOG.md"
(( DRY )) || printf '\n## %s, install-voice-out.sh on %s\n' "$(date '+%Y-%m-%d %H:%M')" "$(hostname -s)" >> "$VS/CHANGELOG.md"

# ---------------------------------------------------------------- engine
if [[ "$OS" == "Darwin" ]] && (( ! RELAY_TO_MAC )); then
  say "Kokoro engine (MLX-Audio, Apple Silicon GPU)"
  if [[ ! -x "$VS/venv/bin/python" ]]; then
    run uv venv "$VS/venv" --python 3.12; log "uv venv ~/.voice-stack/venv --python 3.12"
  fi
  if ! "$VS/venv/bin/python" -c 'import mlx_audio, uvicorn, en_core_web_sm' 2>/dev/null; then
    run env VIRTUAL_ENV="$VS/venv" uv pip install --python "$VS/venv/bin/python" \
      'mlx-audio[server,tts,stt]==0.6.9' 'misaki[en]' soundfile \
      'en_core_web_sm @ https://github.com/explosion/spacy-models/releases/download/en_core_web_sm-3.8.0/en_core_web_sm-3.8.0-py3-none-any.whl'
    log "uv pip install mlx-audio[server,tts,stt]==0.6.9 misaki[en] soundfile en_core_web_sm-3.8.0"
  else
    echo "  MLX-Audio already installed"
  fi
  for m in "$MODEL" "$STT_MODEL"; do  # Kokoro (speaking) and Parakeet (listening)
    if [[ ! -d "$VS/hf/hub/models--${m//\//--}" ]]; then
      run env HF_HOME="$VS/hf" HF_HUB_DISABLE_TELEMETRY=1 "$VS/venv/bin/python" -c \
        "from huggingface_hub import snapshot_download as s; s('$m')"
      log "downloaded $m to ~/.voice-stack/hf"
    fi
  done
  PY="$VS/venv/bin/python"
else
  PY="$(command -v python3)"
fi

# ---------------------------------------------------------------- narrator files
say "Narrator (voice command)"
if (( ! DRY )); then
  cp "$ROOT"/narrator/*.py "$VS/lib/"
  cat > "$VOICE" <<EOF
#!/bin/sh
# Installed by coding_voiceby_default/scripts/install-voice-out.sh
exec "$PY" "$VS/lib/voice.py" "\$@"
EOF
  chmod 755 "$VOICE"
  log "copied narrator/*.py to ~/.voice-stack/lib; wrote ~/.voice-stack/bin/voice"
fi
echo "  $VOICE"

(( DRY )) || cp "$ROOT/config/voice-stack-README.md" "$VS/README.md"

if [[ ! -f "$VS/config.toml" ]]; then
  if (( DRY )); then echo "  would write $VS/config.toml"; else
    cp "$ROOT/config/voice-stack.toml" "$VS/config.toml"
    if (( RELAY_TO_MAC || RELAY_OVER_SSH )); then
      sed -i.bak 's|^url = ""|url = "http://127.0.0.1:18762"|' "$VS/config.toml" && rm -f "$VS/config.toml.bak"
    fi
    if (( RELAY_OVER_SSH )); then
      sed -i.bak 's|^when = "always" |when = "ssh"    |' "$VS/config.toml" && rm -f "$VS/config.toml.bak"
    fi
    log "wrote ~/.voice-stack/config.toml"
  fi
else
  echo "  keeping existing $VS/config.toml"
  if (( DRY )); then
    python3 "$ROOT/scripts/lib/config_sections.py" "$VS/config.toml" "$ROOT/config/voice-stack.toml" --dry-run | sed 's/^/  /'
  else
    cp "$VS/config.toml" "$VS/backups/config.toml.$(date +%Y%m%d-%H%M%S)" 2>/dev/null || true
    added=$(python3 "$ROOT/scripts/lib/config_sections.py" "$VS/config.toml" "$ROOT/config/voice-stack.toml")
    [[ -n "$added" ]] && { echo "$added" | sed 's/^/  /'; log "config.toml: $(echo $added) (new sections from the template; existing settings untouched)"; }
  fi
fi

# ---------------------------------------------------------------- warm server (macOS)
if [[ "$OS" == "Darwin" ]] && (( ! RELAY_TO_MAC )); then
  say "Warm Kokoro server on 127.0.0.1:$PORT (LaunchAgent $AGENT_LABEL)"
  if (( ! DRY )); then
    cat > "$VS/bin/voice-server" <<EOF
#!/bin/sh
# Starts MLX-Audio on loopback, then loads Kokoro so the first summary is fast.
export HF_HOME="$VS/hf" HF_HUB_OFFLINE=1 HF_HUB_DISABLE_TELEMETRY=1 PYTHONWARNINGS=ignore
"$VS/venv/bin/mlx_audio.server" --host 127.0.0.1 --port $PORT --log-dir "$VS/logs" &
pid=\$!
trap 'kill \$pid 2>/dev/null' TERM INT
i=0; until curl -sf -o /dev/null http://127.0.0.1:$PORT/v1/models || [ \$i -ge 60 ]; do sleep 1; i=\$((i+1)); done
w=\$(mktemp -t voice-warm)
curl -sf -o "\$w" http://127.0.0.1:$PORT/v1/audio/speech -H 'Content-Type: application/json' \\
  -d '{"model":"$MODEL","input":"Warm up.","voice":"af_heart","response_format":"wav","lang_code":"a"}'
# Load Parakeet too (two-way voice), using the warm-up clip, never a microphone recording.
if [ -d "$VS/hf/hub/models--${STT_MODEL//\//--}" ]; then
  curl -sf -o /dev/null http://127.0.0.1:$PORT/v1/audio/transcriptions -F file=@"\$w" -F model=$STT_MODEL -F response_format=json
fi
rm -f "\$w"
wait \$pid
EOF
    chmod 755 "$VS/bin/voice-server"
    mkdir -p "$(dirname "$AGENT_PLIST")"
    [[ -f "$AGENT_PLIST" ]] && cp "$AGENT_PLIST" "$BACKUPS/$AGENT_LABEL.plist.$(date +%Y%m%d-%H%M%S)"
    cat > "$AGENT_PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$AGENT_LABEL</string>
  <key>ProgramArguments</key><array><string>$VS/bin/voice-server</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ProcessType</key><string>Interactive</string>
  <key>StandardOutPath</key><string>$VS/logs/voice-server.log</string>
  <key>StandardErrorPath</key><string>$VS/logs/voice-server.log</string>
</dict></plist>
EOF
    launchctl bootout "gui/$(id -u)/$AGENT_LABEL" 2>/dev/null || true
    launchctl bootstrap "gui/$(id -u)" "$AGENT_PLIST"
    log "wrote ~/.voice-stack/bin/voice-server and $AGENT_PLIST; launchctl bootstrap"
  else
    echo "  would write $AGENT_PLIST and start it"
  fi
fi

# ---------------------------------------------------------------- relay server (the Mac you sit at)
if [[ "$OS" == "Darwin" ]] && (( RELAY_SERVER )); then
  say "Relay on 127.0.0.1:18762 (LaunchAgent $RELAY_LABEL): speech from boxes you SSH into"
  if (( ! DRY )); then
    [[ -f "$RELAY_PLIST" ]] && cp "$RELAY_PLIST" "$BACKUPS/$RELAY_LABEL.plist.$(date +%Y%m%d-%H%M%S)"
    cat > "$RELAY_PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$RELAY_LABEL</string>
  <key>ProgramArguments</key><array><string>$VOICE</string><string>relay</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>StandardOutPath</key><string>$VS/logs/relay.log</string>
  <key>StandardErrorPath</key><string>$VS/logs/relay.log</string>
</dict></plist>
PLIST
    launchctl bootout "gui/$(id -u)/$RELAY_LABEL" 2>/dev/null || true
    launchctl bootstrap "gui/$(id -u)" "$RELAY_PLIST"
    log "wrote $RELAY_PLIST (voice relay); launchctl bootstrap"
  else
    echo "  would write $RELAY_PLIST and start it"
  fi
fi

# ---------------------------------------------------------------- harness hooks
if (( HOOKS )); then
  say "Harness hooks"
  add() { $HOOKMERGE add "$1" "$2" "$VOICE hook $3" --timeout 5 --backup-dir "$BACKUPS" $DRYFLAG; }
  # Claude Code (Grok also runs these, and the narrator tells the two apart).
  if command -v claude >/dev/null; then
    add "$HOME/.claude/settings.json" Stop claude
    add "$HOME/.claude/settings.json" UserPromptSubmit claude
    if (( ! DRY )); then
      mkdir -p "$HOME/.claude/commands"
      for c in voice-off voice-on voice-again; do cp "$ROOT/config/claude-commands/$c.md" "$HOME/.claude/commands/$c.md"; done
      log "hooks Stop+UserPromptSubmit in ~/.claude/settings.json; /voice-off /voice-on /voice-again in ~/.claude/commands"
    fi
  fi
  # Codex: hooks.json (notify is already used by Computer Use, so it is left alone).
  if command -v codex >/dev/null; then
    for ev in Stop UserPromptSubmit Interrupt; do add "$HOME/.codex/hooks.json" "$ev" codex; done
    log "hooks Stop+UserPromptSubmit+Interrupt in ~/.codex/hooks.json (trust them once with /hooks in Codex)"
  fi
  # Grok: its own hooks file. (Grok can also scan ~/.claude/settings.json, but with
  # [claude_compat] imported = true it uses a one-time import instead, so it never
  # sees new Claude hooks. If both ever fire, the narrator speaks once.)
  if command -v grok >/dev/null; then
    for ev in Stop UserPromptSubmit StopCancelled; do add "$HOME/.grok/hooks/voice-narrator.json" "$ev" grok; done
    log "hooks Stop+UserPromptSubmit+StopCancelled in ~/.grok/hooks/voice-narrator.json"
  fi
  # Qwen Code: Claude-style hooks in its settings.json.
  if command -v qwen >/dev/null; then
    add "$HOME/.qwen/settings.json" Stop qwen
    add "$HOME/.qwen/settings.json" UserPromptSubmit qwen
    log "hooks Stop+UserPromptSubmit in ~/.qwen/settings.json"
  fi
  bash "$ROOT/scripts/install-voice-adapters.sh" $DRYFLAG

  say "Spoken-summary instructions (only files that already exist)"
  for f in "$HOME/.claude/CLAUDE.md" "$HOME/.codex/AGENTS.md" "$HOME/.grok/AGENTS.md" \
           "$HOME/.config/opencode/AGENTS.md" "$HOME/.qwen/QWEN.md" "$HOME/.hermes/SOUL.md" "$HOME/.pi/agent/AGENTS.md" "$HOME/.dsh/AGENTS.md"; do
    [[ -f "$f" ]] && python3 "$ROOT/scripts/lib/instructions.py" add "$f" "$ROOT/config/spoken-summary.md" \
      --backup-dir "$BACKUPS" $DRYFLAG
  done
  log "voice-stack block (config/spoken-summary.md) in each existing agent instruction file"
fi

say "Done"
echo "  Try: $VOICE test      Mute: $VOICE off      Status: $VOICE status"
