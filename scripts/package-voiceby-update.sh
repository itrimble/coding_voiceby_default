#!/usr/bin/env bash
# Package a stapled release for GitHub and Gumroad. Signing keys stay in the login keychain.
# SPARKLE_BIN=/path/to/Sparkle/bin scripts/package-voiceby-update.sh OUTDIR NOTES.txt
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/app/VoiceApp/.build/Voice by Default.app"
PLIST="$APP/Contents/Info.plist"
OUT="${1:?New output directory required}"
NOTES="${2:?Plain-text release notes required}"
: "${SPARKLE_BIN:?Set SPARKLE_BIN to the pinned Sparkle release tools directory}"
ACCOUNT=com.remnantsecurity.voicebydefault
get() { /usr/libexec/PlistBuddy -c "Print :$1" "$PLIST"; }
[[ -s "$NOTES" && ! -e "$OUT" ]] || { echo "Need release notes and a fresh output directory." >&2; exit 1; }
codesign --verify --deep --strict "$APP"
xcrun stapler validate "$APP"
spctl -a -t execute "$APP"
[[ "$(get CFBundleIdentifier)" == "$ACCOUNT" ]]
[[ "$(get SUPublicEDKey)" == "$("$SPARKLE_BIN/generate_keys" --account "$ACCOUNT" -p)" ]]
[[ "$(get SUPublicEDKey)" == "$(cat "$ROOT/app/VoiceApp/SparklePublicKey.txt")" ]]
[[ "$(get SURequireSignedFeed)" == true && "$(get SURequireFeedBundleIdentifier)" == true ]]
[[ "$(get SUVerifyUpdateBeforeExtraction)" == true ]]
[[ "$(get SUFeedURL)" == https://github.com/itrimble/coding_voiceby_default/releases/latest/download/appcast.xml ]]
[[ "$(lipo -archs "$APP/Contents/MacOS/VoiceBy")" == arm64 ]]

VERSION="$(get CFBundleShortVersionString)"
BUILD="$(get CFBundleVersion)"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$BUILD" =~ ^[0-9]+$ ]]
ARCHIVE="Voice-by-Default-$VERSION-arm64.zip"
mkdir -p "$OUT"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$OUT/$ARCHIVE"
SIGN="$SPARKLE_BIN/sign_update"
SIG="$("$SIGN" --account "$ACCOUNT" -p "$OUT/$ARCHIVE")"
"$SIGN" --account "$ACCOUNT" --verify "$OUT/$ARCHIVE" "$SIG"

python3 - "$OUT/$ARCHIVE" "$NOTES" "$VERSION" "$BUILD" "$ACCOUNT" "$(get LSMinimumSystemVersion)" "$SIG" <<'PYTHON'
import datetime
from email.utils import format_datetime
import pathlib
import sys
import xml.etree.ElementTree as ET

archive, notes = map(pathlib.Path, sys.argv[1:3])
version, build, identifier, minimum, signature = sys.argv[3:]
namespace = 'http://www.andymatuschak.org/xml-namespaces/sparkle'
ET.register_namespace('sparkle', namespace)
sparkle = '{' + namespace + '}'
rss = ET.Element('rss', version='2.0')
channel = ET.SubElement(rss, 'channel')
ET.SubElement(channel, 'title').text = 'Voice by Default'
ET.SubElement(channel, sparkle + 'bundleIdentifier').text = identifier
item = ET.SubElement(channel, 'item')
ET.SubElement(item, 'title').text = 'Voice by Default ' + version
ET.SubElement(item, sparkle + 'version').text = build
ET.SubElement(item, sparkle + 'shortVersionString').text = version
ET.SubElement(item, sparkle + 'minimumSystemVersion').text = minimum
ET.SubElement(item, 'pubDate').text = format_datetime(datetime.datetime.now(datetime.timezone.utc))
ET.SubElement(item, 'description', {sparkle + 'format': 'plain-text'}).text = notes.read_text().strip()
ET.SubElement(item, 'enclosure', {
    'url': f'https://github.com/itrimble/coding_voiceby_default/releases/download/v{version}/{archive.name}',
    'length': str(archive.stat().st_size),
    'type': 'application/octet-stream',
    sparkle + 'edSignature': signature,
})
ET.indent(rss)
ET.ElementTree(rss).write(archive.with_name('appcast.xml'), encoding='utf-8', xml_declaration=True)
PYTHON

"$SIGN" --account "$ACCOUNT" "$OUT/appcast.xml"
"$SIGN" --account "$ACCOUNT" --verify "$OUT/appcast.xml"
(cd "$OUT" && shasum -a 256 "$ARCHIVE" appcast.xml > SHA256SUMS && shasum -a 256 -c SHA256SUMS)
