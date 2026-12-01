#!/usr/bin/env bash
# Fixture test for scripts/mic-router.sh --print: fake device lists, fake lid.
#   bash tests/test_mic_router.sh
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
fails=0

# A fake SwitchAudioSource that prints $FAKE_INPUTS for `-a -t input`.
cat > "$tmp/sas" <<'SH'
#!/usr/bin/env bash
[[ "$*" == "-a -t input" ]] && printf '%s\n' "$FAKE_INPUTS"
SH
chmod +x "$tmp/sas"

check() {  # name lid inputs expected
  local got
  got=$(MIC_ROUTER_SAS="$tmp/sas" MIC_ROUTER_LID="$2" FAKE_INPUTS="$3" "$ROOT/scripts/mic-router.sh" --print 2>/dev/null)
  if [[ "$got" == "$4" ]]; then echo "ok   $1"; else echo "FAIL $1: got '$got', want '$4'"; fails=$((fails+1)); fi
}
all=$'USB Audio\nBlackHole 2ch\nMacBook Pro Microphone'
airpods="Ian’s AirPods Pro"$'\n'"$all"
check "AirPods win, lid open"      open   "$airpods" "Ian’s AirPods Pro"
check "AirPods win, lid closed"    closed "$airpods" "Ian’s AirPods Pro"
check "no AirPods, lid open"       open   "$all"     "MacBook Pro Microphone"
check "no AirPods, lid closed"     closed "$all"     "USB Audio"
check "lid closed, no USB mic"     closed $'BlackHole 2ch\nMacBook Pro Microphone' ""
check "near-miss name not matched" closed $'USB Audio 2\nMacBook Pro Microphone'   ""
(( fails == 0 )) && echo "all passed" || { echo "$fails failed"; exit 1; }
