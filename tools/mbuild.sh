#!/bin/bash
# Build Pythia. Runs on the Mac directly, or from another machine over SSH.
#
#   tools/mbuild.sh sim       build for the visionOS simulator (default)
#   tools/mbuild.sh device    compile for a real headset, unsigned (link check)
#   tools/mbuild.sh run       build for the simulator, install and launch on "Pythia Vision"
#
# The iPhone build (the PythiaPhone target):
#   tools/mbuild.sh phone         build for the iOS simulator
#   tools/mbuild.sh phone-device  compile for a real iPhone, unsigned (link check)
#   tools/mbuild.sh phone-run     build, install and launch on "Pythia Phone" (an iPhone 18 Pro)
#   tools/mbuild.sh duo-run       the same on "Pythia Duo" (an iPhone Duo)
#   tools/mbuild.sh phone-uitest  the tests that use the app as a hand would (a pinch), on "Pythia Phone"
#   tools/mbuild.sh duo-uitest    the same on "Pythia Duo"
#   tools/mbuild.sh vision-uitest the Vision Pro app's own such tests (the panel of a VR game), on "Pythia Vision"
#                                 (a class's name after it runs that class alone: vision-uitest VRSettingsTests)
# Both simulators are this project's own, made by name the first time.
#
# Output goes to build/ inside the repo. Errors are summarised at the end; the
# full log is build/last.log.
set -uo pipefail

MODE="${1:-sim}"
SIM_NAME="Pythia Vision"
BUNDLE_ID="dev.rogersquare.pythia"

if [ "$(uname)" != "Darwin" ]; then
    HOST="${PYTHIA_MAC:-macmini}"
    exec ssh -o ServerAliveInterval=30 "$HOST" "cd ~/dev/pythia-visionos && tools/mbuild.sh $MODE ${2:-}"
fi

cd "$(dirname "$0")/.."
# Regenerate the project every time so new files are always picked up.
if [ -x .tools/xcodegen/bin/xcodegen ]; then
    .tools/xcodegen/bin/xcodegen generate --quiet
else
    tools/setup.sh
fi
mkdir -p build

