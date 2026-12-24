#!/usr/bin/env bash
# Builds LetItCook.app. Usage: ./build.sh [debug|release]
# Needs only Apple's Command Line Tools. The app is ad-hoc signed.
set -euo pipefail
CONFIG="${1:-release}"
cd "$(dirname "$0")"

# --disable-sandbox: Homebrew already sandboxes the build, and nesting fails.
FLAGS=(-c "$CONFIG" --disable-sandbox --product letitcook)
swift build "${FLAGS[@]}"
BIN="$(swift build "${FLAGS[@]}" --show-bin-path)"

APP="$BIN/LetItCook.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/letitcook" "$APP/Contents/MacOS/letitcook"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$APP"
echo "Built $PWD/${APP#"$PWD"/}"
