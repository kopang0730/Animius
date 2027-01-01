#!/bin/bash
# Creates local assets. Publication is a separate, explicit GitHub Release action.
set -euo pipefail
cd "$(dirname "$0")/.."
# Never pass a CI signing secret to build tools or child processes.
signing_key="${ANIMIUS_SIGNING_KEY:-}"
unset ANIMIUS_SIGNING_KEY
version="${1:-$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)}"
if ! [[ "$version" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]]; then
    echo 'Usage: Scripts/release.sh 1.1.1 [new-output-directory]' >&2
    exit 2
fi
out="${2:-$PWD/dist/$version}"
if [[ -e "$out" ]]; then
    echo "Choose a new directory, $out already exists" >&2
    exit 1
fi
scratch="$(mktemp -d "${TMPDIR:-/tmp}/Animius-release.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT
export CONFIGURATION=release ANIMIUS_VERSION="$version"
Scripts/dmg.sh "$out"
app="$out/Animius.app"
arch="$(lipo -archs "$app/Contents/MacOS/Animius")"
[[ "$arch" == "arm64" || "$arch" == "x86_64" ]]
file="Animius-$version-$arch.zip"
ditto --noextattr --norsrc "$app" "$scratch/Animius.app"
codesign --verify --deep --strict "$scratch/Animius.app"
ditto -c -k --keepParent "$scratch/Animius.app" "$out/$file"
if [[ "${ANIMIUS_STAGE_ONLY:-0}" == "1" ]]; then
    echo "Packaged for a separate signing job."
    exit 0
fi
# Only the publisher needs the signing tool. The app does not include it or access the private key.
source_url="https://github.com/sparkle-project/Sparkle/releases/download/2.11.2/Sparkle-for-Swift-Package-Manager.zip"
curl -fsSL --proto '=https' --proto-redir '=https' --retry 2 --max-time 120 "$source_url" -o "$scratch/tools.zip"
echo "0510ce38ba0f7404ea1898c90eb6126990f995fca74e6d0e6145651e5896fa68  $scratch/tools.zip" | shasum -a 256 -c -
ditto -x -k "$scratch/tools.zip" "$scratch/tools"
signer="$scratch/tools/bin/sign_update"
if [[ -n "$signing_key" ]]; then
    # Optional use in a protected release environment with a secret supplied on stdin.
    printf '%s' "$signing_key" | "$signer" --ed-key-file - -p "$out/$file" > "$scratch/signature"
else
    "$signer" --account com.kopang0730.Animius.macOS -p "$out/$file" > "$scratch/signature"
fi
public_key="$(plutil -extract SUPublicEDKey raw "$app/Contents/Info.plist")"
swift Scripts/VerifyUpdate.swift "$out/$file" "$scratch/signature" "$public_key"
cp "$scratch/signature" "$out/$file.sig"
echo "Verified. Publish a non-prerelease GitHub Release with tag macos-v$version."
echo "Attach $out/$file, $out/$file.sig and the DMG in $out."
