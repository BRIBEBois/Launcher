#!/bin/bash
# Fetches the one prebuilt library the JIT helper links, from StikJIT's own repository, and checks it's the exact file.
set -euo pipefail
cd "$(dirname "$0")/.."
FILE=Vendor/StikJIT/idevice/libidevice_ffi.a
SUM=4db23fe1d342927b9480bb9a8577f219994365621dc28aa0018e23ea1990ecc8
URL=https://raw.githubusercontent.com/StikDebug/StikJIT/32287268fa5824f9edce4cb359f5833ce0cf7b00/idevice/libidevice_ffi.a
if [ ! -f "$FILE" ] || [ "$(shasum -a 256 "$FILE" | cut -d' ' -f1)" != "$SUM" ]; then curl -fsSL --retry 3 -o "$FILE" "$URL"; fi
[ "$(shasum -a 256 "$FILE" | cut -d' ' -f1)" = "$SUM" ] || { echo "libidevice_ffi.a isn't the expected file"; rm -f "$FILE"; exit 1; }
echo "libidevice_ffi.a checked"
