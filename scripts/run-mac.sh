#!/bin/sh
# Builds the Mac app with the engine linked, then opens it.
# Extra arguments go to xcodebuild, e.g. CODE_SIGNING_ALLOWED=NO
set -e
cd "$(dirname "$0")/.."

SLICE=$(find Core/Libbox.xcframework -maxdepth 1 -type d -name 'macos*' -exec basename {} \; 2>/dev/null | head -1)
if [ -z "$SLICE" ]; then
    echo "Engine library missing. Build it first with Core/build-library.sh (see README)." >&2
    exit 1
fi
F="\$(SRCROOT)/Core/Libbox.xcframework/$SLICE"

# Leftovers from -target builds.
rm -rf Packages/*/build

# -scheme and one absolute SYMROOT let the app find the local packages.
xcodebuild -project Waypo.xcodeproj -scheme WaypoMac -configuration Debug \
    -destination 'generic/platform=macOS' SYMROOT="$PWD/build" build \
    "FRAMEWORK_SEARCH_PATHS=$F" \
    "OTHER_LDFLAGS=-F$F -framework Libbox -framework IOUSBHost -framework SystemConfiguration -framework CoreWLAN -lresolv -lbsm" \
    "$@"

if [ -z "$CI" ]; then
    open build/Debug/WaypoMac.app
fi
