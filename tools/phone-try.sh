#!/bin/bash
# Runs the iPhone app on one of the project's own simulators for a while and prints what it
# said: its "[Pythia debug]" lines and what its hang watch wrote down. With the stand-in PC and
# library (no PC is asked anything). Run on the Mac mini after `tools/mbuild.sh phone`.
#
#   tools/phone-try.sh phone|duo SECONDS [launch arguments...]
#
# TRY_SHOT=NAME also takes a picture (/tmp/pythia-NAME.png) before the app is stopped;
# TRY_SHOTS=4 takes that many, a second apart (/tmp/pythia-NAME-1.png ...), for seeing something move.
# TRY_LEAVE=<seconds> sends the app to the background that long before the end (by opening
# Settings in the simulator). The simulator is left booted: `tools/phone-shots.sh off`.
#
# The app is stopped by its process number at the end, whatever state it is in: one that goes
# round and round in a layout answers nothing the simulator asks of it, grows by half a
# gigabyte a minute, and once kept this script waiting on it for ten minutes.
set -u
cd "$(dirname "$0")/.."
BUNDLE_ID=dev.rogersquare.pythia

udid() { xcrun simctl list devices | grep "$1 (" | head -1 | sed -E 's/.*\(([0-9A-F-]{36})\).*/\1/'; }

case "${1:-}" in
    phone) SIM="Pythia Phone"; KIND="iPhone 18 Pro"; DISPLAY_FLAG="" ;;
    duo)   SIM="Pythia Duo";   KIND="iPhone Duo"; DISPLAY_FLAG="--display=primary" ;;
    *) echo "usage: tools/phone-try.sh phone|duo SECONDS [launch arguments...]"; exit 2 ;;
esac
SECONDS_UP=$2; shift 2

ID=$(udid "$SIM")
if [ -z "$ID" ]; then ID=$(xcrun simctl create "$SIM" "$KIND"); echo "Created simulator $SIM ($ID)"; fi
xcrun simctl boot "$ID" 2>/dev/null || true
xcrun simctl bootstatus "$ID" -b >/dev/null
# This simulator's copy of the app, by the path only it has.
app_pid() { ps -axo pid,command | grep "CoreSimulator/Devices/$ID/data/Containers/Bundle/Application/.*/Pythia.app/Pythia" | grep -v grep | awk '{print $1}' | head -1; }
OLD=$(app_pid); [ -n "$OLD" ] && kill -9 "$OLD" 2>/dev/null
xcrun simctl install "$ID" build/dd/Build/Products/Debug-iphonesimulator/Pythia.app
DATA=$(xcrun simctl get_app_container "$ID" "$BUNDLE_ID" data 2>/dev/null)
TRACE="$DATA/Library/Caches/crash-reports/trace.txt"
rm -f "$TRACE"
OUT=$(mktemp /tmp/pythia-try.XXXXXX)
# (The app's own lines come down this pipe until it is stopped.)
# TRY_BARE=1 leaves the stand-in PC and library out: only the arguments given.
STANDIN="-pythia.debug.sampleHost YES -pythia.debug.sampleLibrary YES"
[ -n "${TRY_BARE:-}" ] && STANDIN=""
xcrun simctl launch --console-pty "$ID" "$BUNDLE_ID" $STANDIN "$@" > "$OUT" 2>&1 &
LAUNCH=$!
LEAVER=""
if [ -n "${TRY_LEAVE:-}" ]; then
    sleep $((SECONDS_UP - TRY_LEAVE))
    # (In the background: the simulator answers this only once the app has got out of the way.)
    xcrun simctl launch "$ID" com.apple.Preferences >/dev/null 2>&1 &
    LEAVER=$!
    sleep "$TRY_LEAVE"
else
    sleep "$SECONDS_UP"
fi
PID=$(app_pid)
# How busy the app is at the end, and how large: one going round and round stands near 100.
[ -n "$PID" ] && echo "at the end: $(ps -o %cpu= -p "$PID" 2>/dev/null | tr -d ' ')% of a processor, $(( $(ps -o rss= -p "$PID" 2>/dev/null | tr -d ' ') / 1024 )) MB"
if [ -n "${TRY_SHOT:-}" ] && [ -n "$PID" ]; then
    if [ -n "${TRY_SHOTS:-}" ]; then
        for N in $(seq 1 "$TRY_SHOTS"); do
            ( xcrun simctl io "$ID" screenshot $DISPLAY_FLAG "/tmp/pythia-$TRY_SHOT-$N.png" >/dev/null 2>&1 ) &
            sleep 1
        done
    else
        ( xcrun simctl io "$ID" screenshot $DISPLAY_FLAG "/tmp/pythia-$TRY_SHOT.png" 2>&1 | tail -1 ) &
    fi
    sleep 3
fi
[ -n "$PID" ] && kill -9 "$PID" 2>/dev/null
sleep 1
[ -n "$LEAVER" ] && { kill "$LEAVER" 2>/dev/null; xcrun simctl terminate "$ID" com.apple.Preferences >/dev/null 2>&1 & }
kill "$LAUNCH" 2>/dev/null
wait 2>/dev/null
# (Each line with the time of day it was said at, to the millisecond.)
grep -a "Pythia debug" "$OUT" | sed -E 's/^[0-9-]+ ([0-9:.]+)[^ ]* [^ ]+ \[Pythia debug\] /\1 /' | cut -c1-260
if [ -s "$TRACE" ]; then echo "--- the hang watch wrote:"; cut -c1-200 "$TRACE"; else echo "--- the hang watch wrote nothing"; fi
rm -f "$OUT"
exit 0
