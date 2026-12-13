#!/bin/bash
# Default builds are local previews. Only --release can submit to Apple.
set -euo pipefail
cd "$(dirname "$0")/.."
die() { echo "$*" >&2; exit 1; }
version="$(plutil -extract CFBundleShortVersionString raw Info.plist)"
build="$(plutil -extract CFBundleVersion raw Info.plist)"
[[ "$(uname -m)" == arm64 ]] || die "Apple Silicon is required."
mode=preview
case "${1:-}" in
    --check) mode=check; shift ;;
    --release) mode=release; shift ;;
esac
tag="${1:-v$version-local.$build}"
[[ $# -le 1 && "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+(-[a-zA-Z0-9]+([.-][a-zA-Z0-9]+)*)?$ ]] || die "Invalid version tag."
[[ "$tag" == "v$version" || "$tag" == "v$version-"* ]] || die "Expected a tag based on v$version."
[[ "$mode" != check || $# == 0 ]] || die "Use --check alone."
[[ "$mode" != release || $# == 1 ]] || die "Specify --release v$version or a prerelease tag."
[[ "$mode" != preview || "$tag" != "v$version" ]] || die "Stable tags require --release."

if [[ "$mode" != preview ]]; then
    xcrun --find notarytool >/dev/null
    xcrun --find stapler >/dev/null
    command -v syspolicy_check >/dev/null
    command -v spctl >/dev/null
    available="$(security find-identity -v -p codesigning | awk '/"Developer ID Application: / { print $2 }')"
    identity="${PHOTOPICK_SIGN_SHA1:-$available}"
    [[ -n "$available" ]] || die "Missing Developer ID Application identity and private key in Keychain."
    [[ "$identity" =~ ^[A-Fa-f0-9]{40}$ ]] && grep -Fxiq "$identity" <<< "$available" ||
        die "Select a valid Developer ID Application SHA-1 using PHOTOPICK_SIGN_SHA1."
    profile="${PHOTOPICK_NOTARY_PROFILE:-PhotoPick}"
    xcrun notarytool history --keychain-profile "$profile" --output-format json >/dev/null ||
        die "Check your notarization Keychain profile and network connection."
    echo "Developer ID identity and notary credentials found."
    if [[ "$mode" == check ]]; then exit 0; fi
    # Run checks on the exact tracked source before using the signing key.
    if [[ -e .git ]]; then
        [[ -z "$(git status --porcelain --untracked-files=all)" ]] || die "Use a clean checkout for release."
        python3 scripts/check-public.py
    fi
    ./test.sh -O
fi

mkdir -p .build
work="$(mktemp -d "$PWD/.build/package.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
name="PhotoPick-${tag#v}-macOS-arm64.zip"
out=dist/releases
if [[ "$mode" == preview ]]; then
    name="PhotoPick-${tag#v}-adhoc-macOS-arm64.zip"
    out=dist/previews
fi
mkdir -p "$work/payload" "$work/check"
PHOTOPICK_BUILD_OUTPUT="$work/build" ./build-app.sh
app="$work/payload/选片.app"
ditto --noextattr --norsrc --noqtn "$work/build/选片.app" "$app"
cp LICENSE PRIVACY.md "$work/payload/"
plutil -lint "$app/Contents/Info.plist"
codesign --verify --deep --strict "$app"
lipo -verify_arch arm64 "$app/Contents/MacOS/PhotoPick"
if LC_ALL=C grep -aEq '/Users/[^/]+/|/private/var/folders/|/Volumes/[^/]+/' "$app/Contents/MacOS/PhotoPick"; then
    die "Local absolute path found. Inspect the executable before distribution."
fi

archive_payload() {
    # Preserve executable permissions, the stapled ticket and UTF-8 bundle names.
    python3 - "$work/payload" "$1" <<'PYTHON'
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
}

if [[ "$mode" == release ]]; then
    codesign --force --options runtime --timestamp --sign "$identity" "$app"
    codesign --verify --strict --deep "$app"
    archive_payload "$work/submit.zip"
    log="$(mktemp -d .build/notary.XXXXXXXX)/result.json"
    echo "Submitting the signed archive to Apple. Local result: $log"
    xcrun notarytool submit "$work/submit.zip" --keychain-profile "$profile" \
        --wait --timeout 45m --output-format json > "$log" ||
        die "Submission failed or timed out. Check $log and notarytool history before retrying."
    status="$(plutil -extract status raw "$log")"
    [[ "$status" == Accepted ]] || die "Notarization was not accepted. Check $log."
    xcrun stapler staple "$app"
fi
archive_payload "$work/$name"
ditto -x -k "$work/$name" "$work/check"
checked="$work/check/选片.app"
test -x "$checked/Contents/MacOS/PhotoPick"
codesign --verify --deep --strict "$checked"
diff -qr "$work/payload" "$work/check"
if [[ "$mode" == release ]]; then
    ./scripts/verify-distribution.sh "$checked"
fi
(
    cd "$work"
    shasum -a 256 "$name" > "$name.sha256"
    shasum -a 256 -c "$name.sha256"
)
mkdir -p "$out"
mv "$work/$name" "$work/$name.sha256" "$out/"
echo "Verified $out/$name"
