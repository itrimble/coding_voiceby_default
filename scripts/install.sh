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
# Handy keeps its models on the internal SSD, whatever HF_HOME the rest of the
# Mac uses. Mapping 2 GB of weights from a USB hard drive made the first
# dictation after a cold cache take 25-38 s (115 MB/s); from the SSD it's ~2 s.
HANDY_HF="$HOME/Library/Application Support/com.pais.handy/hf"
AGENT_LABEL="local.ian.handy"
AGENT_PLIST="$HOME/Library/LaunchAgents/$AGENT_LABEL.plist"
MIC_LABEL="local.ian.mic-router"
MIC_PLIST="$HOME/Library/LaunchAgents/$MIC_LABEL.plist"
MIC_LOG="$HOME/Library/Logs/voice-by-default/mic-router.log"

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

  # 1. Copy the selected model from the shared HF cache to Handy's own one.
  model=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["settings"].get("selected_model",""))' "$HANDY_STORE")
  repo_dir="models--$(cut -d/ -f1-2 <<<"$model" | sed 's#/#--#')"
  shared_hf="$(launchctl getenv HF_HOME 2>/dev/null || true)"; shared_hf="${shared_hf:-$HOME/.cache/huggingface}"
  if [[ "$model" == */*/* && ! -d "$HANDY_HF/hub/$repo_dir" ]]; then
    if [[ -d "$shared_hf/hub/$repo_dir" ]]; then
      if [[ -n "$DRY" ]]; then echo "  would copy $repo_dir to $HANDY_HF/hub"
      else mkdir -p "$HANDY_HF/hub" && cp -a "$shared_hf/hub/$repo_dir" "$HANDY_HF/hub/" \
        && find "$HANDY_HF/hub/$repo_dir" -name '*.lock' -delete && echo "  Model copied to internal SSD: $repo_dir"; fi
    else
      echo "  Model $model not found locally; Handy will download it to $HANDY_HF on first use."
    fi
  else
    echo "  Model on internal SSD: ${repo_dir}"
  fi

  # 1b. Point the shared cache's entry at the SSD copy, so Handy reads the SSD
  #     however it's launched (Finder and Spotlight use the shared HF_HOME).
  #     The original folder is moved aside, never deleted.
  shared_dir="$shared_hf/hub/$repo_dir"; ssd_dir="$HANDY_HF/hub/$repo_dir"
  stash="$shared_hf/voice-by-default-backup"
  if [[ "$model" == */*/* && -d "$ssd_dir" && -d "$shared_hf/hub" ]]; then
    if [[ -L "$shared_dir" && "$(readlink "$shared_dir")" == "$ssd_dir" ]]; then
      echo "  Shared cache entry already points at the SSD copy"
    elif [[ -n "$DRY" ]]; then
      echo "  would move $shared_dir to $stash/ and symlink it to the SSD copy"
    else
      if [[ -e "$shared_dir" || -L "$shared_dir" ]]; then
        mkdir -p "$stash"
        [[ -e "$stash/$repo_dir" ]] && { echo "  $stash/$repo_dir already exists; resolve it by hand." >&2; exit 1; }
        mv "$shared_dir" "$stash/"
        echo "  Moved the drive's copy aside: $stash/$repo_dir"
      fi
      ln -s "$ssd_dir" "$shared_dir"
      echo "  Shared cache entry now points at the SSD copy (any launch method is fast)"
    fi
  fi

  if [[ -n "$DRY" ]]; then
    $MERGE "$HANDY_STORE" "$ROOT/config/handy.json" --under settings --dry-run
    echo "  would install LaunchAgent $AGENT_PLIST (HF_HOME=$HANDY_HF) and remove Handy login items"
  else
    # 2. Handy rewrites its store on quit, so it must be closed while we edit.
    launchctl bootout "gui/$(id -u)/$AGENT_LABEL" 2>/dev/null || true
    if handy_running; then
      osascript -e 'tell application "Handy" to quit' >/dev/null 2>&1 || true
      for _ in $(seq 1 20); do handy_running || break; sleep 0.5; done
      handy_running && { echo "  Handy didn't quit; close it from the menu bar and re-run." >&2; exit 1; }
    fi
    $MERGE "$HANDY_STORE" "$ROOT/config/handy.json" --under settings --backup-dir "$BACKUPS"

    # 3. Start at login through launchd, so HF_HOME applies. A plain login item
    #    (or Handy's own toggle) would inherit the shared HF_HOME instead.
    while osascript -e 'tell application "System Events" to delete login item "Handy"' >/dev/null 2>&1; do
      echo "  Removed plain login item (replaced by LaunchAgent)"
    done
    mkdir -p "$(dirname "$AGENT_PLIST")"
    cat > "$AGENT_PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$AGENT_LABEL</string>
  <key>ProgramArguments</key><array>
    <string>$HANDY_APP/Contents/MacOS/handy</string><string>--start-hidden</string>
  </array>
  <key>EnvironmentVariables</key><dict><key>HF_HOME</key><string>$HANDY_HF</string></dict>
  <key>RunAtLoad</key><true/>
  <key>ProcessType</key><string>Interactive</string>
</dict></plist>
PLIST
    plutil -lint -s "$AGENT_PLIST"
    launchctl bootstrap "gui/$(id -u)" "$AGENT_PLIST"
    echo "  Handy started by LaunchAgent $AGENT_LABEL (HF_HOME on internal SSD)."
  fi

  # 4. Mic routing: AirPods > MacBook mic (lid open) > lid-closed mic, as the
  #    system default input that Handy records from. See config/mics.conf.
  say "Mic routing (AirPods, else the MacBook mic, else the lid-closed mic)"
  if ! command -v SwitchAudioSource >/dev/null 2>&1; then
    [[ -n "$DRY" ]] && echo "  would run: brew install switchaudio-osx" || brew install switchaudio-osx
  fi
  if [[ -n "$DRY" ]]; then
    echo "  would install LaunchAgent $MIC_PLIST running scripts/mic-router.sh"
    command -v SwitchAudioSource >/dev/null 2>&1 && echo "  it would pick now: $("$ROOT/scripts/mic-router.sh" --print 2>&1)"
  else
    launchctl bootout "gui/$(id -u)/$MIC_LABEL" 2>/dev/null || true
    mkdir -p "$(dirname "$MIC_LOG")"
    cat > "$MIC_PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>$MIC_LABEL</string>
  <key>ProgramArguments</key><array>
    <string>/bin/bash</string><string>$ROOT/scripts/mic-router.sh</string>
  </array>
  <key>EnvironmentVariables</key><dict><key>PATH</key><string>$(dirname "$(command -v SwitchAudioSource)"):/usr/bin:/bin:/usr/sbin:/sbin</string></dict>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ThrottleInterval</key><integer>30</integer>
  <key>ProcessType</key><string>Background</string>
  <key>StandardOutPath</key><string>$MIC_LOG</string>
  <key>StandardErrorPath</key><string>$MIC_LOG</string>
</dict></plist>
PLIST
    plutil -lint -s "$MIC_PLIST"
    launchctl bootstrap "gui/$(id -u)" "$MIC_PLIST"
    echo "  LaunchAgent $MIC_LABEL running; it picks: $("$ROOT/scripts/mic-router.sh" --print 2>&1)"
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
  3. Hold Left Command, say "testing one two three", let go. Text lands where your cursor is.
  Backups of anything changed: $BACKUPS
EOF
