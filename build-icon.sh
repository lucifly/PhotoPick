#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build
stage="$(mktemp -d .build/icon.XXXXXX)"
setdir="$stage/PhotoPickIcon.iconset"
mkdir "$setdir"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" Assets/PhotoPickIcon.png --out "$setdir/icon_${size}x${size}.png" >/dev/null
    sips -z "$((size * 2))" "$((size * 2))" Assets/PhotoPickIcon.png --out "$setdir/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$setdir" -o "$stage/PhotoPickIcon.icns"
mv "$stage/PhotoPickIcon.icns" Assets/PhotoPickIcon.icns
