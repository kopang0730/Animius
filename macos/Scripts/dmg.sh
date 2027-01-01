#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
out="${1:-$PWD/dist}"
app="$out/Animius.app"
if [[ ! -d "$app" ]]; then
    Scripts/package.sh "$out"
fi
version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Contents/Info.plist")"
arch="$(lipo -archs "$app/Contents/MacOS/Animius" | tr ' ' '-')"
image="$out/Animius-$version-$arch.dmg"
stage="$(mktemp -d "${TMPDIR:-/tmp}/Animius-dmg.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
# Avoid copying Finder metadata added by cloud-backed folders to our app bundle.
ditto --norsrc --noextattr "$app" "$stage/Animius.app"
codesign --verify --strict --deep "$stage/Animius.app"
ln -s /Applications "$stage/Applications"
hdiutil create -quiet -srcfolder "$stage" -volname "Animius" -format UDZO -fs HFS+ "$image"
hdiutil verify -quiet "$image"
echo "$image"
