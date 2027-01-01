#!/bin/bash
# Installs the app on a test iPhone, starts its reopening test and prints what it says. Every step has a limit of its own,
# because a simulator that was never used before can take its time. Usage: run.sh <app> <results folder> <iOS version>
set -uo pipefail
APP="$1"; OUT="$2"; IOS="$3"; BID=io.github.bribebois.launcher2.one
mkdir -p "$OUT" && OUT="$(cd "$OUT" && pwd)"   # the simulator opens the output files itself, from a folder of its own
at() { echo "[$((SECONDS / 60)):$(printf %02d $((SECONDS % 60)))] $*"; }
lim() { perl -e 'alarm shift; exec @ARGV or exit 127' "$@"; }   # ends a command that takes too long
RUNTIME="$(xcrun simctl list runtimes | grep "^iOS $IOS[. ]" | grep -v iPhone | awk '{print $NF}' | tail -1)"   # 27.0, or 26 for the newest of those
DEV=$(xcrun simctl create "Reopen" "iPhone 17 Pro Max" "$RUNTIME") || { echo "no such iPhone"; exit 1; }
at "starting iOS $IOS on $DEV"
lim 60 xcrun simctl boot "$DEV"
lim 420 xcrun simctl bootstatus "$DEV" -b > /dev/null; at "started ($?)"
lim 240 xcrun simctl install "$DEV" "$APP"; at "installed ($?)"
# The first start on a new simulator can take longer than it allows, so it gets a few
for TRY in 1 2 3 4; do
  SIMCTL_CHILD_ONLY=reopen lim 240 xcrun simctl launch --terminate-running-process --stdout="$OUT/console.log" --stderr="$OUT/console.log" "$DEV" "$BID" && { at "launched at try $TRY"; break; }
  at "didn't launch at try $TRY"
  lim 60 xcrun simctl spawn "$DEV" log show --last 2m --style compact --predicate 'eventMessage CONTAINS[c] "bribebois" AND (eventMessage CONTAINS[c] "fail" OR eventMessage CONTAINS[c] "terminat" OR eventMessage CONTAINS[c] "exit" OR eventMessage CONTAINS[c] "watchdog")' 2> /dev/null | cut -c1-360 | tail -14
  sleep 5
done
DOCS="$(lim 60 xcrun simctl get_app_container "$DEV" "$BID" data)/Documents"
SEEN=0; QUIET=$SECONDS; SHOTS=0; END=$((SECONDS + 420))
while [ $SECONDS -lt $END ]; do
  if [ -f "$DOCS/progress.log" ]; then
    NOW=$(wc -l < "$DOCS/progress.log" | tr -d ' ')
    if [ "$NOW" -gt "$SEEN" ]; then sed -n "$((SEEN + 1)),${NOW}p" "$DOCS/progress.log" | cut -c1-220 | sed 's/^/   /'; SEEN=$NOW; QUIET=$SECONDS; fi
  fi
  if [ ! -f "$DOCS/signed" ] && grep -q '^added ' "$DOCS/progress.log" 2> /dev/null; then
    # The program of the game it stored, signed again the way this Mac wants it
    find "$DOCS/Applications" -name Game -type f | while read -r FILE; do
      cp "$FILE" "$OUT/Game" && codesign --force --sign - --identifier io.github.bribebois.reopen "$OUT/Game" && rm "$FILE" && cp "$OUT/Game" "$FILE" && chmod 755 "$FILE" && at "signed $(file -b "$FILE" | cut -c1-80)"
    done
    touch "$DOCS/signed"
  fi
  if [ ! -f "$OUT/beside.png" ] && grep -q '^Beside the launcher its memory bar' "$DOCS/progress.log" 2> /dev/null; then lim 40 xcrun simctl io "$DEV" screenshot "$OUT/beside.png" > /dev/null 2>&1; fi
  # The launcher has turned into the game, so the game's own folder is all there is to go by
  BAR="$DOCS/Games/Small game/Documents/bar.txt"
  if [ -f "$DOCS/whole" ] && [ -f "$BAR" ]; then
    sleep 3; echo "With the whole app its memory bar says: $(cat "$BAR")" | tee -a "$DOCS/progress.log"
    lim 40 xcrun simctl io "$DEV" screenshot "$OUT/whole.png" > /dev/null 2>&1; at "finished"; break
  fi
  [ -f "$DOCS/done" ] && { at "finished"; break; }
  if [ $((SECONDS - QUIET)) -gt 60 ]; then
    SHOTS=$((SHOTS + 1)); at "nothing new for a minute"; lim 40 xcrun simctl io "$DEV" screenshot "$OUT/quiet-$SHOTS.png" > /dev/null 2>&1; QUIET=$SECONDS
    [ $SHOTS -ge 2 ] && break
  fi
  sleep 0.5
done
cp "$DOCS/progress.log" "$OUT/progress.log" 2> /dev/null
echo "--- what the app printed"; grep -v '^REOPEN' "$OUT/console.log" 2> /dev/null | tail -60 | cut -c1-300
echo "--- what the system said about the game"
lim 90 xcrun simctl spawn "$DEV" log show --last 6m --style compact --predicate 'eventMessage CONTAINS[c] "LiveProcess" AND (process == "runningboardd" OR process == "SpringBoard" OR process == "pkd" OR process == "launchd_sim")' 2> /dev/null \
  | grep -i -E 'terminat|exit|kill|invalidat|fault|error' | cut -c1-330 | tail -60
for f in "$OUT"/quiet-*.png "$OUT"/beside.png "$OUT"/whole.png; do [ -f "$f" ] && sips -s format jpeg -s formatOptions 50 -Z 900 "$f" --out "$f.jpg" > /dev/null 2>&1 && echo "PICTURE $(basename "$f" .png) $(base64 -i "$f.jpg" | tr -d '\n')"; done
lim 60 xcrun simctl shutdown "$DEV"
grep -q 'Every start worked' "$OUT/progress.log" && grep -q '^0 of 6 were sent to the background' "$OUT/progress.log" && grep -q 'and the game runs' "$OUT/progress.log" && grep -q 'moved to a folder with its name' "$OUT/progress.log" \
  && grep -q '^Beside the launcher its memory bar says: .* GB   Peak ' "$OUT/progress.log" && grep -q '^With the whole app its memory bar says: .* GB   Peak ' "$OUT/progress.log"
