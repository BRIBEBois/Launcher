#!/bin/bash
# Builds Launcher2.ipa and checks it. Usage: native/build.sh <output folder> [build number]
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p "$1"
OUT="$(cd "$1" && pwd)"
NUMBER="${2:-1}"

# Apple's on-device AI needs Xcode 26 or newer: use the newest one installed
XC="$(ls -d /Applications/Xcode_2[6-9]*.app 2>/dev/null | grep -v -i -E 'beta|release_candidate' | sort -V | tail -1 || true)"
if [ -z "$XC" ]; then echo "No Xcode 26 on this machine:"; ls -d /Applications/Xcode*.app; exit 1; fi
export DEVELOPER_DIR="$XC/Contents/Developer"
xcodebuild -version

if ! xcodebuild -project native/Launcher2.xcodeproj -target Launcher2 -configuration Release -sdk iphoneos \
     SYMROOT="$OUT/sym" OBJROOT="$OUT/obj" build > "$OUT/xcodebuild.log" 2>&1; then
  echo "The build failed:"
  grep -E "error:|fatal" "$OUT/xcodebuild.log" | sort -u | head -60
  echo "--- end of the log"
  tail -40 "$OUT/xcodebuild.log" | cut -c1-400
  exit 1
fi
grep -E "warning:" "$OUT/xcodebuild.log" | sort -u | head -40 || true

APP="$OUT/sym/Release-iphoneos/Launcher2.app"
EXT="$APP/Extensions/FocusSignal.appex"
cp native/AppIcon60x60@2x.png native/AppIcon60x60@3x.png "$APP/"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Info.plist")"
for plist in "$APP/Info.plist" "$EXT/Info.plist"; do
  /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $NUMBER" -c "Set :CFBundleShortVersionString $VERSION" "$plist"
done
printf 'APPL????' > "$APP/PkgInfo"

# iPhone only offers the Focus filter if both the app and its extension carry a description of it
python3 - "$APP" "$EXT" <<'PY'
import json, plistlib, sys, os
app, ext = sys.argv[1:]
ok = True
for name, bundle in (("app", app), ("extension", ext)):
    info = plistlib.load(open(os.path.join(bundle, "Info.plist"), "rb"))
    print(f"{name}: {info['CFBundleIdentifier']} {info['CFBundleShortVersionString']} ({info['CFBundleVersion']}) {info['CFBundlePackageType']}")
    path = os.path.join(bundle, "Metadata.appintents", "extract.actionsdata")
    if not os.path.exists(path):
        print(f"  no App Intents description in the {name}"); ok = False; continue
    actions = json.load(open(path)).get("actions", {})
    found = actions.get("PlayingFocusFilter")
    print(f"  intents: {', '.join(actions) or 'none'}")
    if not found: ok = False; continue
    text = json.dumps(found)
    system = {k: v for k, v in found.items() if "system" in k.lower() or "protocol" in k.lower()}
    print("  filter:", json.dumps(system)[:700])
    if "focus" not in json.dumps(system).lower():
        print("  it isn't marked as a Focus filter"); ok = False
info = plistlib.load(open(os.path.join(ext, "Info.plist"), "rb"))
print("extension point:", info.get("EXAppExtensionAttributes"))
sys.exit(0 if ok else 1)
PY

codesign --force --sign - --timestamp=none "$EXT" || echo "Skipped signing the extension; FlareStore signs it anyway"
codesign --force --sign - --timestamp=none "$APP" || echo "Skipped signing the app; FlareStore signs it anyway"
rm -rf "$OUT/Payload" "$OUT/Launcher2.ipa"
mkdir "$OUT/Payload"
cp -R "$APP" "$OUT/Payload/"
(cd "$OUT" && zip -qry Launcher2.ipa Payload && ls -l Launcher2.ipa)
(cd "$OUT/Payload" && find . -type f | sort)
