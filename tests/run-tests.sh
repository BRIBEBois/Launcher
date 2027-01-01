#!/bin/bash
# Installs the test app in a big and a small iPhone simulator, takes the screenshots it asks for, streams its
# progress into the log and collects its report. If the app stops making progress it records where it's
# stuck (a stack sample and a screenshot) and moves on; if it crashes it keeps the crash report.
set -uo pipefail
APP="$1"
OUT="$(cd "$(dirname "$2")" && pwd)/$(basename "$2")"
BID="${BID:-io.github.bribebois.launcher2.tests}"
mkdir -p "$OUT/shots"

RUNTIME=$(xcrun simctl list runtimes -j | python3 -c '
import json, sys
rs = [r for r in json.load(sys.stdin)["runtimes"] if r.get("platform") == "iOS" and r.get("isAvailable") and int(r["version"].split(".")[0]) >= 26]
rs.sort(key=lambda r: [int(x) for x in r["version"].split(".")])
print(rs[-1]["identifier"] if rs else "")')
if [ -n "${IOS:-}" ]; then RUNTIME="$(xcrun simctl list runtimes | grep "^iOS $IOS " | awk '{print $NF}' | head -1)"; fi   # a version of its own
echo "runtime: $RUNTIME"
if [ -z "$RUNTIME" ]; then xcrun simctl list runtimes; exit 1; fi

# A screenshot that gives up after 30 seconds instead of hanging
shot() {
  xcrun simctl io "$1" screenshot "$2" > /dev/null 2>&1 &
  local p=$!
  for _ in $(seq 1 120); do
    kill -0 $p 2> /dev/null || return 0
    sleep 0.25
  done
  kill $p 2> /dev/null
  echo "   screenshot timed out: $(basename "$2")"
}

for TYPE in "iPhone 17 Pro Max" "iPhone 16e"; do
  TAG="${TYPE// /-}"
  DEV=$(xcrun simctl create "Tests $TYPE" "$TYPE" "$RUNTIME" 2> /dev/null) || { echo "no simulator type $TYPE"; continue; }
  echo "== $TYPE ($DEV)"
  T0=$SECONDS
  xcrun simctl boot "$DEV"
  xcrun simctl bootstatus "$DEV" -b > /dev/null
  echo "   booted in $((SECONDS - T0))s"
  xcrun simctl install "$DEV" "$APP"
  LAUNCHED=$(SIMCTL_CHILD_ONLY="${ONLY:-}" xcrun simctl launch --stdout="$OUT/console-$TAG.log" --stderr="$OUT/console-$TAG.log" "$DEV" "$BID")
  PID=$(echo "$LAUNCHED" | awk '{print $NF}')
  echo "   launched: $LAUNCHED"
  DATA=$(xcrun simctl get_app_container "$DEV" "$BID" data)
  DOCS="$DATA/Documents"
  SEEN=0
  LAST=$SECONDS
  END=$((SECONDS + 1200))
  STATUS="timed out"
  while [ $SECONDS -lt $END ]; do
    if [ -f "$DOCS/snap-request" ]; then
      NAME=$(cat "$DOCS/snap-request")
      shot "$DEV" "$OUT/shots/$NAME.png"
      rm -f "$DOCS/snap-request"
      LAST=$SECONDS
    fi
    if [ -f "$DOCS/progress.log" ]; then
      NOW=$(wc -l < "$DOCS/progress.log" | tr -d ' ')
      if [ "$NOW" -gt "$SEEN" ]; then
        sed -n "$((SEEN + 1)),${NOW}p" "$DOCS/progress.log" | sed 's/^/   /'
        SEEN=$NOW
        LAST=$SECONDS
      fi
    fi
    if [ -f "$DOCS/done" ]; then STATUS="finished"; break; fi
    if ! kill -0 "$PID" 2> /dev/null; then STATUS="the app stopped"; break; fi
    if [ $((SECONDS - LAST)) -gt 120 ]; then
      STATUS="stuck"
      echo "   no progress for 2 minutes; recording where the app is"
      shot "$DEV" "$OUT/shots/$TAG-stuck.png"
      sample "$PID" 3 -file "$OUT/stuck-$TAG.txt" > /dev/null 2>&1
      awk '/Call graph:/{on=1} on' "$OUT/stuck-$TAG.txt" | head -120
      break
    fi
    sleep 0.25
  done
  echo "   $TYPE: $STATUS after $((SECONDS - T0))s"
  echo "$TAG $STATUS" >> "$OUT/status.txt"
  if cp "$DOCS/report.json" "$OUT/report-$TAG.json" 2> /dev/null; then
    python3 - "$OUT/report-$TAG.json" <<'PY'
import json, sys
r = json.load(open(sys.argv[1]))
print(f"   {r['passed']} checks passed, {r['failed']} failed")
for f in r['failures'][:80]:
    print("   - " + f)
print(f"   {r['layoutChecked']} layouts checked, {len(r['layoutProblems'])} with problems")
for p in r['layoutProblems'][:80]:
    print("   - " + p)
for m in r['measures']:
    print(f"   measured {m['what']}: left {m['left']}, across {m['across']}")
PY
  else
    echo "   no report"
  fi
  cp "$DOCS/progress.log" "$OUT/progress-$TAG.log" 2> /dev/null
  if [ "$STATUS" != "finished" ]; then
    echo "   last lines the app printed:"
    tail -40 "$OUT/console-$TAG.log" 2> /dev/null | sed 's/^/   | /'
  fi
  kill "$PID" 2> /dev/null
  xcrun simctl shutdown "$DEV" 2> /dev/null
done
cp ~/Library/Logs/DiagnosticReports/*Launcher2Tests* "$OUT/" 2> /dev/null
# A check that failed, or an app that never finished, fails the whole run, so a green mark means every check passed
python3 - "$OUT" <<'PY'
import glob, json, sys
out, bad = sys.argv[1], []
states = [l.split(' ', 1) for l in open(out + '/status.txt').read().splitlines() if ' ' in l]
for name, state in states:
    if state != 'finished': bad.append(f"{name}: {state}")
for path in glob.glob(out + '/report-*.json'):
    r = json.load(open(path))
    if r['failed'] or r['layoutProblems']: bad.append(f"{path.split('/')[-1]}: {r['failed']} checks failed, {len(r['layoutProblems'])} layouts with problems")
if not states or not glob.glob(out + '/report-*.json'): bad.append('nothing was tested')
for line in bad: print('NOT PASSED ' + line)
sys.exit(1 if bad else 0)
PY
