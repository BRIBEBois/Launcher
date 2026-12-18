#!/bin/bash
# Installs the layout test in a big and a small iPhone simulator, takes the screenshots it asks for,
# and collects its report.
set -uo pipefail
APP="$1"
OUT="$2"
BID=io.github.bribebois.launcher2.layouttest
mkdir -p "$OUT/shots"
RUNTIME=$(xcrun simctl list runtimes -j | python3 -c '
import json, sys
rs = [r for r in json.load(sys.stdin)["runtimes"] if r.get("platform") == "iOS" and r.get("isAvailable") and r["version"].split(".")[0] >= "26"]
rs.sort(key=lambda r: [int(x) for x in r["version"].split(".")])
print(rs[-1]["identifier"] if rs else "")')
echo "runtime: $RUNTIME"
if [ -z "$RUNTIME" ]; then xcrun simctl list runtimes; exit 1; fi
for TYPE in "iPhone 17 Pro Max" "iPhone 16e"; do
  DEV=$(xcrun simctl create "Layout $TYPE" "$TYPE" "$RUNTIME" 2>/dev/null) || { echo "no simulator type $TYPE"; continue; }
  TAG="${TYPE// /-}"
  echo "== $TYPE ($DEV)"
  xcrun simctl boot "$DEV"
  xcrun simctl bootstatus "$DEV" -b > /dev/null
  xcrun simctl install "$DEV" "$APP"
  xcrun simctl launch --console-pty "$DEV" "$BID" > "$OUT/console-$TAG.log" 2>&1 &
  LAUNCH=$!
  DATA=""
  for i in $(seq 1 60); do
    DATA=$(xcrun simctl get_app_container "$DEV" "$BID" data 2>/dev/null) && [ -n "$DATA" ] && break
    sleep 1
  done
  DOCS="$DATA/Documents"
  END=$((SECONDS + 1200))
  while [ $SECONDS -lt $END ]; do
    if [ -f "$DOCS/snap-request" ]; then
      NAME=$(cat "$DOCS/snap-request")
      xcrun simctl io "$DEV" screenshot "$OUT/shots/$NAME.png" > /dev/null 2>&1
      rm -f "$DOCS/snap-request"
    fi
    [ -f "$DOCS/done" ] && break
    if ! kill -0 $LAUNCH 2>/dev/null; then echo "the test app stopped"; break; fi
    sleep 0.25
  done
  cp "$DOCS/report.json" "$OUT/report-$TAG.json" 2>/dev/null || echo "no report for $TYPE"
  cp "$DOCS/progress.log" "$OUT/progress-$TAG.log" 2>/dev/null
  tail -3 "$OUT/progress-$TAG.log" 2>/dev/null
  kill $LAUNCH 2>/dev/null
  xcrun simctl shutdown "$DEV" 2>/dev/null
done
cp ~/Library/Logs/DiagnosticReports/*LayoutTest* "$OUT/" 2>/dev/null
exit 0
