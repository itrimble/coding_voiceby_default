#!/usr/bin/env bash
# Record the read-aloud script for the dictation bake-off, one clip per prompt.
#
#   scripts/record-readaloud.sh                    all 40 prompts through the AirPods Pro mic
#   scripts/record-readaloud.sh --list             show the prompts and where clips will go; records nothing
#   scripts/record-readaloud.sh --device "MacBook" any input device name substring
#   scripts/record-readaloud.sh --start 13         carry on from prompt 13 (after quitting, or a break)
#   scripts/record-readaloud.sh --name evening     name the set (default readaloud-YYYYMMDD)
#
# Per prompt: read it, press Enter to stop, then Enter to keep, r to redo, s to skip, q to quit.
# Clips are 16 kHz mono WAV, the same format the app records, with a manifest.json whose
# reference text is the prompt itself, so `vbbench compare --set <dir>` scores real accuracy.
#
# The recordings are your voice. They are written under Application Support, outside the repo,
# and must never be committed. Takes about 15 minutes.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCRIPT="$ROOT/app/bench/readaloud-script.txt"
MATCH="AirPods Pro"; NAME="readaloud-$(date +%Y%m%d)"; START=1; LIST=0
while (( $# )); do
  case "$1" in
    --list) LIST=1 ;;
    --device) MATCH="$2"; shift ;;
    --name) NAME="$2"; shift ;;
    --start) START="$2"; shift ;;
    --script) SCRIPT="$2"; shift ;;
    -h|--help) sed -n '2,15p' "$0"; exit 0 ;;
    *) echo "unknown option: $1 (see --help)" >&2; exit 2 ;;
  esac
  shift
done

[[ "$NAME" =~ ^[A-Za-z0-9._-]+$ ]] || { echo "--name may only use letters, digits, . _ -" >&2; exit 2; }
[[ "$START" =~ ^[0-9]+$ ]] || { echo "--start needs a number" >&2; exit 2; }
[[ -f "$SCRIPT" ]] || { echo "no prompt file at $SCRIPT" >&2; exit 1; }

HOME_DIR="${VOICEBY_HOME:-$HOME/Library/Application Support/VoiceByDefault}"
DEST="$HOME_DIR/bench-sets/$NAME"

