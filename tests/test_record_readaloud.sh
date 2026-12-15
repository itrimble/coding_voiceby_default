#!/usr/bin/env bash
# Drive scripts/record-readaloud.sh with a stub ffmpeg standing in for the microphone, and check
# what it keeps, redoes, skips, resumes and writes into manifest.json. No real audio, no mic.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

# --- stub ffmpeg: lists one AirPods device; "records" by writing a numbered marker, then waits to be stopped.
# (A shell ignores SIGINT in a background job, so this stub only ever sees the SIGTERM fallback; real ffmpeg handles SIGINT.)
mkdir -p "$TMP/bin"
cat > "$TMP/bin/ffmpeg" <<'STUB'
#!/usr/bin/env bash
if [[ "$*" == *"-list_devices"* ]]; then
  echo "[AVFoundation indev @ 0x1] AVFoundation audio devices:"
  echo "[AVFoundation indev @ 0x1] [0] Test AirPods Pro  [uid ABC]"
  exit 1
fi
out="${@: -1}"
n=$(( $(cat "$STUB_COUNTER" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$STUB_COUNTER"
echo "take $n" > "$out"
trap 'exit 0' INT TERM
while :; do sleep 0.05; done
STUB
chmod +x "$TMP/bin/ffmpeg"
export STUB_COUNTER="$TMP/counter" VOICEBY_HOME="$TMP/home" VOICEBY_NO_BEEP=1 VOICEBY_STOP_GRACE=1 PATH="$TMP/bin:$PATH"

printf '%s\n' '# comment' 'prose|First line, with a comma.' '' 'numbers|Second line.' 'names|Third: Priya & Marcus.' 'commands|Fourth.' > "$TMP/s.txt"
run() { bash "$ROOT/scripts/record-readaloud.sh" --name t --script "$TMP/s.txt" "$@"; }
DIR="$VOICEBY_HOME/bench-sets/t"
# field PATH: read manifest.json by dotted path (clips.0.reference); a trailing .len counts a list. No eval.
field() {
  python3 -I -c '
import json, sys
node = json.load(open(sys.argv[1]))
for part in sys.argv[2].split("."):
    if part == "len": node = len(node)
    elif isinstance(node, list): node = node[int(part)]
    else: node = node[part]
print(node)' "$DIR/manifest.json" "$1"
}

# 1. --list records nothing and creates nothing; comments and blank lines are not prompts
out=$(run --list)
[[ "$out" == *"First line, with a comma."* ]] || fail "--list is missing a prompt"
[[ "$out" == *"4 prompts"* ]] || fail "--list prompt count"
[[ ! -e "$DIR" ]] || fail "--list must not create the set folder"

# 2. Take 1 keep; prompt 2: keep after a redo; prompt 3 skip; prompt 4 quit.
#    Each take is "Enter" (stop recording) then a menu answer ("" = keep).
printf '%s\n' '' '' '' 'r' '' '' '' 's' '' 'q' | run > "$TMP/run1.log" 2>&1 || fail "run 1 exited non-zero: $(tail -3 "$TMP/run1.log")"
[[ -f "$DIR/01.wav" && -f "$DIR/02.wav" ]] || fail "kept clips 01 and 02 should exist"
[[ ! -e "$DIR/03.wav" ]] || fail "the skipped clip must not be left behind"
[[ ! -e "$DIR/04.wav" ]] || fail "the clip quit on must be removed"
[[ "$(field clips.len)" == 2 ]] || fail "manifest should hold the 2 kept clips, has $(field clips.len)"
[[ "$(field clips.0.reference)" == "First line, with a comma." ]] || fail "reference must be the prompt text"
[[ "$(field clips.1.reference)" == "Second line." ]] || fail "second reference"
[[ "$(field clips.0.referenceSource)" == script ]] || fail "referenceSource must be 'script'"
[[ "$(field clips.1.category)" == numbers ]] || fail "category not carried into the manifest"
[[ "$(field name)" == t ]] || fail "set name"
# takes: #1 -> clip 1, #2 -> clip 2 first try, #3 -> clip 2 after the redo
[[ "$(cat "$DIR/02.wav")" == "take 3" ]] || fail "the redo should leave the later take, found '$(cat "$DIR/02.wav")'"
grep -q -- "--start 4" "$TMP/run1.log" || fail "quitting should print how to resume"

# 3. Resume at prompt 4: earlier clips untouched, manifest grows, no duplicates
printf '%s\n' '' '' | run --start 4 > "$TMP/run2.log" 2>&1 || fail "resume exited non-zero"
[[ "$(field clips.len)" == 3 ]] || fail "after resume expected 3 clips, have $(field clips.len)"
[[ "$(field clips.2.file)" == 04.wav ]] || fail "resumed clip should be 04.wav"
[[ "$(field clips.2.reference)" == "Fourth." ]] || fail "resumed reference"
[[ "$(cat "$DIR/01.wav")" == "take 1" ]] || fail "resume must not touch earlier clips"

# 4. Keeping a number again replaces its row instead of adding a second one
printf '%s\n' '' '' | run --start 4 > "$TMP/run3.log" 2>&1 || fail "re-record exited non-zero"
[[ "$(field clips.len)" == 3 ]] || fail "re-keeping 04 must not duplicate it in the manifest"
grep -q "Done: 3 of 4 clips kept" "$TMP/run3.log" || fail "the closing count must say 3 of 4 after a re-record: $(grep Done "$TMP/run3.log")"

# 5. Bad input is refused before anything is recorded
if run --name 'bad/name' --list >/dev/null 2>&1; then fail "a path-like --name must be refused"; fi
if run --start abc --list >/dev/null 2>&1; then fail "a non-numeric --start must be refused"; fi
if VOICEBY_HOME="$TMP/other" bash "$ROOT/scripts/record-readaloud.sh" --device "No Such Mic" --script "$TMP/s.txt" >/dev/null 2>&1; then
  fail "an unknown device must fail"
fi

# 6. The real prompt file parses to 40 prompts
real=$(bash "$ROOT/scripts/record-readaloud.sh" --list | tail -1)
[[ "$real" == "40 prompts."* ]] || fail "the real script should have 40 prompts: $real"
echo "ok: record-readaloud"
