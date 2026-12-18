#!/bin/bash
# Packs build-output/Fang.app into build-output/Fang-<version>.dmg.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="$(tr -d '[:space:]' < VERSION)"
DMG="build-output/Fang-$VERSION.dmg"
STAGE="$(mktemp -d)"
cp -R build-output/Fang.app "$STAGE/"
ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"
for try in 1 2 3 4; do   # hdiutil sometimes finds the disk busy for a moment
  if hdiutil create -volname "Fang" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG"; then break; fi
  [ "$try" = 4 ] && exit 1
  sleep 5
done
hdiutil verify "$DMG"
echo "Made $DMG."
