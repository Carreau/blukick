#!/bin/sh
# Build Blukick.app into ./build (ad-hoc signed).
set -eu
cd "$(dirname "$0")"
swift build -c release
APP=build/Blukick.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$(swift build -c release --show-bin-path)/Blukick" "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"
# Stamp the commit shown at the bottom of the menu ("-dirty" if there are uncommitted changes).
COMMIT=$(git rev-parse --short HEAD 2>/dev/null || echo unknown)
if [ -n "$(git status --porcelain 2>/dev/null)" ]; then COMMIT="$COMMIT-dirty"; fi
/usr/libexec/PlistBuddy -c "Add :BlukickCommit string $COMMIT" "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"
echo "Built $APP"
