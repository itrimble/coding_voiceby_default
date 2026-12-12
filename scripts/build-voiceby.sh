#!/usr/bin/env bash
# Build "Voice by Default.app", the standalone dictation app, from app/VoiceApp.
#
#   scripts/build-voiceby.sh                 test VoiceCore, build release, bundle, sign -> app/VoiceApp/.build/Voice by Default.app
#   SIGN_ID="Apple Development: …" scripts/build-voiceby.sh
#   SKIP_TESTS=1 scripts/build-voiceby.sh
#
# Heavy, so submit it through the build fleet:
#   buildctl run --project "$PWD" --agent claude --requires swift --os macos --memory-gb 4 --disk-gb 6 \
#     --output "app/VoiceApp/.build/Voice by Default.app" -- bash scripts/build-voiceby.sh
#
# Sign with a stable identity, never ad hoc: macOS ties the Microphone, Input Monitoring and
# Accessibility grants to the signature, and an ad-hoc build loses all three on every rebuild.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="Voice by Default"
BUNDLE_ID="com.remnantsecurity.voicebydefault"

[[ "${SKIP_TESTS:-0}" == 1 ]] || (cd "$ROOT/app/VoiceCore" && swift test)

cd "$ROOT/app/VoiceApp"
swift build -c release --product VoiceBy
BIN="$(swift build -c release --show-bin-path)/VoiceBy"
OUT="$ROOT/app/VoiceApp/.build/$APP_NAME.app"

rm -rf "$OUT"
mkdir -p "$OUT/Contents/MacOS" "$OUT/Contents/Resources"
cp "$BIN" "$OUT/Contents/MacOS/VoiceBy"
# Resource bundles SwiftPM built for dependencies (FluidAudio ships one). Without them the app only
# works on the machine that built it, through the absolute build path baked into the binary.
for b in "$(dirname "$BIN")"/*.bundle; do [[ -e "$b" ]] && cp -R "$b" "$OUT/Contents/Resources/"; done
cat > "$OUT/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleName</key><string>$APP_NAME</string>
  <key>CFBundleDisplayName</key><string>$APP_NAME</string>
  <key>CFBundleExecutable</key><string>VoiceBy</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSMicrophoneUsageDescription</key><string>Voice by Default listens while you hold the dictation key and turns what you say into text. Audio is never saved or sent anywhere.</string>
</dict></plist>
PLIST

# First Apple Development identity unless one is given.
SIGN_ID="${SIGN_ID:-$(security find-identity -v -p codesigning | sed -n 's/.*"\(Apple Development: [^"]*\)".*/\1/p' | head -1)}"
[[ -n "$SIGN_ID" ]] || { echo "No Apple Development signing identity found; set SIGN_ID." >&2; exit 1; }
codesign --force --sign "$SIGN_ID" --identifier "$BUNDLE_ID" "$OUT"
codesign --verify --strict "$OUT"
echo "Built and signed with: $SIGN_ID"
echo "$OUT"
