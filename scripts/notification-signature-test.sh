#!/usr/bin/env bash
# Run after ./build.sh. Damage only an isolated copy, never the user's app.
set -euo pipefail
cd "$(dirname "$0")/.."
app=.build/release/LetItCook.app
codesign --verify "$app"
test -s "$app/Contents/_CodeSignature/CodeResources"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
copy="$work/LetItCook.app"
ditto --noextattr --norsrc "$app" "$copy"
codesign --verify "$copy"
rm "$copy/Contents/_CodeSignature/CodeResources"
if "$copy/Contents/MacOS/letitcook" __notify --status "$work/status"; then
    echo "Damaged bundle unexpectedly succeeded" >&2
    exit 1
fi
grep -qx invalid-signature "$work/status"
echo "Missing signature resources rejected before notification authorization"
