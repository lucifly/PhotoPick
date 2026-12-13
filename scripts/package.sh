#!/bin/bash
# Package the ad-hoc signed build without Finder metadata.
set -euo pipefail
cd "$(dirname "$0")/.."
app="dist/选片.app"
version="$(plutil -extract CFBundleShortVersionString raw Info.plist)"
tag="v$version"
if [[ $# -gt 0 ]]; then tag="$1"; fi
if [[ "$tag" != "v$version" && "$tag" != "v$version-"* ]] || [[ ! "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+(-[a-zA-Z0-9]+([.-][a-zA-Z0-9]+)*)?$ ]]; then
    echo "Expected v$version or a prerelease based on that version." >&2
    exit 1
fi
[[ "$(uname -m)" == arm64 ]] || { echo "The release target is Apple Silicon." >&2; exit 1; }
./build-app.sh
plutil -lint "$app/Contents/Info.plist"
codesign --verify --deep --strict "$app"
lipo -verify_arch arm64 "$app/Contents/MacOS/PhotoPick"
work="$(mktemp -d .build/package.XXXXXXXX)"
trap 'rm -rf "$work"' EXIT
name="PhotoPick-$(printf %s "$tag" | cut -c2-)-macOS-arm64.zip"
mkdir -p "$work/payload" "$work/check" dist/artifacts
ditto --noextattr --norsrc --noqtn "$app" "$work/payload/选片.app"
cp LICENSE PRIVACY.md "$work/payload/"
# Mark non-ASCII names as UTF-8 so unzip tools on other systems read 选片.app correctly.
python3 - "$work/payload" "$work/$name" <<'PYTHON'
from pathlib import Path
import sys
from zipfile import ZipFile, ZIP_DEFLATED

root = Path(sys.argv[1])
with ZipFile(sys.argv[2], "w", compression=ZIP_DEFLATED) as output:
    for item in sorted(root.rglob("*")):
        if item.is_symlink() or item.name.startswith("."):
            raise SystemExit("Unexpected file in package")
        output.write(item, item.relative_to(root))
with ZipFile(sys.argv[2]) as output:
    binary = output.getinfo("选片.app/Contents/MacOS/PhotoPick")
    if not ((binary.external_attr >> 16) & 0o111) or output.testzip() is not None:
        raise SystemExit("Invalid app archive")
PYTHON
ditto -x -k "$work/$name" "$work/check"
test -x "$work/check/选片.app/Contents/MacOS/PhotoPick"
codesign --verify --deep --strict "$work/check/选片.app"
cmp "$app/Contents/MacOS/PhotoPick" "$work/check/选片.app/Contents/MacOS/PhotoPick"
cmp LICENSE "$work/check/LICENSE"
cmp PRIVACY.md "$work/check/PRIVACY.md"
if LC_ALL=C grep -aEq '/Users/[^/]+/|/private/var/folders/|/Volumes/[^/]+/' "$work/check/选片.app/Contents/MacOS/PhotoPick"; then
    echo "Local absolute path in executable. Inspect the build before distribution." >&2
    exit 1
fi
mv "$work/$name" "dist/artifacts/$name"
(
    cd dist/artifacts
    shasum -a 256 "$name" > "$name.sha256"
    shasum -a 256 -c "$name.sha256"
)
echo "Verified dist/artifacts/$name"
