#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
config="${CONFIGURATION:-release}"
build="${ANIMIUS_BUILD_ROOT:-$PWD/.build}"
out="${1:-$PWD/dist}"
flags=(--configuration "$config" --scratch-path "$build" --jobs 4)
if [[ -n "${ANIMIUS_SWIFT_CACHE:-}" ]]; then
    flags+=(--cache-path "$ANIMIUS_SWIFT_CACHE")
fi
swift build "${flags[@]}" --product Animius
bin="$(swift build "${flags[@]}" --show-bin-path)"
mkdir -p "$out"
staging="$(mktemp -d "$build/bundle.XXXXXX")"
trap 'rm -rf "$staging"' EXIT
app="$staging/Animius.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
install -m 755 "$bin/Animius" "$app/Contents/MacOS/Animius"
cp Resources/Info.plist "$app/Contents/"
if [[ -n "${ANIMIUS_VERSION:-}" ]]; then
    [[ "$ANIMIUS_VERSION" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]] || exit 2
    major="${BASH_REMATCH[1]}"
    minor="${BASH_REMATCH[2]}"
    patch="${BASH_REMATCH[3]}"
    (( major < 100 && minor < 100 && patch < 100 )) || exit 2
    plutil -replace CFBundleShortVersionString -string "$ANIMIUS_VERSION" "$app/Contents/Info.plist"
    plutil -replace CFBundleVersion -string "$((major * 100 + minor)).$patch" "$app/Contents/Info.plist"
fi
cp ../app/src/main/assets/animius-progress.js "$app/Contents/Resources/"
cp Resources/SwiftSoup-LICENSE.txt "$app/Contents/Resources/"
cp ../LICENSE "$app/Contents/Resources/LICENSE.txt"
swift Scripts/Icon.swift "$staging/Mark.iconset"
iconutil -c icns "$staging/Mark.iconset" -o "$app/Contents/Resources/Animius.icns"
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
if [[ -e "$out/Animius.app" ]]; then
    echo "Animius.app already exists at $out. Choose a new output directory." >&2
    exit 1
fi
ditto "$app" "$out/Animius.app"
codesign --verify --deep "$out/Animius.app"
echo "$out/Animius.app"
