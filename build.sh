#!/usr/bin/env bash
# Builds Away.app. Usage: ./build.sh [debug|release]
# Needs only Apple's Command Line Tools. The app is ad-hoc signed.
set -euo pipefail
CONFIG="${1:-release}"
cd "$(dirname "$0")"

# --disable-sandbox: Homebrew already sandboxes the build, and nesting fails.
FLAGS=(-c "$CONFIG" --disable-sandbox --product away)
swift build "${FLAGS[@]}"
BIN="$(swift build "${FLAGS[@]}" --show-bin-path)"

APP="$BIN/Away.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/away" "$APP/Contents/MacOS/away"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$APP"
echo "Built $PWD/${APP#"$PWD"/}"
