#!/usr/bin/env bash
# Record a short clip from one mic and measure what happens to the Bluetooth link.
#
#   scripts/mic-check.sh                       AirPods, 5 s
#   scripts/mic-check.sh "MacBook Pro" --play  any device name substring; --play replays it
#   scripts/mic-check.sh --list                list input devices
#
# Answers two questions: how loud and clean is this mic, and does opening the
# AirPods mic drop their playback sample rate (the "phone call" sound)?
set -euo pipefail

MATCH="AirPods Pro"; SECS=5; PLAY=0
while (( $# )); do
  case "$1" in
    --list) { ffmpeg -hide_banner -f avfoundation -list_devices true -i "" 2>&1 || true; } | sed -n '/audio devices/,$p' | grep -E '\] \[[0-9]+\] ' | sed 's/^\[[^]]*\] //'; exit 0 ;;
    --play) PLAY=1 ;;
    --seconds) SECS="$2"; shift ;;
    -h|--help) sed -n '2,10p' "$0"; exit 0 ;;
    *) MATCH="$1" ;;
  esac
  shift
done

command -v ffmpeg >/dev/null || { echo "needs ffmpeg (brew install ffmpeg)" >&2; exit 1; }

# ffmpeg exits non-zero after listing devices, so capture the list once.
devices=$(ffmpeg -hide_banner -f avfoundation -list_devices true -i "" 2>&1 | sed -n '/audio devices/,$p' || true)
line=$(grep -F "$MATCH" <<<"$devices" | head -1 || true)
[[ -n "$line" ]] || { echo "No input device matching '$MATCH'. Try --list." >&2; exit 1; }
idx=$(sed -E 's/.*\] \[([0-9]+)\] .*/\1/' <<<"$line")
name=$(sed -E 's/.*\] \[[0-9]+\] (.*)  \[uid.*/\1/' <<<"$line")

airpods_rates() {  # e.g. "Ian's AirPods Pro in=24000 Hz  Ian's AirPods Pro out=48000 Hz"
  system_profiler SPAudioDataType 2>/dev/null | awk '
    /^        [^ ].*:$/ {d=$0; gsub(/^ +|:$/,"",d); io=""}
    /Input Channels/ {io="in"} /Output Channels/ {io="out"}
    /Current SampleRate/ && d ~ /AirPods/ {printf "%s %s=%s Hz  ", d, io, $3}'
  echo
}

clip="${TMPDIR:-/tmp}/mic-check-$$.wav"
echo "Mic: [$idx] $name"
echo "Before recording: $(airpods_rates)"
echo "Recording ${SECS}s. Say something normal, e.g. \"refactor the auth module and run the tests\"."
ffmpeg -hide_banner -loglevel error -f avfoundation -i ":$idx" -t "$SECS" -y "$clip" &
rec=$!
sleep 2
during=$(airpods_rates)
wait $rec
echo "While recording:  $during"
echo "After recording:  $(airpods_rates)"

stats=$(ffmpeg -hide_banner -i "$clip" -af volumedetect -f null - 2>&1)
sr=$(ffprobe -v error -select_streams a:0 -show_entries stream=sample_rate -of csv=p=0 "$clip")
mean=$(echo "$stats" | sed -n 's/.*mean_volume: \(.*\) dB/\1/p')
peak=$(echo "$stats" | sed -n 's/.*max_volume: \(.*\) dB/\1/p')
echo "Clip: ${sr} Hz captured, mean ${mean} dB, peak ${peak} dB  ($clip)"
# Judge by the peak: the mean is mostly pauses between words.
awk -v p="$peak" 'BEGIN{ if (p=="") exit;
  if (p < -35) print "  Very quiet: did you speak? Check this is the mic you think, and that it is not muted.";
  else if (p > -1) print "  Clipping: you are loud or too close.";
  else print "  Speech level looks usable for dictation." }'
if (( PLAY )); then afplay "$clip"; fi
echo "Delete the clip when done: rm \"$clip\""
