#!/usr/bin/env bash
# Keep the Mac's default input on the best mic available (config/mics.conf):
#   AirPods if connected > MacBook mic if the lid is open > the lid-closed mic.
# Handy (and Claude Code's /voice) record from the default input, so they follow.
# It switches only when that choice changes (AirPods connect or disconnect, lid
# opens or closes), so a mic you pick by hand stays until the next change.
# Exception: the built-in mic with the lid closed is always replaced.
#
#   scripts/mic-router.sh            run forever (LaunchAgent local.ian.mic-router)
#   scripts/mic-router.sh --once     pick, switch if needed, exit
#   scripts/mic-router.sh --print    print the pick, change nothing
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=../config/mics.conf
source "$ROOT/config/mics.conf"
# MIC_ROUTER_SAS and MIC_ROUTER_LID (open|closed) exist for tests/test_mic_router.sh.
SAS="${MIC_ROUTER_SAS:-$(command -v SwitchAudioSource || echo /opt/homebrew/bin/SwitchAudioSource)}"
[[ -x "$SAS" ]] || { echo "SwitchAudioSource missing (brew install switchaudio-osx)" >&2; exit 1; }

# Capture first: `ioreg | grep -q` fails under pipefail when grep exits early.
lid_closed() {
  [[ -n "${MIC_ROUTER_LID:-}" ]] && { [[ "$MIC_ROUTER_LID" == closed ]]; return; }
  local io; io="$(/usr/sbin/ioreg -r -k AppleClamshellState -d 4)"
  [[ "$io" == *'"AppleClamshellState" = Yes'* ]]
}

# Print the best available input; exit 1 if none of the configured mics is there.
pick() {
  local inputs headset
  inputs="$("$SAS" -a -t input)" || return 1
  headset="$(grep -m1 -F "$HEADSET_MATCH" <<<"$inputs")"
  if [[ -n "$headset" ]]; then echo "$headset"; return 0; fi
  if ! lid_closed && grep -qxF "$LID_OPEN_MIC" <<<"$inputs"; then echo "$LID_OPEN_MIC"; return 0; fi
  if grep -qxF "$LID_CLOSED_MIC" <<<"$inputs"; then echo "$LID_CLOSED_MIC"; return 0; fi
  return 1
}

apply() {
  local want="$1" cur
  cur="$("$SAS" -c -t input)"
  [[ "$cur" == "$want" ]] && return 0
  if "$SAS" -t input -s "$want" >/dev/null; then
    echo "$(date '+%F %T') input: $cur -> $want"
  else
    echo "$(date '+%F %T') failed to switch input to $want" >&2
  fi
}

case "${1:-}" in
  --print) pick || { echo "none of the configured mics is available" >&2; exit 1; } ;;
  --once)  want="$(pick)" && apply "$want" ;;
  "")
    last=""
    while :; do
      # Act on a change, or whenever the built-in mic is the input with the lid
      # closed (that only ever records silence, whoever selected it).
      if want="$(pick)" && { [[ "$want" != "$last" ]] ||
           { [[ "$("$SAS" -c -t input)" == "$LID_OPEN_MIC" ]] && lid_closed; }; }; then
        apply "$want"
        last="$want"
      fi
      sleep 3
    done ;;
  *) sed -n '2,11p' "$0"; exit 2 ;;
esac
