#!/usr/bin/env bash
# Put the signed standalone app in /Applications and start it.
#
#   scripts/install-voiceby.sh              install over the old copy, then open it
#   scripts/install-voiceby.sh --no-open    install only
#
# The build must exist first: scripts/build-voiceby.sh (through the build fleet).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/app/VoiceApp/.build/Voice by Default.app"
DEST="/Applications/Voice by Default.app"
BUNDLE_ID="com.remnantsecurity.voicebydefault"

[[ -d "$SRC" ]] || { echo "No build at $SRC. Run scripts/build-voiceby.sh first." >&2; exit 1; }

# Only ever replace a bundle that is this app, so a same-named folder from something else survives.
if [[ -e "$DEST" ]]; then
  FOUND="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$DEST/Contents/Info.plist" 2>/dev/null || true)"
  if [[ "$FOUND" != "$BUNDLE_ID" ]]; then
    echo "Refusing to replace $DEST: it is not $BUNDLE_ID (found '$FOUND')." >&2
    exit 1
  fi
  # Ask by bundle id: the copy that is running may be the build-tree one, not this path.
  osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    pgrep -x VoiceBy >/dev/null || break
    sleep 0.3
  done
  # AppleScript cannot always address a menu-bar-only app; a plain SIGTERM can.
  if pgrep -x VoiceBy >/dev/null; then
    pkill -x VoiceBy
    for _ in 1 2 3 4 5 6 7 8 9 10; do
      pgrep -x VoiceBy >/dev/null || break
      sleep 0.3
    done
  fi
  if pgrep -x VoiceBy >/dev/null; then
    echo "VoiceBy is still running; quit it and run this again." >&2
    exit 1
  fi
  rm -rf "$DEST"
fi

ditto "$SRC" "$DEST"
codesign --verify --deep --strict "$DEST"
echo "Installed $DEST"

# A sandboxed app reads its Application Support from inside its container. Carry the data the
# unsandboxed builds used into that container once; leave the old copy in place as a backup.
LEGACY="$HOME/Library/Application Support/VoiceByDefault"
CONTAINER="$HOME/Library/Containers/$BUNDLE_ID/Data/Library/Application Support/VoiceByDefault"
if [[ -d "$LEGACY" ]]; then
  mkdir -p "$CONTAINER"
  for item in Models settings.json history.json custom-models.json; do
    if [[ -e "$LEGACY/$item" && ! -e "$CONTAINER/$item" ]]; then
      ditto "$LEGACY/$item" "$CONTAINER/$item"
      echo "Copied $item into the sandbox container"
    fi
  done
  chmod 700 "$CONTAINER" 2>/dev/null || true
  chmod 600 "$CONTAINER"/*.json 2>/dev/null || true
fi

echo "Grant Microphone, Input Monitoring and Accessibility in System Settings, then hold ${VOICEBY_KEY:-Right Option} and talk."

if [[ "${1:-}" != "--no-open" ]]; then
  open "$DEST"
fi
