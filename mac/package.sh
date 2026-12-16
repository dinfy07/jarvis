#!/bin/bash
# Release files: mac/package.sh [VERSION]  →  dist/Jarvis.zip, Jarvis.zip.sha256, Jarvis.dmg
set -euo pipefail
root0="$(cd "$(dirname "$0")/.." && pwd)"
v="${1:-$(cat "$root0/VERSION")}"
root="$(cd "$(dirname "$0")/.." && pwd)"
dist="$root/dist"
rm -rf "$dist"; mkdir -p "$dist"
JARVIS_VERSION="$v" bash "$root/mac/build-app.sh" "$dist/app" >/dev/null
xattr -cr "$dist/app/Jarvis.app"
(cd "$dist/app" && ditto -c -k --norsrc --noextattr --keepParent Jarvis.app "$dist/Jarvis.zip")
(cd "$dist" && shasum -a 256 Jarvis.zip > Jarvis.zip.sha256)
stage="$dist/dmg"; mkdir -p "$stage"
ditto "$dist/app/Jarvis.app" "$stage/Jarvis.app"
ln -s /Applications "$stage/Applications"
hdiutil create -quiet -volname Jarvis -srcfolder "$stage" -ov -format UDZO "$dist/Jarvis.dmg"
rm -rf "$stage"
ls -la "$dist"
