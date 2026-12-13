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
codesign --force --sign - "$APP"
echo "Built $APP"
