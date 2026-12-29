#!/bin/bash
# Builds Launcher2-one.ipa and checks it. Usage: engine/build.sh <output folder> [build number]
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p "$1"
OUT="$(cd "$1" && pwd)"
NUMBER="${2:-1}"

XC="$(ls -d /Applications/Xcode_2[6-9]*.app 2>/dev/null | grep -v -i -E 'beta|release_candidate' | sort -V | tail -1 || true)"
if [ -z "$XC" ]; then echo "No Xcode 26 or newer on this machine:"; ls -d /Applications/Xcode*.app; exit 1; fi
export DEVELOPER_DIR="$XC/Contents/Developer"
xcodebuild -version

bash engine/Scripts/fetch-libidevice.sh

if ! xcodebuild archive -project engine/LiveContainer.xcodeproj -scheme LiveContainer -configuration Release \
     -sdk iphoneos -arch arm64 -derivedDataPath "$OUT/derived" -archivePath "$OUT/one" > "$OUT/xcodebuild.log" 2>&1; then
  echo "The build failed:"
  grep -E "error:|fatal|Undefined symbol|ld: " "$OUT/xcodebuild.log" | sort -u | cut -c1-600 | head -120 || true
  echo "--- what the scripts said"
  grep -A60 "^PhaseScriptExecution" "$OUT/xcodebuild.log" | grep -v -E "^    (cd|export|setenv) " | cut -c1-300 | tail -60 || true
  echo "--- end of the log"
  tail -40 "$OUT/xcodebuild.log" | cut -c1-400
  exit 1
fi

rm -rf "$OUT/Payload" "$OUT/Launcher2-one.ipa"
mkdir "$OUT/Payload"
APP="$OUT/Payload/LiveContainer.app"
cp -R "$OUT/one.xcarchive/Products/Applications/LiveContainer.app" "$APP"
# iPhone looks for this kind of extension in Extensions. Xcode puts it with the older kind in PlugIns.
EXT="$APP/Extensions/FocusSignal.appex"
mkdir -p "$APP/Extensions"
if [ -d "$APP/PlugIns/FocusSignal.appex" ]; then mv "$APP/PlugIns/FocusSignal.appex" "$EXT"; fi
# The engine's JIT helper stays out of Launcher 2, along with the share extension it's made from, which is never shown
rm -rf "$APP/PlugIns/JITHelper.appex" "$APP/PlugIns/ShareExtension.appex"
cp native/AppIcon60x60@2x.png native/AppIcon60x60@3x.png "$APP/"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Info.plist")"
for plist in "$APP/Info.plist" "$APP"/PlugIns/*.appex/Info.plist "$EXT/Info.plist"; do
  /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $NUMBER" -c "Set :CFBundleShortVersionString $VERSION" "$plist"
done
printf 'APPL????' > "$APP/PkgInfo"

# iPhone reads the Focus filter's description from the app itself, but the launcher's code is in a framework here
if [ ! -d "$APP/Metadata.appintents" ]; then
  cp -R "$APP/Frameworks/LiveContainerSwiftUI.framework/Metadata.appintents" "$APP/"
fi
python3 engine/Scripts/check-app.py "$APP"

# Sign without a certificate, from the inside out, keeping the permissions the app asks for. FlareStore signs it again.
sign() { codesign --force --sign - --timestamp=none "$@"; }
find "$APP/Frameworks" -maxdepth 1 \( -name '*.framework' -o -name '*.dylib' \) -print0 | while IFS= read -r -d '' f; do sign "$f"; done
permit() { python3 engine/Scripts/entitlements.py "$1" "$OUT/$(basename "$1").plist"; echo "$OUT/$(basename "$1").plist"; }
sign --entitlements "$(permit engine/LiveProcess/LiveProcess.entitlements)" "$APP/PlugIns/LiveProcess.appex"
sign --entitlements "$(permit engine/FocusSignal.entitlements)" "$EXT"
sign --entitlements "$(permit engine/entitlements.xml)" "$APP"
codesign --verify --deep --strict "$APP" && echo "The signature holds together"

(cd "$OUT" && zip -qry Launcher2-one.ipa Payload && ls -l Launcher2-one.ipa)
(cd "$OUT/Payload" && find . -maxdepth 4 | sort | grep -v -E '\.lproj' | head -80)