# Prompts: category|text, skipping comments and blanks. (Arrays, not mapfile: macOS ships bash 3.2.)
CATS=(); TEXTS=()
while IFS='|' read -r cat text; do
  [[ -z "${cat// }" || "$cat" == \#* ]] && continue
  CATS+=("$cat"); TEXTS+=("$text")
done < "$SCRIPT"
TOTAL=${#TEXTS[@]}
(( TOTAL > 0 )) || { echo "the prompt file has no prompts" >&2; exit 1; }

if (( LIST )); then
  for ((i = 0; i < TOTAL; i++)); do printf '%2d  %-8s %s\n' $((i + 1)) "${CATS[i]}" "${TEXTS[i]}"; done
  echo; echo "$TOTAL prompts. Clips would go to: $DEST"
  exit 0
fi

command -v ffmpeg >/dev/null || { echo "needs ffmpeg (brew install ffmpeg)" >&2; exit 1; }

# ffmpeg exits non-zero after listing devices, so capture the list once. Same lookup as mic-check.sh.
devices=$(ffmpeg -hide_banner -f avfoundation -list_devices true -i "" 2>&1 | sed -n '/audio devices/,$p' || true)
line=$(grep -F "$MATCH" <<<"$devices" | head -1 || true)
[[ -n "$line" ]] || { echo "No input device matching '$MATCH'. Try: scripts/mic-check.sh --list" >&2; exit 1; }
IDX=$(sed -E 's/.*\] \[([0-9]+)\] .*/\1/' <<<"$line")
DEVNAME=$(sed -E 's/.*\] \[[0-9]+\] (.*)  \[uid.*/\1/' <<<"$line")

mkdir -p "$DEST"
KEPT="$DEST/.kept.tsv"; touch "$KEPT"

# Rebuild manifest.json from what has been kept so far, so a quit at any point leaves a usable set.
write_manifest() {
  python3 -I - "$DEST" "$NAME" <<'PY'
import json, sys, os
dest, name = sys.argv[1], sys.argv[2]
rows = {}
for line in open(os.path.join(dest, ".kept.tsv"), encoding="utf-8"):
    parts = line.rstrip("\n").split("\t", 3)
    if len(parts) == 4:
        rows[int(parts[0])] = parts
clips = [{"file": r[1], "category": r[2], "reference": r[3], "referenceSource": "script"} for _, r in sorted(rows.items())]
tmp = os.path.join(dest, "manifest.json.tmp")
json.dump({"name": name, "clips": clips}, open(tmp, "w", encoding="utf-8"), indent=2, ensure_ascii=False)
os.replace(tmp, os.path.join(dest, "manifest.json"))
PY
}

keep() {  # number, file, category, text: replace any earlier row for this number
  local n="$1"
  awk -F'\t' -v n="$n" '$1 != n' "$KEPT" > "$KEPT.tmp"
  printf '%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" >> "$KEPT.tmp"
  mv "$KEPT.tmp" "$KEPT"
  write_manifest
}

beep() { [[ -n "${VOICEBY_NO_BEEP:-}" ]] || afplay /System/Library/Sounds/Tink.aiff 2>/dev/null || true; }

record_one() {  # output file
  ffmpeg -hide_banner -loglevel error -f avfoundation -i ":$IDX" -ar 16000 -ac 1 -c:a pcm_s16le -y "$1" </dev/null &
  local pid=$!
  sleep 0.8; beep                      # a Bluetooth mic needs a moment to wake; speak after the tick
  read -r -p "  recording: read the line, then press Enter " _ || true
  # SIGINT lets ffmpeg finish the WAV header. If it is still running after the grace period
  # (tenths of a second, default 3 s), send SIGTERM so a stuck recorder can never hang the session.
  kill -INT "$pid" 2>/dev/null || true
  local waited=0
  while kill -0 "$pid" 2>/dev/null && (( waited < ${VOICEBY_STOP_GRACE:-30} )); do sleep 0.1; waited=$((waited + 1)); done
  kill -0 "$pid" 2>/dev/null && kill -TERM "$pid" 2>/dev/null
  wait "$pid" 2>/dev/null || true
}

echo "Mic: [$IDX] $DEVNAME"
echo "Set: $NAME  ->  $DEST   (your voice: stays on this Mac, never goes in git)"
echo "Speak after the tick. Enter stops a take; then Enter keeps it, r redoes it, s skips, q quits."
echo

for ((i = START - 1; i < TOTAL; i++)); do
  n=$((i + 1)); file=$(printf '%02d.wav' "$n")
  while :; do
    printf '\n[%d/%d] %s\n  "%s"\n' "$n" "$TOTAL" "${CATS[i]}" "${TEXTS[i]}"
    record_one "$DEST/$file"
    if [[ ! -s "$DEST/$file" ]]; then echo "  nothing was recorded; check the mic and try again"; continue; fi
    read -r -p "  [Enter] keep  [r] redo  [s] skip  [q] quit > " ans || ans=q
    case "$ans" in
      r|R) continue ;;
      s|S) rm -f "$DEST/$file"; break ;;
      q|Q) rm -f "$DEST/$file"; echo "Stopped. Resume with: scripts/record-readaloud.sh --name $NAME --start $n"; write_manifest; exit 0 ;;
      *) keep "$n" "$file" "${CATS[i]}" "${TEXTS[i]}"; break ;;
    esac
  done
done

write_manifest
kept=$(grep -c . "$KEPT" || true)
echo
echo "Done: $kept of $TOTAL clips kept in $DEST"
echo "Score the engines on your voice:"
echo "  app/VoiceApp/.build/release/vbbench compare --models-list apple-speech,parakeet-ultra,parakeet-v2-en,parakeet-v3 \\"
echo "    --set \"$DEST\" --out \"$HOME_DIR/bench-out/$NAME\" --repeat 3"
