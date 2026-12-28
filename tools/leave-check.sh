#!/bin/bash
# Whether the iPhone app gets out of the way when it is left, whatever the screen's shape.
# Run on the Mac mini after `tools/mbuild.sh phone`; uses the project's own "Pythia Duo".
#
#   tools/leave-check.sh           the library as it is, over a range of screen heights
#   tools/leave-check.sh --old     the rule as it was, at one height in its trap (it fails)
#
# Why it exists (2026-12-27): iOS lays an app out for its other screen sizes while it puts it
# away, and ends an app that takes ten seconds over it. The library took "on its side or
# upright" from what the system's bars left of the screen, and hid a bar when on its side: on a
# screen a little taller than wide the two contradicted each other for ever, inside one layout.
# On an open iPhone Duo that was every time the app was left. Each run here starts the app
# with a library of 247 games, turned one way, reckoning with a screen so many points less tall
# than the simulator's (`-pythia.debug.lessTall`), sends it to the background, and reads what it
# said: how often the library was laid out anew and changed sides, how long the main thread was
# away at most, and whether the hang watch wrote anything.
set -u
cd "$(dirname "$0")/.."
RULE=""; HEIGHTS="0 40 80 120 160 200 240 280 320 360 400 440"; WAYS="landscape upright"
if [ "${1:-}" = "--old" ]; then RULE="-pythia.debug.oldSideways YES"; HEIGHTS="300"; WAYS="landscape"; fi
BAD=0
for WAY in $WAYS; do
    for LESS in $HEIGHTS; do
        OUT=$(TRY_LEAVE=7 tools/phone-try.sh duo 15 -pythia.debug.$WAY YES -pythia.debug.sampleSize 247 \
              -pythia.debug.stalls YES -pythia.debug.lessTall "$LESS" $RULE 2>&1)
        LAYOUTS=$(echo "$OUT" | grep -c "layout [0-9]*:")
        TURNS=$(echo "$OUT" | grep "away for" | tail -1 | sed -E 's/.*side changed ([0-9]+) times.*/\1/')
        WORST=$(echo "$OUT" | grep "away for" | sed -E 's/.*away for ([0-9]+) ms.*/\1/' | sort -n | tail -1)
        HANGS=$(echo "$OUT" | grep -c "^HANG the main thread")
        BUSY=$(echo "$OUT" | grep "at the end" | sed -E 's/at the end: ([0-9.]+)%.*/\1/')
        VERDICT=ok
        if [ "$HANGS" -gt 0 ] || [ "${TURNS:-0}" -gt 8 ] || [ "${BUSY%.*}" -gt 60 ] 2>/dev/null; then VERDICT=FAILED; BAD=1; fi
        printf '%-9s %3s less tall: %3s layouts noted, side changed %4s times, longest away %5s ms, %s hang notes, %5s%% busy at the end  %s\n' \
            "$WAY" "$LESS" "$LAYOUTS" "${TURNS:-?}" "${WORST:-0}" "$HANGS" "${BUSY:-?}" "$VERDICT"
    done
done
[ "$BAD" = 0 ] && echo "LEAVE-CHECK PASSED" || echo "LEAVE-CHECK FAILED"
exit $BAD
