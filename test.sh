#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build
xcrun --sdk macosx swiftc -parse-as-library -D PHOTO_PICK_TESTING \
    -target "$(uname -m)-apple-macosx14.0" -sdk "$(xcrun --sdk macosx --show-sdk-path)" \
    -module-cache-path "$PWD/.build/modules" "$@" Sources/PhotoPick/*.swift Tests/*.swift \
    -o .build/PhotoPickTests
.build/PhotoPickTests
