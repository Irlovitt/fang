#!/bin/bash
# Builds Fang.app and puts it in your Applications folder.
cd "$(dirname "$0")" || exit 1
exec > >(tee build.log) 2>&1
set -e
ID=local.fang.mouse

if ! xcode-select -p >/dev/null 2>&1; then
  echo "Apple's command line tools are needed first. Accept the install window, wait for it to finish, then run this again."
  xcode-select --install || true
  exit 1
fi

sw_vers; swift --version
swift run -c release FangCheck
swift build -c release --product Fang
BIN="$(swift build -c release --show-bin-path)"

rm -rf build-output
APP="build-output/Fang.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/Fang" "$APP/Contents/MacOS/Fang"
cp Packaging/Info.plist "$APP/Contents/Info.plist"
cp Packaging/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# With an Apple Development certificate, macOS remembers Fang's permissions between builds.
SIGNER="$(security find-identity -v -p codesigning 2>/dev/null | awk '/Apple Development/ {print $2; exit}')"
codesign --force --sign "${SIGNER:--}" --identifier "$ID" "$APP"

DEST="/Applications"
[ -w "$DEST" ] || { DEST="$HOME/Applications"; mkdir -p "$DEST"; }
if cmp -s "$APP/Contents/MacOS/Fang" "$DEST/Fang.app/Contents/MacOS/Fang"; then
  # Nothing changed. Reinstalling would only make macOS forget Fang's permissions.
  echo "Fang is already up to date."
  SAME=1
elif [ -e "$DEST/Fang.app" ]; then
  OLD="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$DEST/Fang.app/Contents/Info.plist" 2>/dev/null || true)"
  if [ "$OLD" != "$ID" ]; then
    echo "Another app called Fang is already in $DEST, so this one stays in $PWD/build-output."
    exit 1
  fi
  osascript -e "tell application id \"$ID\" to quit" >/dev/null 2>&1 || true
  sleep 1
  rm -rf "$DEST/Fang.app"
  if [ -z "$SIGNER" ]; then
    # Permissions given to the previous build don't carry over, so clear them and let macOS ask again.
    tccutil reset ListenEvent "$ID" >/dev/null 2>&1 || true
    tccutil reset Accessibility "$ID" >/dev/null 2>&1 || true
  fi
fi
[ -n "${SAME:-}" ] || cp -R "$APP" "$DEST/Fang.app"
echo "Fang is installed in $DEST."
open "$DEST/Fang.app"
echo
echo "Now move the mouse around for 30 seconds, so Fang can talk to it."
sleep 30
cp "$HOME/Library/Logs/Fang/mouse.log" mouse.log 2>/dev/null && echo "Done. The technical log is in $PWD/mouse.log." || echo "Fang hasn't written a log yet."
