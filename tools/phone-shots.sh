#!/bin/bash
# Pictures of the iPhone app's screens from the project's own simulators, with the stand-in PC
# and library (no PC is asked anything). Run on the Mac mini after `tools/mbuild.sh phone`.
#
#   tools/phone-shots.sh phone|duo NAME [launch arguments...]
#
# SHOT_WAIT=<seconds> waits that long before the picture (6); SHOT_LOOK=dark|light sets the look.
# Writes /tmp/pythia-NAME.png. The simulator is made by name if it is not there, and is left
# booted: `tools/phone-shots.sh off` shuts both down.
set -u
cd "$(dirname "$0")/.."
BUNDLE_ID=dev.rogersquare.pythia

udid() { xcrun simctl list devices | grep "$1 (" | head -1 | sed -E 's/.*\(([0-9A-F-]{36})\).*/\1/'; }

if [ "${1:-}" = "off" ]; then
    for NAME in "Pythia Phone" "Pythia Duo"; do
        ID=$(udid "$NAME"); [ -n "$ID" ] && xcrun simctl shutdown "$ID" 2>/dev/null
    done
    exit 0
fi

case "${1:-}" in
    phone) SIM="Pythia Phone"; KIND="iPhone 18 Pro"; DISPLAY_FLAG="" ;;
    # A Duo simulator has two displays and cannot be folded or opened: the cover screen is the
    # one that shows the app.
    duo)   SIM="Pythia Duo";   KIND="iPhone Duo"; DISPLAY_FLAG="--display=primary" ;;
    *) echo "usage: tools/phone-shots.sh phone|duo NAME [launch arguments...] | off"; exit 2 ;;
esac
NAME=$2; shift 2
WAIT=${SHOT_WAIT:-6}

ID=$(udid "$SIM")
if [ -z "$ID" ]; then ID=$(xcrun simctl create "$SIM" "$KIND"); echo "Created simulator $SIM ($ID)"; fi
xcrun simctl boot "$ID" 2>/dev/null || true
xcrun simctl bootstatus "$ID" -b >/dev/null
# SHOT_LOOK=dark|light sets the simulator's appearance first (it stays as set).
[ -n "${SHOT_LOOK:-}" ] && xcrun simctl ui "$ID" appearance "$SHOT_LOOK"
xcrun simctl install "$ID" build/dd/Build/Products/Debug-iphonesimulator/Pythia.app
xcrun simctl terminate "$ID" "$BUNDLE_ID" 2>/dev/null
# (A simulator that has just booted sometimes refuses the first launch as "busy": ask again.)
for TRY in 1 2 3; do
    xcrun simctl launch "$ID" "$BUNDLE_ID" -pythia.debug.sampleHost YES -pythia.debug.sampleLibrary YES "$@" >/dev/null 2>&1 && break
    sleep 4
done
sleep "$WAIT"
xcrun simctl io "$ID" screenshot $DISPLAY_FLAG "/tmp/pythia-$NAME.png" 2>&1 | tail -1
xcrun simctl terminate "$ID" "$BUNDLE_ID" 2>/dev/null
exit 0
