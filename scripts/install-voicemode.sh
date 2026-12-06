#!/usr/bin/env bash
# Two-way voice for Claude Code (macOS): VoiceMode, using the local voice server
# from install-voice-out.sh for both speaking (Kokoro) and listening (Parakeet).
# Nothing is recorded or kept: no saved audio, no transcripts, no event log.
# Safe to re-run. Backs up ~/.voicemode/voicemode.env; logs to ~/.voice-stack/CHANGELOG.md.
#
#   scripts/install-voicemode.sh            install / update
#   scripts/install-voicemode.sh --dry-run  show what would run
set -euo pipefail

VS="$HOME/.voice-stack"
VM_VERSION="9.2.1"
SERVER="http://127.0.0.1:18761/v1"
TTS_MODEL="mlx-community/Kokoro-82M-bf16"
STT_MODEL="mlx-community/parakeet-tdt-0.6b-v3"
DRY=0
for arg in "$@"; do
  case "$arg" in --dry-run) DRY=1 ;; *) echo "unknown option: $arg" >&2; exit 2 ;; esac
done
run() { if (( DRY )); then echo "  would run: $*"; else "$@"; fi; }
log() { (( DRY )) || printf -- '- %s\n' "$*" >> "$VS/CHANGELOG.md"; }

[[ "$(uname)" == "Darwin" ]] || { echo "VoiceMode two-way voice is set up on Macs only." >&2; exit 1; }
[[ -x "$VS/bin/voice" ]] || { echo "Run scripts/install-voice-out.sh first (it provides the voice server)." >&2; exit 1; }
(( DRY )) || printf '\n## %s, install-voicemode.sh on %s\n' "$(date '+%Y-%m-%d %H:%M')" "$(hostname -s)" >> "$VS/CHANGELOG.md"

echo "== Microphone library (portaudio)"
if brew list --versions portaudio >/dev/null 2>&1; then echo "  already installed"; else
  run brew install portaudio; log "brew install portaudio"
fi

echo "== VoiceMode settings (local only, nothing saved)"
mkdir -p "$HOME/.voicemode"
[[ -f "$HOME/.voicemode/voicemode.env" ]] && (( ! DRY )) && \
  cp "$HOME/.voicemode/voicemode.env" "$VS/backups/voicemode.env.$(date +%Y%m%d-%H%M%S)"
vm() { run timeout 180 uvx --from "voice-mode==$VM_VERSION" voicemode "$@" >/dev/null </dev/null; }  # keep stdin for the loop
while read -r key value; do
  vm config set "$key" "$value"
done <<SETTINGS
VOICEMODE_TTS_BASE_URLS $SERVER
VOICEMODE_TTS_MODELS $TTS_MODEL
VOICEMODE_VOICES af_heart
VOICEMODE_STT_BASE_URLS $SERVER
VOICEMODE_STT_MODELS $STT_MODEL
VOICEMODE_PREFER_LOCAL true
VOICEMODE_AUTO_START_KOKORO false
VOICEMODE_SAVE_ALL false
VOICEMODE_SAVE_AUDIO false
VOICEMODE_SAVE_TRANSCRIPTIONS false
VOICEMODE_EVENT_LOG_ENABLED false
VOICEMODE_SOUNDFONTS_ENABLED false
SETTINGS
log "voicemode config: TTS+STT -> $SERVER ($TTS_MODEL, $STT_MODEL), voice af_heart, saving/event log/soundfonts off"

# VoiceMode writes a transcript of what you say to logs/conversations with no setting
# to stop it; a read-only folder makes those writes fail (it logs the error and carries on).
if (( ! DRY )); then
  touch "$HOME/.voicemode/soundfonts-disabled"
  mkdir -p "$HOME/.voicemode/logs/conversations"
  chmod 500 "$HOME/.voicemode/logs/conversations"
fi
log "touch ~/.voicemode/soundfonts-disabled; chmod 500 ~/.voicemode/logs/conversations"

echo "== Claude Code plugin"
if command -v claude >/dev/null; then
  if claude plugin list 2>/dev/null | grep -q 'voicemode@voicemode'; then echo "  already installed"; else
    run claude plugin marketplace add mbailey/voicemode
    run claude plugin install voicemode@voicemode
    log "claude plugin marketplace add mbailey/voicemode; claude plugin install voicemode@voicemode"
  fi
else
  echo "  claude not found; skipped"
fi

echo "== Check"
if (( ! DRY )); then
  grep -E '^VOICEMODE_(TTS_BASE|STT_BASE|STT_MODELS|SAVE_AUDIO|EVENT_LOG)' "$HOME/.voicemode/voicemode.env" | sed 's/^/  /'
  ls -ld "$HOME/.voicemode/logs/conversations" | awk '{print "  conversations folder:", $1}'
fi
echo "  Try it: uvx --from voice-mode==$VM_VERSION voicemode converse \"Test only. Say something.\" -d 10"
