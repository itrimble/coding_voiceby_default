#!/usr/bin/env bash
# Install the Voice Bar menu bar app from a built binary: wrap it in an app, sign it ad hoc, start it at login.
#   scripts/install-menubar.sh [--binary PATH] [--dry-run]
# Build the binary first, through the build fleet (see scripts/build-menubar.sh).
# Needs `voice state` and `voice set`: run scripts/install-voice-out.sh first if scripts/doctor.sh says they are missing.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BINARY="$ROOT/menubar/.build/release/VoiceBar"
APP="$HOME/Applications/VoiceBar.app"
LABEL="local.ian.voicebar"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
LOG="$HOME/Library/Logs/voice-by-default/voicebar.log"
BACKUPS="$HOME/.local/state/voice-by-default/backups"
DRY=0
while (( $# )); do
  case "$1" in
    --binary) BINARY="${2:?--binary needs a path}"; shift ;;
    --dry-run) DRY=1 ;;
    -h|--help) sed -n '2,6p' "$0"; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
  shift
done

[[ "$(uname)" == "Darwin" ]] || { echo "macOS only." >&2; exit 1; }
if [[ ! -x "$BINARY" ]]; then
  echo "No built binary at $BINARY." >&2
  echo "Build it through the build fleet first:" >&2
  echo "  buildctl run --project \"$ROOT\" --agent claude --requires swift --os macos --memory-gb 4 --disk-gb 6 \\" >&2
  echo "    --output menubar/.build/release/VoiceBar -- bash scripts/build-menubar.sh" >&2
  exit 1
fi
version="$("$BINARY" --version)" || { echo "$BINARY does not run on this Mac." >&2; exit 1; }
echo "== Voice Bar $version"

stage="$(mktemp -d)"; trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/VoiceBar.app/Contents/MacOS"
cp "$BINARY" "$stage/VoiceBar.app/Contents/MacOS/VoiceBar"
cp "$ROOT/menubar/Info.plist" "$stage/VoiceBar.app/Contents/Info.plist"
# Ad-hoc signature: enough to run here. The app asks for no permissions (no microphone, no Accessibility).
codesign --force --sign - --identifier local.ian.voicebar "$stage/VoiceBar.app" 2>&1 | sed 's/^/  /'
codesign --verify --strict "$stage/VoiceBar.app" && echo "  signed (ad hoc) and verified"

if (( DRY )); then
  echo "  would stop LaunchAgent $LABEL, install $APP, write $PLIST and start it"
  exit 0
fi

launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
mkdir -p "$(dirname "$APP")" "$(dirname "$PLIST")" "$(dirname "$LOG")" "$BACKUPS"
rm -rf "$APP"
cp -R "$stage/VoiceBar.app" "$APP"
echo "  installed $APP"

[[ -f "$PLIST" ]] && cp "$PLIST" "$BACKUPS/$LABEL.plist.$(date +%Y%m%d-%H%M%S)"
cat > "$PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key><array><string>$APP/Contents/MacOS/VoiceBar</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
  <key>ProcessType</key><string>Interactive</string>
  <key>StandardOutPath</key><string>$LOG</string>
  <key>StandardErrorPath</key><string>$LOG</string>
</dict></plist>
PLIST
plutil -lint -s "$PLIST"
launchctl bootstrap "gui/$(id -u)" "$PLIST"
for _ in $(seq 1 20); do pgrep -xq VoiceBar && break; sleep 0.25; done
pgrep -xq VoiceBar && echo "  running (LaunchAgent $LABEL, starts at login; Quit from its menu stops it until next login)" \
  || { echo "  did not start; see $LOG" >&2; exit 1; }
if ! "$HOME/.voice-stack/bin/voice" state >/dev/null 2>&1; then
  echo "  Note: the installed voice command lacks 'state'/'set'. Run scripts/install-voice-out.sh so the menu can read it."
fi
