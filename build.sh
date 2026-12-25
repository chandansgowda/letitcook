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
# Assemble a complete signed bundle before exposing it at the launch path.
stage="$(mktemp -d "$BIN/.letitcook-stage.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
candidate="$stage/LetItCook.app"
mkdir -p "$candidate/Contents/MacOS" "$candidate/Contents/Resources"
cp "$BIN/letitcook" "$candidate/Contents/MacOS/letitcook"
cp Resources/Info.plist "$candidate/Contents/Info.plist"
cp Resources/AppIcon.icns "$candidate/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$candidate"
codesign --verify "$candidate"
if [[ -e "$APP" ]]; then mv "$APP" "$stage/previous.app"; fi
if ! mv "$candidate" "$APP"; then
    if [[ -e "$stage/previous.app" ]]; then mv "$stage/previous.app" "$APP"; fi
    exit 1
fi
codesign --verify "$APP"
echo "Built $APP"