# The tests that use the iPhone app as a hand would. On one of the project's own simulators,
# which is shut down again afterwards; the full log is build/last-uitest.log. Built into a
# folder of their own (build/dd-uitest): in the app's, a build for one named simulator rewrites
# module maps the app's own builds have precompiled headers for, and the two then refuse each other.
if [ "$MODE" = "vision-uitest" ]; then
    UDID=$(xcrun simctl list devices | grep "$SIM_NAME (" | head -1 | sed -E 's/.*\(([0-9A-F-]{36})\).*/\1/')
    if [ -z "$UDID" ]; then
        UDID=$(xcrun simctl create "$SIM_NAME" "Apple Vision Pro")
        echo "Created simulator $SIM_NAME ($UDID)"
    fi
    # (A folder of its own, as the iPhone's tests have: see below.)
    nice caffeinate -is xcodebuild \
        -project Pythia.xcodeproj -scheme PythiaUITests -configuration Debug \
        -destination "platform=visionOS Simulator,id=$UDID" -derivedDataPath build/dd-uitest-vision \
        ${2:+-only-testing:PythiaUITests/$2} \
        CODE_SIGNING_ALLOWED=NO ONLY_ACTIVE_ARCH=YES \
        test > build/last-uitest-vision.log 2>&1
    STATUS=$?
    grep -E "error:|PYTHIA-UITEST|Test Case .*(passed|failed)|XCTAssert|\*\* TEST (SUCCEEDED|FAILED)|Executed [0-9]+ tests" build/last-uitest-vision.log \
        | sed "s#$PWD/##" | cut -c1-320 | tail -30
    RESULT=$(ls -td build/dd-uitest-vision/Logs/Test/*.xcresult 2>/dev/null | head -1)
    if [ -n "$RESULT" ]; then
        mkdir -p build/uitest-pictures-vision
        xcrun xcresulttool export attachments --path "$RESULT" --output-path build/uitest-pictures-vision >/dev/null 2>&1 \
            && echo "Pictures: build/uitest-pictures-vision ($(ls build/uitest-pictures-vision | grep -ci png))"
    fi
    xcrun simctl shutdown "$UDID" 2>/dev/null
    exit $STATUS
fi

if [ "$MODE" = "phone-uitest" ] || [ "$MODE" = "duo-uitest" ]; then
    if [ "$MODE" = "duo-uitest" ]; then SIM_NAME="Pythia Duo"; KIND="iPhone Duo"; else SIM_NAME="Pythia Phone"; KIND="iPhone 18 Pro"; fi
    UDID=$(xcrun simctl list devices | grep "$SIM_NAME (" | head -1 | sed -E 's/.*\(([0-9A-F-]{36})\).*/\1/')
    if [ -z "$UDID" ]; then
        UDID=$(xcrun simctl create "$SIM_NAME" "$KIND")
        echo "Created simulator $SIM_NAME ($UDID)"
    fi
    nice caffeinate -is xcodebuild \
        -project Pythia.xcodeproj -scheme PythiaPhoneUITests -configuration Debug \
        -destination "platform=iOS Simulator,id=$UDID" -derivedDataPath build/dd-uitest \
        CODE_SIGNING_ALLOWED=NO ONLY_ACTIVE_ARCH=YES \
        test > build/last-uitest.log 2>&1
    STATUS=$?
    grep -E "error:|PYTHIA-UITEST|Test Case .*(passed|failed)|XCTAssert|\*\* TEST (SUCCEEDED|FAILED)|Executed [0-9]+ tests" build/last-uitest.log \
        | sed "s#$PWD/##" | cut -c1-320 | tail -30
    # The pictures the tests kept, out of the newest result into build/uitest-pictures.
    RESULT=$(ls -td build/dd-uitest/Logs/Test/*.xcresult 2>/dev/null | head -1)
    if [ -n "$RESULT" ]; then
        mkdir -p build/uitest-pictures
        xcrun xcresulttool export attachments --path "$RESULT" --output-path build/uitest-pictures >/dev/null 2>&1 \
            && echo "Pictures: build/uitest-pictures ($(ls build/uitest-pictures | grep -ci png))"
    fi
    xcrun simctl shutdown "$UDID" 2>/dev/null
    exit $STATUS
fi

SCHEME=Pythia
PRODUCTS=Debug-xrsimulator
case "$MODE" in
    sim|run) DEST="generic/platform=visionOS Simulator" ;;
    device)  DEST="generic/platform=visionOS"; PRODUCTS=Debug-xros ;;
    phone|phone-run|duo-run) SCHEME=PythiaPhone; DEST="generic/platform=iOS Simulator"; PRODUCTS=Debug-iphonesimulator ;;
    phone-device) SCHEME=PythiaPhone; DEST="generic/platform=iOS"; PRODUCTS=Debug-iphoneos ;;
    *) echo "usage: tools/mbuild.sh [sim|device|run|phone|phone-device|phone-run|duo-run|phone-uitest|duo-uitest]"; exit 2 ;;
esac

nice caffeinate -is xcodebuild \
    -project Pythia.xcodeproj -scheme "$SCHEME" -configuration Debug \
    -destination "$DEST" -derivedDataPath build/dd \
    CODE_SIGNING_ALLOWED=NO ONLY_ACTIVE_ARCH=YES \
    build > build/last.log 2>&1
STATUS=$?

grep -E "error:|ld: |BUILD (SUCCEEDED|FAILED)" build/last.log \
    | sed "s#$PWD/##" | cut -c1-300 | sort | uniq -c | sort -rn | head -60
[ $STATUS -eq 0 ] || exit $STATUS

# The Steam Controller is read by SDL's HIDAPI driver layer. It is easy to build SDL without it
# and not notice: the Bluetooth backend underneath is always built, and connects, and then
# nothing ever lists a controller.
SDL_BINARY=build/dd/Build/Products/$PRODUCTS/SDL3.framework/SDL3
[ -f "$SDL_BINARY" ] || SDL_BINARY=""
if [ -n "$SDL_BINARY" ] && [ "$(nm "$SDL_BINARY" 2>/dev/null | grep -c "DriverSteamTriton")" = "0" ]; then
    echo "SDL was built WITHOUT its HIDAPI controller drivers (no Steam Controller). Run tools/setup.sh and rebuild." >&2
    exit 1
fi

if [ "$MODE" = "run" ]; then
    UDID=$(xcrun simctl list devices | grep "$SIM_NAME (" | head -1 | sed -E 's/.*\(([0-9A-F-]{36})\).*/\1/')
    if [ -z "$UDID" ]; then
        UDID=$(xcrun simctl create "$SIM_NAME" "Apple Vision Pro")
        echo "Created simulator $SIM_NAME ($UDID)"
    fi
    xcrun simctl boot "$UDID" 2>/dev/null || true
    xcrun simctl bootstatus "$UDID" -b >/dev/null
    xcrun simctl install "$UDID" "build/dd/Build/Products/Debug-xrsimulator/Pythia.app"
    xcrun simctl launch "$UDID" "$BUNDLE_ID"
fi

if [ "$MODE" = "phone-run" ] || [ "$MODE" = "duo-run" ]; then
    if [ "$MODE" = "duo-run" ]; then SIM_NAME="Pythia Duo"; KIND="iPhone Duo"; else SIM_NAME="Pythia Phone"; KIND="iPhone 18 Pro"; fi
    UDID=$(xcrun simctl list devices | grep "$SIM_NAME (" | head -1 | sed -E 's/.*\(([0-9A-F-]{36})\).*/\1/')
    if [ -z "$UDID" ]; then
        UDID=$(xcrun simctl create "$SIM_NAME" "$KIND")
        echo "Created simulator $SIM_NAME ($UDID)"
    fi
    xcrun simctl boot "$UDID" 2>/dev/null || true
    xcrun simctl bootstatus "$UDID" -b >/dev/null
    xcrun simctl install "$UDID" "build/dd/Build/Products/Debug-iphonesimulator/Pythia.app"
    xcrun simctl launch "$UDID" "$BUNDLE_ID"
fi
