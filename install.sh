#!/usr/bin/env bash
# Builds, checks and installs Pigeon, and has launchd keep the link running. The old app stays until the new one is
# there. What is turned on stays on; a first installation starts turned off (`pigeon on`).
set -euo pipefail
cd "$(dirname "$0")"

label=dev.ancplua.pigeon-link
apps="$HOME/Applications"
app="$apps/Pigeon.app"
plist="$HOME/Library/LaunchAgents/$label.plist"
domain="gui/$(id -u)"
cli="$HOME/.local/bin/pigeon"

stage=$(mktemp -d "$HOME/Library/Caches/pigeon-install.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
./build.sh "$stage"

mkdir -p "$apps" "$(dirname "$plist")" "$(dirname "$cli")"
sed "s|{app}|$app|" "launchd/$label.plist" > "$stage/job.plist"
loaded() { launchctl print "$domain/$label" >/dev/null 2>&1; }
if loaded; then
    launchctl bootout "$domain/$label"
    for ((i = 0; i < 100; i++)); do loaded || break; sleep 0.1; done
fi
if [[ -e $app ]]; then mv "$app" "$stage/old.app"; fi
mv "$stage/Pigeon.app" "$app"
# Finder, Spotlight and the Dock take the icon of this app and not one they remember.
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$app"
mv -f "$stage/job.plist" "$plist"
ln -sfn "$app/Contents/MacOS/pigeon" "$cli"
launchctl bootstrap "$domain" "$plist"
for ((i = 0; i < 50; i++)); do
    "$cli" state | grep -q '"running" : true' && break
    sleep 0.1
done
"$cli" state
