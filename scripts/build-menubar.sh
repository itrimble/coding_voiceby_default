#!/usr/bin/env bash
# Test and build the Voice Bar menu bar app (release). Heavy, so submit it through the build fleet:
#   buildctl run --project "$PWD" --agent claude --requires swift --os macos --memory-gb 4 --disk-gb 6 \
#     --output menubar/.build/release/VoiceBar -- bash scripts/build-menubar.sh
# Then: scripts/install-menubar.sh
set -euo pipefail
cd "$(dirname "$0")/../menubar"
swift test
swift build -c release
ls -l .build/release/VoiceBar
