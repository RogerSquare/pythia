#!/bin/bash
# One-time (and after every project.yml change) setup on a Mac:
#   - fetches submodules (moonlight-common-c, X1Kit, opus, SDL)
#   - downloads XcodeGen into .tools/ (no Homebrew needed)
#   - turns on SDL's HIDAPI joystick drivers for our build
#   - generates Pythia.xcodeproj from project.yml
set -euo pipefail
cd "$(dirname "$0")/.."

XCODEGEN_VERSION="2.44.1"

# --no-fetch: skip the network (submodules are already there); just write SDL's
# build settings and regenerate the project. tools/ship.sh uses it.
if [ "${1:-}" != "--no-fetch" ]; then
    git submodule update --init --depth 1 Vendor/opus Vendor/SDL X1Kit
    git submodule update --init --recursive moonlight-common/moonlight-common-c
fi

if [ ! -x .tools/xcodegen/bin/xcodegen ]; then
    mkdir -p .tools
    echo "Downloading XcodeGen $XCODEGEN_VERSION"
    curl -fsSL -o .tools/xcodegen.zip \
        "https://github.com/yonaskolb/XcodeGen/releases/download/$XCODEGEN_VERSION/xcodegen.zip"
    unzip -q -o .tools/xcodegen.zip -d .tools
    rm .tools/xcodegen.zip
fi

# SDL reads this optional file (see Vendor/SDL/Xcode/SDL/config.xcconfig).
# - HIDAPI is what lets SDL talk to the Steam Controller over Bluetooth LE;
#   upstream leaves it off on Apple mobile platforms. It has to go in as a
#   compiler flag: SDL's own SDL_PREPROCESSOR_DEFINITIONS never reaches the
#   compiler, because the SDL3 target sets GCC_PREPROCESSOR_DEFINITIONS itself
#   and so drops what the project level adds. With only that setting the
#   Bluetooth backend was built but the driver layer above it was not, and no
#   controller could ever appear (found on the headset, 2026-12-19).
#   tools/mbuild.sh and tools/ship.sh check the built framework for the driver.
# - SDL_CAMERA_DISABLED leaves SDL's camera driver out. Pythia never opens a camera, but
#   with the driver in, the app holds the camera's code, and Apple refuses an iPhone app that
#   does unless it carries a camera purpose string (upload error 90683, 2026-12-27). Better to
#   have no camera code than a permission text for something the app never does.
#   tools/ship.sh checks the shipped framework for it.
# - SKIP_INSTALL keeps the framework out of our archive's Products folder. It is
#   embedded in the app anyway; a second copy there turns the archive into a
#   "generic" one that cannot be exported to App Store Connect.
cat > Vendor/SDL/Xcode/SDL/build.xcconfig <<'EOF'
OTHER_CFLAGS = $(inherited) -DSDL_JOYSTICK_HIDAPI=1 -DSDL_CAMERA_DISABLED=1
SKIP_INSTALL = YES
EOF

.tools/xcodegen/bin/xcodegen generate --quiet
echo "Generated Pythia.xcodeproj"
