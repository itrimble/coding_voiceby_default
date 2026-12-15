#!/usr/bin/env bash
# Build "Voice by Default.app", the standalone dictation app, from app/VoiceApp.
#
#   scripts/build-voiceby.sh                 test VoiceCore and VoiceApp, build release, bundle, sign -> app/VoiceApp/.build/Voice by Default.app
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
JOBS="${SWIFT_JOBS:-2}"
BRAND_ICON="${BRAND_ICON:-01-arc}"
NOTARIZE="${NOTARIZE:-0}"
ENTITLEMENTS="$ROOT/app/VoiceApp/VoiceBy.entitlements"

[[ "${SKIP_TESTS:-0}" == 1 ]] || (cd "$ROOT/app/VoiceCore" && swift test --jobs "$JOBS")
# The app tests load a real model and skip themselves when none is installed.
[[ "${SKIP_TESTS:-0}" == 1 ]] || (cd "$ROOT/app/VoiceApp" && swift test --jobs "$JOBS")

cd "$ROOT/app/VoiceApp"
swift build --jobs "$JOBS" --disable-automatic-resolution -c release --product VoiceBy
BIN="$(swift build --disable-automatic-resolution -c release --show-bin-path)/VoiceBy"
OUT="$ROOT/app/VoiceApp/.build/$APP_NAME.app"

rm -rf "$OUT"
mkdir -p "$OUT/Contents/MacOS" "$OUT/Contents/Resources"
EXE="$OUT/Contents/MacOS/VoiceBy"
cp "$BIN" "$EXE"
mkdir -p "$OUT/Contents/Frameworks"
FRAMEWORK="$OUT/Contents/Frameworks/Sparkle.framework"
ditto "$(dirname "$BIN")/Sparkle.framework" "$FRAMEWORK"
SPARKLE_KEY="$(cat "$ROOT/app/VoiceApp/SparklePublicKey.txt")"
[[ "${#SPARKLE_KEY}" == 44 ]] || { echo "Invalid Sparkle public key" >&2; exit 1; }
# Ship a self-contained app. SwiftPM also inserts absolute paths to the build machine.
edits=()
have_frameworks=0
while IFS= read -r path; do
  case "$path" in
    @executable_path/../Frameworks) have_frameworks=1 ;;
    /usr/lib/swift|@loader_path) ;;
    /*) edits+=(-delete_rpath "$path") ;;
  esac
done < <(otool -l "$EXE" | awk '/cmd LC_RPATH$/ {getline; getline; sub(/^ +path /,""); sub(/ \(offset [0-9]+\)$/,""); print}')
if [[ "$have_frameworks" == 0 ]]; then edits+=(-add_rpath @executable_path/../Frameworks); fi
if (( ${#edits[@]} )); then install_name_tool "${edits[@]}" "$EXE"; fi

NOTICES="$OUT/Contents/Resources/Licenses"
mkdir -p "$NOTICES"
cp .build/checkouts/FluidAudio/LICENSE "$NOTICES/FluidAudio.txt"
ditto .build/checkouts/FluidAudio/ThirdPartyLicenses "$NOTICES/FluidAudio-ThirdParty"
cp .build/checkouts/Sparkle/LICENSE "$NOTICES/Sparkle.txt"
ICNS="$ROOT/branding/icons/AppIcon-$BRAND_ICON.icns"
[[ -f "$ICNS" ]] || { echo "No app icon at $ICNS (BRAND_ICON=$BRAND_ICON)" >&2; exit 1; }
cp "$ICNS" "$OUT/Contents/Resources/AppIcon.icns"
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
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.3.0</string>
  <key>CFBundleVersion</key><string>8</string>
  <key>SUFeedURL</key><string>https://github.com/itrimble/coding_voiceby_default/releases/latest/download/appcast.xml</string>
  <key>SUPublicEDKey</key><string>$SPARKLE_KEY</string>
  <key>SUVerifyUpdateBeforeExtraction</key><true/>
  <key>SURequireSignedFeed</key><true/>
  <key>SURequireFeedBundleIdentifier</key><true/>
  <key>SUEnableInstallerLauncherService</key><true/>
  <key>SUEnableAutomaticChecks</key><false/>
  <key>SUScheduledCheckInterval</key><integer>86400</integer>
  <key>SUAllowsAutomaticUpdates</key><false/>
  <key>SUSendProfileInfo</key><false/>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSMicrophoneUsageDescription</key><string>Voice by Default uses the microphone during dictation. It transcribes speech on this Mac.</string>
</dict></plist>
PLIST

# The sandbox is part of every build. A notarized build uses Developer ID; a local build uses the
# Apple Development identity so the microphone/Input Monitoring grants survive.
if [[ -z "${SIGN_ID:-}" ]]; then
  if [[ "$NOTARIZE" == 1 ]]; then
    SIGN_ID="$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -1)"
  else
    SIGN_ID="$(security find-identity -v -p codesigning | sed -n 's/.*"\(Apple Development: [^"]*\)".*/\1/p' | head -1)"
  fi
fi
[[ -n "$SIGN_ID" ]] || { echo "No suitable signing identity found; set SIGN_ID." >&2; exit 1; }
[[ -f "$ENTITLEMENTS" ]] || { echo "Missing entitlements: $ENTITLEMENTS" >&2; exit 1; }

# Sign nested tools inside out. The host already has network access and does not use Downloader.xpc.
VERSION_DIR="$FRAMEWORK/Versions/B"
for nested in "$VERSION_DIR"/XPCServices/*.xpc "$VERSION_DIR/Autoupdate" "$VERSION_DIR/Updater.app" "$FRAMEWORK"; do
  codesign --force --sign "$SIGN_ID" --options runtime --timestamp "$nested"
done

# Sign resource bundles before the app; the app seal covers them.
for b in "$OUT/Contents/Resources"/*.bundle; do
  [[ -d "$b" ]] && codesign --force --sign "$SIGN_ID" --options runtime --timestamp "$b"
done
codesign --force --sign "$SIGN_ID" --identifier "$BUNDLE_ID" --options runtime --timestamp \
  --entitlements "$ENTITLEMENTS" "$OUT"
codesign --verify --deep --strict "$OUT"

if [[ "$NOTARIZE" == 1 ]]; then
  : "${NOTARY_KEY:?set NOTARY_KEY to the App Store Connect .p8 path}"
  : "${NOTARY_KEY_ID:?set NOTARY_KEY_ID}"
  : "${NOTARY_ISSUER:?set NOTARY_ISSUER}"
  ZIP="$ROOT/app/VoiceApp/.build/VoiceBy-notarize.zip"
  rm -f "$ZIP"
  ditto -c -k --keepParent "$OUT" "$ZIP"
  xcrun notarytool submit "$ZIP" --key "$NOTARY_KEY" --key-id "$NOTARY_KEY_ID" \
    --issuer "$NOTARY_ISSUER" --wait
  xcrun stapler staple "$OUT"
  spctl -a -vv --type execute "$OUT"
  rm -f "$ZIP"
fi
echo "Built and signed with: $SIGN_ID"
echo "$OUT"
