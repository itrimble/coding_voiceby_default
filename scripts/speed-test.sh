#!/usr/bin/env bash
# How fast is dictation right now? Runs Handy's own headless benchmark on a
# spoken test sentence. No mic, no pasting, the running app is untouched.
#
#   scripts/speed-test.sh                 the model Handy is set to use
#   scripts/speed-test.sh --model <id>    another installed model (handy --list-models)
set -euo pipefail

HANDY=/Applications/Handy.app/Contents/MacOS/handy
HF="$HOME/Library/Application Support/com.pais.handy/hf"
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT

say -o "$work/clip.aiff" "Refactor the authentication module so that the login handler returns typed errors, then run the unit tests and summarize any failures in a short list."
ffmpeg -hide_banner -loglevel error -y -i "$work/clip.aiff" -ar 16000 -ac 1 -c:a pcm_s16le "$work/clip.wav"

HF_HOME="$HF" "$HANDY" --transcribe-file "$work/clip.wav" --repeat 3 --json "$@" 2>/dev/null > "$work/out.json"
python3 - "$work/out.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
runs = d["transcribe_ms"]
print(f"model     {d['model'].split('/')[-1]}")
print(f"audio     {d['audio_secs']:.1f} s")
print(f"load      {d['load_ms']} ms")
print(f"first     {runs[0]} ms   (fresh process: what you feel right after Handy starts)")
print(f"warm      {min(runs[1:]) if len(runs) > 1 else runs[0]} ms   (every dictation after that)")
print(f"speed     {d['rtf']:.0f}x faster than real time")
print(f"text      {d.get('text','').strip()}")
PY
