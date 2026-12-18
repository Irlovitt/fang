#!/bin/bash
# Builds build-output/Fang.app. Extra arguments go to swift build, e.g. --arch arm64 --arch x86_64.
set -euo pipefail
cd "$(dirname "$0")/.."
ID=local.fang.mouse
VERSION="$(tr -d '[:space:]' < VERSION)"

swift build -c release --product Fang "$@"
BIN="$(swift build -c release --product Fang "$@" --show-bin-path)"

rm -rf build-output
APP="build-output/Fang.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/Fang" "$APP/Contents/MacOS/Fang"
cp Packaging/Info.plist "$APP/Contents/Info.plist"
cp Packaging/AppIcon.icns LICENSE CREDITS.md "$APP/Contents/Resources/"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" -c "Set :CFBundleVersion $VERSION" "$APP/Contents/Info.plist"

# With an Apple Development certificate, macOS remembers Fang's permissions between builds.
SIGNER="$(security find-identity -v -p codesigning 2>/dev/null | awk '/Apple Development/ {print $2; exit}' || true)"
codesign --force --sign "${SIGNER:--}" --identifier "$ID" "$APP"
codesign --verify --strict "$APP"
echo "Built Fang $VERSION."
