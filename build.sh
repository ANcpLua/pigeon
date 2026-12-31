#!/usr/bin/env bash
# Builds Pigeon.app into DIRECTORY and checks it.
#   ./build.sh DIRECTORY   the app, to install or to look at
#   ./build.sh             the checks alone; CI runs this
set -euo pipefail
output=${1:-}
cd "$(dirname "$0")"

python3 -I scripts/test_nothing_is_held.py
swift build -c release --jobs "${PIGEON_BUILD_JOBS:-2}"
products=$(swift build -c release --show-bin-path)
stage=$(mktemp -d "${TMPDIR:-/tmp}/pigeon.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/Pigeon.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/Info.plist"
cp "$products/pigeon" "$app/Contents/MacOS/pigeon"
swift icon/draw.swift "$stage/Pigeon.iconset"
iconutil -c icns "$stage/Pigeon.iconset" -o "$app/Contents/Resources/Pigeon.icns"
plutil -lint -s "$app/Contents/Info.plist" launchd/*.plist
codesign --force --sign - "$app"
codesign --verify --strict "$app"
"$app/Contents/MacOS/pigeon" selftest
if [[ -n $output ]]; then
    mkdir -p "$output"
    rm -rf "$output/Pigeon.app"
    mv "$app" "$output/Pigeon.app"
    echo "Built $output/Pigeon.app"
fi
