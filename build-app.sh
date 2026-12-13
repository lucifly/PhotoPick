#!/bin/bash
set -euo pipefail

project="$(cd "$(dirname "$0")" && pwd)"
build_dir="$project/.build"
dist_dir="${PHOTOPICK_BUILD_OUTPUT:-$project/dist}"
application="$dist_dir/选片.app"
mkdir -p "$build_dir" "$dist_dir"
staging="$(mktemp -d "$build_dir/stage.XXXXXX")"
trap 'rm -rf "$staging"' EXIT

bundle="$staging/选片.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
cp "$project/Info.plist" "$bundle/Contents/Info.plist"
cp "$project/Assets/PhotoPickIcon.icns" "$bundle/Contents/Resources/PhotoPickIcon.icns"

xcrun --sdk macosx swiftc \
    -O -parse-as-library \
    -target "$(uname -m)-apple-macosx14.0" \
    -sdk "$(xcrun --sdk macosx --show-sdk-path)" \
    -module-cache-path "$build_dir/modules" \
    -module-name PhotoPick \
    "$@" \
    "$project"/Sources/PhotoPick/*.swift \
    -o "$bundle/Contents/MacOS/PhotoPick"

codesign --force --sign - "$bundle"
codesign --verify --strict "$bundle"
if [[ -e "$application" ]]; then
    previous="$(mktemp -d "$build_dir/previous.XXXXXX")"
    mv "$application" "$previous/选片.app"
    if ! mv "$bundle" "$application"; then
        mv "$previous/选片.app" "$application"
        exit 1
    fi
else
    mv "$bundle" "$application"
fi
printf '%s\n' "$application"
